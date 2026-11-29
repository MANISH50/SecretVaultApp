using Microsoft.EntityFrameworkCore;
using SecretVault.Api.Contracts;
using SecretVault.Api.Data;

namespace SecretVault.Api.Services;

/// <summary>
/// Stores opaque, client-encrypted vault entries. The server can't read them.
/// Every update moves the previous ciphertext into history; only the newest
/// <see cref="MaxOldVersions"/> old versions are kept and older ones are deleted in the same transaction.
/// </summary>
public class VaultService(VaultDbContext db, AuditService audit)
{
    public const int MaxOldVersions = 3;
    /// <summary>12-byte nonce + at least 1 byte ciphertext + 16-byte tag; capped at 64 KiB.</summary>
    private const int MinPayload = 29, MaxPayload = 64 * 1024;

    public async Task<SyncResponse> ListAsync(Guid userId, DateTime? since)
    {
        var now = DateTime.UtcNow;
        var q = db.VaultItems.AsNoTracking().Where(v => v.UserId == userId);
        // Full sync returns live entries only; incremental sync also returns tombstones.
        if (since is { } s)
        {
            var utc = s.Kind == DateTimeKind.Unspecified ? DateTime.SpecifyKind(s, DateTimeKind.Utc) : s.ToUniversalTime();
            q = q.Where(v => v.UpdatedAt > utc);
        }
        else
        {
            q = q.Where(v => !v.IsDeleted);
        }
        var items = await q.OrderBy(v => v.UpdatedAt).ToListAsync();
        return new SyncResponse(items.Select(ToDto).ToList(), now);
    }

    public async Task<VaultItemDto> GetAsync(Guid userId, Guid id)
    {
        var item = await db.VaultItems.AsNoTracking().FirstOrDefaultAsync(v => v.UserId == userId && v.Id == id)
                   ?? throw ApiException.NotFound();
        return ToDto(item);
    }

    public async Task<IReadOnlyList<VaultItemVersionDto>> VersionsAsync(Guid userId, Guid id)
    {
        var versions = await db.VaultItemVersions.AsNoTracking()
            .Where(v => v.UserId == userId && v.ItemId == id)
            .OrderByDescending(v => v.Version).ToListAsync();
        return versions.Select(v => new VaultItemVersionDto(v.ItemId, v.Version, Convert.ToBase64String(v.Payload), v.CreatedAt)).ToList();
    }

    /// <summary>Create (expectedVersion = 0) or update (expectedVersion = current version).</summary>
    public async Task<VaultItemDto> PutAsync(Guid userId, Guid id, PutVaultItemRequest req)
    {
        if (id == Guid.Empty) throw ApiException.BadRequest("INVALID_ID");
        var payload = Validation.Bytes(req.Payload, "payload", MinPayload, MaxPayload);

        // Azure SQL uses a retrying execution strategy, which requires user transactions to run inside
        // it so the whole unit (save + prune) is retried together after a transient fault.
        var strategy = db.Database.CreateExecutionStrategy();
        return await strategy.ExecuteAsync(async () =>
        {
            db.ChangeTracker.Clear(); // start each attempt from a clean slate
            await using var tx = await db.Database.BeginTransactionAsync();
            var item = await db.VaultItems.FirstOrDefaultAsync(v => v.UserId == userId && v.Id == id);

            if (item is null)
            {
                if (req.ExpectedVersion != 0) throw ApiException.Conflict("VERSION_CONFLICT");
                item = new VaultItem { Id = id, UserId = userId, Version = 1, Payload = payload, UpdatedAt = DateTime.UtcNow };
                db.VaultItems.Add(item);
                audit.Record("item_created", userId, id.ToString());
            }
            else
            {
                if (item.Version != req.ExpectedVersion) throw ApiException.Conflict("VERSION_CONFLICT");

                if (!item.IsDeleted)
                {
                    db.VaultItemVersions.Add(new VaultItemVersion
                    {
                        ItemId = item.Id,
                        UserId = userId,
                        Version = item.Version,
                        Payload = item.Payload,
                        CreatedAt = item.UpdatedAt
                    });
                }
                item.Version++;
                item.Payload = payload;
                item.UpdatedAt = DateTime.UtcNow;
                item.IsDeleted = false;
                item.DeletedAt = null;
                audit.Record("item_updated", userId, id.ToString());
            }

            try
            {
                await db.SaveChangesAsync();
            }
            catch (DbUpdateConcurrencyException)
            {
                throw ApiException.Conflict("VERSION_CONFLICT");
            }

            await PruneVersionsAsync(userId, id);
            await tx.CommitAsync();
            return ToDto(item);
        });
    }

    /// <summary>Soft delete (recoverable for 30 days) or, with <paramref name="purge"/>, permanent delete.</summary>
    public async Task DeleteAsync(Guid userId, Guid id, int expectedVersion, bool purge)
    {
        var item = await db.VaultItems.FirstOrDefaultAsync(v => v.UserId == userId && v.Id == id)
                   ?? throw ApiException.NotFound();
        if (item.Version != expectedVersion) throw ApiException.Conflict("VERSION_CONFLICT");

        if (purge)
        {
            await db.VaultItemVersions.Where(v => v.UserId == userId && v.ItemId == id).ExecuteDeleteAsync();
            // Keep a payload-less tombstone so other devices learn about the deletion on sync.
            item.Payload = [];
            audit.Record("item_purged", userId, id.ToString());
        }
        else
        {
            audit.Record("item_deleted", userId, id.ToString());
        }
        item.Version++;
        item.IsDeleted = true;
        item.DeletedAt = DateTime.UtcNow;
        item.UpdatedAt = DateTime.UtcNow;
        await db.SaveChangesAsync();
    }

    private async Task PruneVersionsAsync(Guid userId, Guid id)
    {
        var stale = await db.VaultItemVersions
            .Where(v => v.UserId == userId && v.ItemId == id)
            .OrderByDescending(v => v.Version)
            .Skip(MaxOldVersions)
            .ToListAsync();
        if (stale.Count == 0) return;
        db.VaultItemVersions.RemoveRange(stale);
        await db.SaveChangesAsync();
    }

    private static VaultItemDto ToDto(VaultItem v) =>
        new(v.Id, v.Version, v.Payload.Length == 0 ? null : Convert.ToBase64String(v.Payload), v.UpdatedAt, v.IsDeleted);
}
