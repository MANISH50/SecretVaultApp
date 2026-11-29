using System.Net.Http.Json;
using Microsoft.AspNetCore.Hosting;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Storage;
using Microsoft.Extensions.DependencyInjection;
using SecretVault.Api.Contracts;
using SecretVault.Api.Data;

namespace SecretVault.Api.Tests;

/// <summary>A retrying strategy like SqlServerRetryingExecutionStrategy (Azure SQL), but for SQLite.</summary>
public class AlwaysRetryStrategy(ExecutionStrategyDependencies deps) : ExecutionStrategy(deps, 3, TimeSpan.FromMilliseconds(10))
{
    protected override bool ShouldRetryOn(Exception exception) => false;
}

/// <summary>Runs the API with a retrying execution strategy, as it does against Azure SQL.</summary>
public class RetryingVaultApiFactory : VaultApiFactory
{
    protected override void ConfigureWebHost(IWebHostBuilder builder)
    {
        base.ConfigureWebHost(builder);
        builder.ConfigureServices(services =>
        {
            var existing = services.Single(d => d.ServiceType == typeof(DbContextOptions<VaultDbContext>));
            services.Remove(existing);
            var connection = builder.GetSetting("ConnectionStrings:VaultDb");
            services.AddDbContext<VaultDbContext>(o =>
                o.UseSqlite(connection, s => s.ExecutionStrategy(d => new AlwaysRetryStrategy(d))));
        });
    }
}

public class RetryStrategyTests : IClassFixture<RetryingVaultApiFactory>
{
    private readonly RetryingVaultApiFactory _f;
    public RetryStrategyTests(RetryingVaultApiFactory f) => _f = f;

    [Fact]
    public async Task Vault_updates_work_under_a_retrying_execution_strategy()
    {
        using var phone = new FakePhone(_f.CreateClient());
        await phone.RegisterAsync();
        await phone.LoginAsync();
        var id = Guid.NewGuid();
        for (var v = 0; v < 5; v++)
            (await phone.Http.PutAsJsonAsync($"/vault/items/{id}", new PutVaultItemRequest(v, FakePhone.Rand(64))))
                .EnsureSuccessStatusCode();

        var versions = await phone.Http.GetFromJsonAsync<List<VaultItemVersionDto>>($"/vault/items/{id}/versions");
        Assert.Equal(3, versions!.Count);
    }
}
