using System.Net;
using System.Net.Http.Json;
using Microsoft.Extensions.DependencyInjection;
using SecretVault.Api.Contracts;
using SecretVault.Api.Services;

namespace SecretVault.Api.Tests;

public class VaultTests : IClassFixture<VaultApiFactory>
{
    private readonly VaultApiFactory _f;
    public VaultTests(VaultApiFactory f) => _f = f;

    private async Task<FakePhone> LoggedInAsync()
    {
        var phone = new FakePhone(_f.CreateClient());
        await phone.RegisterAsync();
        await phone.LoginAsync();
        return phone;
    }

    private static Task<HttpResponseMessage> Put(FakePhone p, Guid id, int expected, string? payload = null) =>
        p.Http.PutAsJsonAsync($"/vault/items/{id}", new PutVaultItemRequest(expected, payload ?? FakePhone.Rand(64)));

    [Fact]
    public async Task Keeps_only_three_old_versions()
    {
        using var phone = await LoggedInAsync();
        var id = Guid.NewGuid();
        var payloads = Enumerable.Range(0, 5).Select(_ => FakePhone.Rand(64)).ToArray();

        for (var v = 0; v < payloads.Length; v++)
            (await Put(phone, id, v, payloads[v])).EnsureSuccessStatusCode();

        var current = await phone.Http.GetFromJsonAsync<VaultItemDto>($"/vault/items/{id}");
        Assert.Equal(5, current!.Version);
        Assert.Equal(payloads[4], current.Payload);

        var versions = await phone.Http.GetFromJsonAsync<List<VaultItemVersionDto>>($"/vault/items/{id}/versions");
        Assert.Equal(VaultService.MaxOldVersions, versions!.Count);
        Assert.Equal(new[] { 4, 3, 2 }, versions.Select(v => v.Version));
        Assert.Equal(payloads[3], versions[0].Payload);
    }

    [Fact]
    public async Task Stale_update_is_a_conflict()
    {
        using var phone = await LoggedInAsync();
        var id = Guid.NewGuid();
        (await Put(phone, id, 0)).EnsureSuccessStatusCode();
        (await Put(phone, id, 1)).EnsureSuccessStatusCode();
        Assert.Equal(HttpStatusCode.Conflict, (await Put(phone, id, 1)).StatusCode);
        Assert.Equal(HttpStatusCode.Conflict, (await Put(phone, Guid.NewGuid(), 3)).StatusCode);
    }

    [Fact]
    public async Task Users_cannot_see_each_others_items()
    {
        using var alice = await LoggedInAsync();
        using var bob = await LoggedInAsync();
        var id = Guid.NewGuid();
        (await Put(alice, id, 0)).EnsureSuccessStatusCode();

        Assert.Equal(HttpStatusCode.NotFound, (await bob.Http.GetAsync($"/vault/items/{id}")).StatusCode);
        Assert.Empty((await bob.Http.GetFromJsonAsync<SyncResponse>("/vault/items"))!.Items);
        // Same item id under Bob's account is a separate item and doesn't touch Alice's.
        (await Put(bob, id, 0)).EnsureSuccessStatusCode();
        Assert.Equal(1, (await alice.Http.GetFromJsonAsync<VaultItemDto>($"/vault/items/{id}"))!.Version);
    }

    [Fact]
    public async Task Soft_delete_hides_item_and_incremental_sync_reports_tombstone()
    {
        using var phone = await LoggedInAsync();
        var id = Guid.NewGuid();
        (await Put(phone, id, 0)).EnsureSuccessStatusCode();
        var before = (await phone.Http.GetFromJsonAsync<SyncResponse>("/vault/items"))!.ServerTime;

        Assert.Equal(HttpStatusCode.NoContent, (await phone.Http.DeleteAsync($"/vault/items/{id}?expectedVersion=1")).StatusCode);

        Assert.Empty((await phone.Http.GetFromJsonAsync<SyncResponse>("/vault/items"))!.Items);
        var delta = await phone.Http.GetFromJsonAsync<SyncResponse>($"/vault/items?since={before:O}");
        Assert.True(Assert.Single(delta!.Items).IsDeleted);
    }

    [Fact]
    public async Task Purge_removes_payload_and_history()
    {
        using var phone = await LoggedInAsync();
        var id = Guid.NewGuid();
        (await Put(phone, id, 0)).EnsureSuccessStatusCode();
        (await Put(phone, id, 1)).EnsureSuccessStatusCode();

        (await phone.Http.DeleteAsync($"/vault/items/{id}?expectedVersion=2&purge=true")).EnsureSuccessStatusCode();
        var item = await phone.Http.GetFromJsonAsync<VaultItemDto>($"/vault/items/{id}");
        Assert.Null(item!.Payload);
        Assert.Empty((await phone.Http.GetFromJsonAsync<List<VaultItemVersionDto>>($"/vault/items/{id}/versions"))!);
    }

    [Fact]
    public async Task Maintenance_purges_items_deleted_over_30_days_ago()
    {
        using var phone = await LoggedInAsync();
        var id = Guid.NewGuid();
        (await Put(phone, id, 0)).EnsureSuccessStatusCode();
        (await phone.Http.DeleteAsync($"/vault/items/{id}?expectedVersion=1")).EnsureSuccessStatusCode();
        _f.WithDb(db => db.VaultItems.Single(v => v.Id == id).DeletedAt = DateTime.UtcNow.AddDays(-31));

        await MaintenanceService.RunOnceAsync(_f.Services.GetRequiredService<IServiceScopeFactory>());
        Assert.Equal(HttpStatusCode.NotFound, (await phone.Http.GetAsync($"/vault/items/{id}")).StatusCode);
    }

    [Fact]
    public async Task Rejects_payloads_that_are_not_ciphertext_sized()
    {
        using var phone = await LoggedInAsync();
        Assert.Equal(HttpStatusCode.BadRequest, (await Put(phone, Guid.NewGuid(), 0, FakePhone.Rand(10))).StatusCode);
        Assert.Equal(HttpStatusCode.BadRequest, (await Put(phone, Guid.NewGuid(), 0, "not base64!")).StatusCode);
    }

    [Fact]
    public async Task Revoked_device_can_no_longer_sign_in()
    {
        using var phone = await LoggedInAsync();
        (await phone.Http.DeleteAsync($"/devices/{phone.DeviceId}")).EnsureSuccessStatusCode();
        await Assert.ThrowsAsync<HttpRequestException>(phone.LoginAsync);
    }
}
