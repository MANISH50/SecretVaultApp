using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage.ValueConversion;

namespace SecretVault.Api.Data;

public class VaultDbContext(DbContextOptions<VaultDbContext> options) : DbContext(options)
{
    public DbSet<User> Users => Set<User>();
    public DbSet<PasswordHistory> PasswordHistory => Set<PasswordHistory>();
    public DbSet<Device> Devices => Set<Device>();
    public DbSet<RefreshToken> RefreshTokens => Set<RefreshToken>();
    public DbSet<MfaChallenge> MfaChallenges => Set<MfaChallenge>();
    public DbSet<VaultItem> VaultItems => Set<VaultItem>();
    public DbSet<VaultItemVersion> VaultItemVersions => Set<VaultItemVersion>();
    public DbSet<AuditEvent> AuditEvents => Set<AuditEvent>();

    /// <summary>All timestamps are stored as UTC and read back with DateTimeKind.Utc.</summary>
    protected override void ConfigureConventions(ModelConfigurationBuilder c)
    {
        c.Properties<DateTime>().HaveConversion<UtcConverter>();
        c.Properties<DateTime?>().HaveConversion<NullableUtcConverter>();
    }

    private class UtcConverter() : ValueConverter<DateTime, DateTime>(
        v => v.Kind == DateTimeKind.Utc ? v : v.ToUniversalTime(),
        v => DateTime.SpecifyKind(v, DateTimeKind.Utc));

    private class NullableUtcConverter() : ValueConverter<DateTime?, DateTime?>(
        v => v == null ? v : v.Value.Kind == DateTimeKind.Utc ? v : v.Value.ToUniversalTime(),
        v => v == null ? v : DateTime.SpecifyKind(v.Value, DateTimeKind.Utc));

    protected override void OnModelCreating(ModelBuilder b)
    {
        b.Entity<User>(e =>
        {
            e.HasIndex(u => u.UserName).IsUnique();
            e.Property(u => u.UserName).HasMaxLength(64).IsRequired();
            e.Property(u => u.AuthHash).HasMaxLength(256).IsRequired();
            e.Property(u => u.RecoveryAuthHash).HasMaxLength(256).IsRequired();
            e.Property(u => u.SecurityAnswerHash).HasMaxLength(256).IsRequired();
            e.Property(u => u.SecurityQuestion).HasMaxLength(256).IsRequired();
            e.Property(u => u.KdfParams).HasMaxLength(128).IsRequired();
            e.Property(u => u.ClientSalt).HasMaxLength(64);
            e.Property(u => u.RecoverySalt).HasMaxLength(64);
            e.Property(u => u.WrappedVaultKey).HasMaxLength(256);
            e.Property(u => u.RecoveryWrappedVaultKey).HasMaxLength(256);
            e.HasMany(u => u.Devices).WithOne().HasForeignKey(d => d.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<PasswordHistory>(e =>
        {
            e.HasIndex(p => new { p.UserId, p.CreatedAt });
            e.Property(p => p.AuthHash).HasMaxLength(256);
            e.HasOne<User>().WithMany().HasForeignKey(p => p.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<Device>(e =>
        {
            e.Property(d => d.Name).HasMaxLength(100);
            e.Property(d => d.PublicKey).HasMaxLength(512);
        });

        b.Entity<RefreshToken>(e =>
        {
            e.HasIndex(r => r.TokenHash).IsUnique();
            e.Property(r => r.TokenHash).HasMaxLength(32);
            e.Property(r => r.Scope).HasMaxLength(32);
            e.HasOne<User>().WithMany().HasForeignKey(r => r.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<MfaChallenge>(e =>
        {
            e.HasIndex(m => m.TokenHash).IsUnique();
            e.Property(m => m.TokenHash).HasMaxLength(32);
            e.Property(m => m.DeviceNonce).HasMaxLength(32);
            e.HasOne<User>().WithMany().HasForeignKey(m => m.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<VaultItem>(e =>
        {
            e.HasKey(v => new { v.UserId, v.Id });
            e.HasIndex(v => new { v.UserId, v.UpdatedAt });
            e.Property(v => v.Version).IsConcurrencyToken();
            e.Property(v => v.Payload).HasMaxLength(64 * 1024);
            e.HasOne<User>().WithMany().HasForeignKey(v => v.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<VaultItemVersion>(e =>
        {
            e.HasIndex(v => new { v.UserId, v.ItemId, v.Version }).IsUnique();
            e.Property(v => v.Payload).HasMaxLength(64 * 1024);
            e.HasOne<User>().WithMany().HasForeignKey(v => v.UserId).OnDelete(DeleteBehavior.Cascade);
        });

        b.Entity<AuditEvent>(e =>
        {
            e.HasIndex(a => new { a.UserId, a.At });
            e.Property(a => a.Type).HasMaxLength(64);
            e.Property(a => a.Ip).HasMaxLength(64);
            e.Property(a => a.Detail).HasMaxLength(512);
        });
    }
}
