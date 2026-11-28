using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Design;

namespace SecretVault.Api.Data;

/// <summary>Used only by `dotnet ef` so migrations are generated for Azure SQL / SQL Server.</summary>
public class DesignTimeFactory : IDesignTimeDbContextFactory<VaultDbContext>
{
    public VaultDbContext CreateDbContext(string[] args) =>
        new(new DbContextOptionsBuilder<VaultDbContext>()
            .UseSqlServer("Server=localhost;Database=SecretVault;Integrated Security=true;TrustServerCertificate=true")
            .Options);
}
