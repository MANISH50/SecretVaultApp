using System.Security.Claims;
using Microsoft.AspNetCore.Http.HttpResults;
using Microsoft.EntityFrameworkCore;
using SecretVault.Api.Contracts;
using SecretVault.Api.Data;
using SecretVault.Api.Security;
using SecretVault.Api.Services;

namespace SecretVault.Api.Endpoints;

public static class Endpoints
{
    public const string AuthRateLimit = "auth";
    public const string VaultPolicy = "vault";
    public const string AnySessionPolicy = "any-session";

    public static void MapSecretVault(this WebApplication app)
    {
        app.MapGet("/health", () => Results.Ok(new { status = "ok" }));

        var auth = app.MapGroup("/auth").RequireRateLimiting(AuthRateLimit);
        auth.MapPost("/prelogin", (PreLoginRequest r, AuthService s) => s.PreLoginAsync(r));
        auth.MapPost("/register", async (RegisterRequest r, AuthService s) => Results.Created("/account", await s.RegisterAsync(r)));
        auth.MapPost("/login", (LoginRequest r, AuthService s) => s.LoginAsync(r));
        auth.MapPost("/mfa/security-answer", (SecurityAnswerRequest r, AuthService s) => s.AnswerSecurityQuestionAsync(r));
        auth.MapPost("/mfa/device", (DeviceProofRequest r, AuthService s) => s.CompleteWithDeviceAsync(r));
        auth.MapPost("/mfa/enroll-device", (EnrollDeviceRequest r, AuthService s) => s.EnrollDeviceAsync(r));
        auth.MapPost("/refresh", (RefreshRequest r, AuthService s) => s.RefreshAsync(r));
        auth.MapPost("/logout", async (RefreshRequest r, AuthService s) => { await s.LogoutAsync(r); return Results.NoContent(); });
        auth.MapPost("/forgot-password/start", (ForgotStartRequest r, AuthService s) => s.ForgotStartAsync(r));
        auth.MapPost("/forgot-password/complete", async (ForgotCompleteRequest r, AuthService s) =>
        {
            await s.ForgotCompleteAsync(r);
            return Results.NoContent();
        });
        auth.MapPost("/change-password", (ChangePasswordRequest r, ClaimsPrincipal u, AuthService s) =>
                s.ChangePasswordAsync(u.UserId(), u.DeviceId(), r))
            .RequireAuthorization(AnySessionPolicy);

        app.MapGet("/account", (ClaimsPrincipal u, AuthService s) => s.GetAccountAsync(u.UserId()))
            .RequireAuthorization(AnySessionPolicy);

        var vault = app.MapGroup("/vault/items").RequireAuthorization(VaultPolicy);
        vault.MapGet("/", (DateTime? since, ClaimsPrincipal u, VaultService s) => s.ListAsync(u.UserId(), since));
        vault.MapGet("/{id:guid}", (Guid id, ClaimsPrincipal u, VaultService s) => s.GetAsync(u.UserId(), id));
        vault.MapGet("/{id:guid}/versions", (Guid id, ClaimsPrincipal u, VaultService s) => s.VersionsAsync(u.UserId(), id));
        vault.MapPut("/{id:guid}", (Guid id, PutVaultItemRequest r, ClaimsPrincipal u, VaultService s) => s.PutAsync(u.UserId(), id, r));
        vault.MapDelete("/{id:guid}", async (Guid id, int expectedVersion, bool? purge, ClaimsPrincipal u, VaultService s) =>
        {
            await s.DeleteAsync(u.UserId(), id, expectedVersion, purge ?? false);
            return Results.NoContent();
        });

        var devices = app.MapGroup("/devices").RequireAuthorization(VaultPolicy);
        devices.MapGet("/", async (ClaimsPrincipal u, VaultDbContext db) =>
        {
            var me = u.DeviceId();
            var list = await db.Devices.AsNoTracking().Where(d => d.UserId == u.UserId())
                .OrderByDescending(d => d.LastSeenAt).ToListAsync();
            return list.Select(d => new DeviceDto(d.Id, d.Name, d.CreatedAt, d.LastSeenAt, d.Revoked, d.Id == me));
        });
        devices.MapDelete("/{id:guid}", async Task<Results<NoContent, NotFound>> (Guid id, ClaimsPrincipal u, VaultDbContext db, AuditService audit) =>
        {
            var userId = u.UserId();
            var device = await db.Devices.FirstOrDefaultAsync(d => d.Id == id && d.UserId == userId);
            if (device is null) return TypedResults.NotFound();
            device.Revoked = true;
            await db.RefreshTokens.Where(r => r.DeviceId == id && r.RevokedAt == null)
                .ExecuteUpdateAsync(x => x.SetProperty(r => r.RevokedAt, DateTime.UtcNow));
            audit.Record("device_revoked", userId, id.ToString());
            await db.SaveChangesAsync();
            return TypedResults.NoContent();
        });
    }

    public static Guid UserId(this ClaimsPrincipal p) =>
        Guid.Parse(p.FindFirstValue(ClaimTypes.NameIdentifier) ?? p.FindFirstValue("sub")!);

    public static Guid DeviceId(this ClaimsPrincipal p) => Guid.Parse(p.FindFirstValue("device")!);
}
