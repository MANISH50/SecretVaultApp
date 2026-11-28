using Microsoft.EntityFrameworkCore;
using SecretVault.Api.Data;

namespace SecretVault.Api.Services;

/// <summary>
/// Daily cleanup: permanently removes entries soft-deleted more than 30 days ago (and their history),
/// expired refresh tokens and MFA challenges, and audit events older than a year.
/// </summary>
public class MaintenanceService(IServiceScopeFactory scopes, ILogger<MaintenanceService> log) : BackgroundService
{
    public static readonly TimeSpan SoftDeleteRetention = TimeSpan.FromDays(30);

    protected override async Task ExecuteAsync(CancellationToken ct)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromHours(24));
        do
        {
            try
            {
                await RunOnceAsync(scopes, ct);
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                log.LogError(ex, "Maintenance run failed");
            }
        } while (await timer.WaitForNextTickAsync(ct));
    }

    public static async Task RunOnceAsync(IServiceScopeFactory scopes, CancellationToken ct = default)
    {
        using var scope = scopes.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<VaultDbContext>();
        var now = DateTime.UtcNow;
        var cutoff = now - SoftDeleteRetention;

        var purgeIds = await db.VaultItems.Where(v => v.IsDeleted && v.DeletedAt < cutoff)
            .Select(v => new { v.UserId, v.Id }).ToListAsync(ct);
        foreach (var p in purgeIds)
            await db.VaultItemVersions.Where(v => v.UserId == p.UserId && v.ItemId == p.Id).ExecuteDeleteAsync(ct);
        await db.VaultItems.Where(v => v.IsDeleted && v.DeletedAt < cutoff).ExecuteDeleteAsync(ct);

        await db.RefreshTokens.Where(r => r.ExpiresAt < now || r.RevokedAt < now.AddDays(-30)).ExecuteDeleteAsync(ct);
        await db.MfaChallenges.Where(m => m.ExpiresAt < now).ExecuteDeleteAsync(ct);
        await db.AuditEvents.Where(a => a.At < now.AddDays(-365)).ExecuteDeleteAsync(ct);
    }
}
