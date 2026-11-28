using System.Net;
using System.Net.Http.Json;
using System.Security.Cryptography;
using SecretVault.Api.Contracts;
using SecretVault.Api.Security;

namespace SecretVault.Api.Tests;

public class AuthTests : IClassFixture<VaultApiFactory>
{
    private readonly VaultApiFactory _f;
    public AuthTests(VaultApiFactory f) => _f = f;

    private async Task<FakePhone> NewUserAsync()
    {
        var phone = new FakePhone(_f.CreateClient());
        await phone.RegisterAsync();
        return phone;
    }

    [Fact]
    public async Task Three_step_login_grants_vault_access()
    {
        using var phone = await NewUserAsync();
        var session = await phone.LoginAsync();

        Assert.Equal(Scopes.Vault, session.Scope);
        Assert.False(session.PasswordExpired);
        Assert.Equal(HttpStatusCode.OK, (await phone.Http.GetAsync("/vault/items")).StatusCode);
    }

    [Fact]
    public async Task Vault_requires_authentication()
    {
        var res = await _f.CreateClient().GetAsync("/vault/items");
        Assert.Equal(HttpStatusCode.Unauthorized, res.StatusCode);
    }

    [Fact]
    public async Task Cannot_skip_security_question_step()
    {
        using var phone = await NewUserAsync();
        var s1 = await (await phone.Step1Async()).Content.ReadFromJsonAsync<LoginStep1Response>();

        // Step-1 token presented directly at the device (PIN) step must be rejected.
        var res = await phone.Http.PostAsJsonAsync("/auth/mfa/device",
            new DeviceProofRequest(s1!.MfaToken, phone.DeviceId, FakePhone.Rand(70)));
        Assert.Equal(HttpStatusCode.Unauthorized, res.StatusCode);
    }

    [Fact]
    public async Task Wrong_security_answer_burns_the_token()
    {
        using var phone = await NewUserAsync();
        var s1 = await (await phone.Step1Async()).Content.ReadFromJsonAsync<LoginStep1Response>();
        Assert.Equal(FakePhone.Question, s1!.SecurityQuestion);

        Assert.Equal(HttpStatusCode.Unauthorized, (await phone.Step2Async(s1.MfaToken, "wrong")).StatusCode);
        Assert.Equal(HttpStatusCode.Unauthorized, (await phone.Step2Async(s1.MfaToken)).StatusCode);
    }

    [Fact]
    public async Task Security_answer_is_normalised()
    {
        using var phone = await NewUserAsync();
        var s1 = await (await phone.Step1Async()).Content.ReadFromJsonAsync<LoginStep1Response>();
        Assert.Equal(HttpStatusCode.OK, (await phone.Step2Async(s1!.MfaToken, "GREEN valley HIGH")).StatusCode);
    }

    [Fact]
    public async Task Signature_from_another_key_is_rejected()
    {
        using var phone = await NewUserAsync();
        var s1 = await (await phone.Step1Async()).Content.ReadFromJsonAsync<LoginStep1Response>();
        var s2 = await (await phone.Step2Async(s1!.MfaToken)).Content.ReadFromJsonAsync<LoginStep2Response>();
        using var attackerKey = ECDsa.Create(ECCurve.NamedCurves.nistP256);

        var res = await phone.Http.PostAsJsonAsync("/auth/mfa/device",
            new DeviceProofRequest(s2!.MfaToken, phone.DeviceId, phone.Sign(s2, attackerKey)));
        Assert.Equal(HttpStatusCode.Unauthorized, res.StatusCode);
    }

    [Fact]
    public async Task New_device_can_enroll_after_password_and_answer()
    {
        using var phone = await NewUserAsync();
        using var newKey = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var s1 = await (await phone.Step1Async()).Content.ReadFromJsonAsync<LoginStep1Response>();
        var s2 = await (await phone.Step2Async(s1!.MfaToken)).Content.ReadFromJsonAsync<LoginStep2Response>();

        var res = await phone.Http.PostAsJsonAsync("/auth/mfa/enroll-device", new EnrollDeviceRequest(
            s2!.MfaToken, "New phone", FakePhone.B64(newKey.ExportSubjectPublicKeyInfo()), phone.Sign(s2, newKey)));
        res.EnsureSuccessStatusCode();
        var token = await res.Content.ReadFromJsonAsync<TokenResponse>();
        Assert.NotEqual(phone.DeviceId, token!.DeviceId);
    }

    [Fact]
    public async Task Account_locks_after_five_failures()
    {
        using var phone = await NewUserAsync();
        for (var i = 0; i < 5; i++)
            Assert.Equal(HttpStatusCode.Unauthorized, (await phone.Step1Async(RandomNumberGenerator.GetBytes(32))).StatusCode);

        // Even the right password is refused while locked.
        Assert.Equal((HttpStatusCode)423, (await phone.Step1Async()).StatusCode);
    }

    [Fact]
    public async Task Unknown_user_gets_generic_error_and_stable_fake_salt()
    {
        var http = _f.CreateClient();
        var a = await (await http.PostAsJsonAsync("/auth/prelogin", new PreLoginRequest("nobody-here"))).Content.ReadFromJsonAsync<PreLoginResponse>();
        var b = await (await http.PostAsJsonAsync("/auth/prelogin", new PreLoginRequest("NOBODY-HERE"))).Content.ReadFromJsonAsync<PreLoginResponse>();
        Assert.Equal(a!.ClientSalt, b!.ClientSalt);

        var res = await http.PostAsJsonAsync("/auth/login", new LoginRequest("nobody-here", FakePhone.Rand(32)));
        Assert.Equal(HttpStatusCode.Unauthorized, res.StatusCode);
    }

    [Fact]
    public async Task Duplicate_user_id_is_rejected()
    {
        using var phone = await NewUserAsync();
        using var again = new FakePhone(_f.CreateClient(), phone.UserId.ToUpperInvariant());
        await Assert.ThrowsAsync<HttpRequestException>(again.RegisterAsync);
    }

    [Fact]
    public async Task Password_expires_after_30_days_and_must_be_changed()
    {
        using var phone = await NewUserAsync();
        _f.WithDb(db => db.Users.Single(u => u.UserName == phone.UserId).PasswordChangedAt = DateTime.UtcNow.AddDays(-31));

        var session = await phone.LoginAsync();
        Assert.True(session.PasswordExpired);
        Assert.Equal(Scopes.PasswordChange, session.Scope);
        Assert.Equal(HttpStatusCode.Forbidden, (await phone.Http.GetAsync("/vault/items")).StatusCode);

        // Reusing the same password is not allowed.
        var reuse = await phone.Http.PostAsJsonAsync("/auth/change-password",
            new ChangePasswordRequest(FakePhone.B64(phone.AuthKey), FakePhone.B64(phone.AuthKey), FakePhone.Rand(60)));
        Assert.Equal(HttpStatusCode.BadRequest, reuse.StatusCode);

        var newKey = RandomNumberGenerator.GetBytes(32);
        var res = await phone.Http.PostAsJsonAsync("/auth/change-password",
            new ChangePasswordRequest(FakePhone.B64(phone.AuthKey), FakePhone.B64(newKey), FakePhone.Rand(60)));
        res.EnsureSuccessStatusCode();
        phone.UseSession((await res.Content.ReadFromJsonAsync<TokenResponse>())!);
        Assert.Equal(HttpStatusCode.OK, (await phone.Http.GetAsync("/vault/items")).StatusCode);

        var account = await phone.Http.GetFromJsonAsync<AccountResponse>("/account");
        Assert.InRange(account!.DaysUntilExpiry, 29, 30);
    }

    [Fact]
    public async Task Forgot_password_requires_answer_and_recovery_code()
    {
        using var phone = await NewUserAsync();
        var start = await phone.Http.PostAsJsonAsync("/auth/forgot-password/start",
            new ForgotStartRequest(phone.UserId, "green valley high"));
        start.EnsureSuccessStatusCode();
        var s = await start.Content.ReadFromJsonAsync<ForgotStartResponse>();
        Assert.Equal(60, Convert.FromBase64String(s!.RecoveryWrappedVaultKey).Length);

        // Without the recovery code proof the reset fails (and the token is burnt).
        var bad = await phone.Http.PostAsJsonAsync("/auth/forgot-password/complete",
            new ForgotCompleteRequest(s.ResetToken, FakePhone.Rand(32), FakePhone.Rand(32), FakePhone.Rand(60)));
        Assert.Equal(HttpStatusCode.Unauthorized, bad.StatusCode);

        s = await (await phone.Http.PostAsJsonAsync("/auth/forgot-password/start",
            new ForgotStartRequest(phone.UserId, "green valley high"))).Content.ReadFromJsonAsync<ForgotStartResponse>();
        var newKey = RandomNumberGenerator.GetBytes(32);
        var ok = await phone.Http.PostAsJsonAsync("/auth/forgot-password/complete",
            new ForgotCompleteRequest(s!.ResetToken, FakePhone.B64(phone.RecoveryAuthKey), FakePhone.B64(newKey), FakePhone.Rand(60)));
        Assert.Equal(HttpStatusCode.NoContent, ok.StatusCode);

        Assert.Equal(HttpStatusCode.Unauthorized, (await phone.Step1Async()).StatusCode);
        phone.AuthKey = newKey;
        await phone.LoginAsync();
    }

    [Fact]
    public async Task Refresh_token_rotates_and_reuse_revokes_everything()
    {
        using var phone = await NewUserAsync();
        var first = await phone.LoginAsync();

        var second = await (await phone.Http.PostAsJsonAsync("/auth/refresh", new RefreshRequest(first.RefreshToken)))
            .EnsureSuccessStatusCode().Content.ReadFromJsonAsync<TokenResponse>();

        // Replaying the old token is treated as theft...
        Assert.Equal(HttpStatusCode.Unauthorized,
            (await phone.Http.PostAsJsonAsync("/auth/refresh", new RefreshRequest(first.RefreshToken))).StatusCode);
        // ...and the legitimately rotated token is revoked too.
        Assert.Equal(HttpStatusCode.Unauthorized,
            (await phone.Http.PostAsJsonAsync("/auth/refresh", new RefreshRequest(second!.RefreshToken))).StatusCode);
    }

    [Fact]
    public async Task Server_stores_no_plaintext_secrets()
    {
        using var phone = await NewUserAsync();
        var user = _f.WithDb(db => db.Users.Single(u => u.UserName == phone.UserId));
        Assert.StartsWith("$argon2id$", user.AuthHash);
        Assert.StartsWith("$argon2id$", user.SecurityAnswerHash);
        Assert.StartsWith("$argon2id$", user.RecoveryAuthHash);
        Assert.DoesNotContain("green", user.SecurityAnswerHash, StringComparison.OrdinalIgnoreCase);
    }

    [Fact]
    public async Task Security_headers_are_set()
    {
        var res = await _f.CreateClient().GetAsync("/health");
        Assert.Equal("nosniff", res.Headers.GetValues("X-Content-Type-Options").Single());
        Assert.Equal("no-store", res.Headers.CacheControl!.ToString());
    }
}
