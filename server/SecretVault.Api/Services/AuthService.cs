using System.Security.Cryptography;
using System.Text;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using SecretVault.Api.Contracts;
using SecretVault.Api.Data;
using SecretVault.Api.Security;

namespace SecretVault.Api.Services;

/// <summary>
/// Login is three ordered steps, each gated by a single-use MFA token:
///   1. user ID + authKey (derived from the master password on the phone)
///   2. security question answer
///   3. phone PIN, proven by a signature from the enrolled device's Keystore key
/// </summary>
public class AuthService(
    VaultDbContext db,
    SecretHasher hasher,
    TokenService tokens,
    AuditService audit,
    IOptions<SecurityPolicyOptions> policyOptions,
    IOptions<JwtOptions> jwtOptions)
{
    private readonly SecurityPolicyOptions _policy = policyOptions.Value;
    private readonly JwtOptions _jwt = jwtOptions.Value;
    private const string DefaultKdf = "argon2id;m=65536;t=3;p=1";

    // ---------------------------------------------------------------- prelogin / register

    public async Task<PreLoginResponse> PreLoginAsync(PreLoginRequest req)
    {
        var userName = Validation.NormaliseUserId(req.UserId);
        var user = await db.Users.AsNoTracking().FirstOrDefaultAsync(u => u.UserName == userName);
        if (user is not null)
            return new PreLoginResponse(Convert.ToBase64String(user.ClientSalt), user.KdfParams);

        // Unknown user: return a stable fake salt so the response doesn't reveal whether the account exists.
        var pepper = Convert.FromBase64String(_policy.EnumerationPepper);
        var fake = HMACSHA256.HashData(pepper, Encoding.UTF8.GetBytes(userName))[..16];
        return new PreLoginResponse(Convert.ToBase64String(fake), DefaultKdf);
    }

    public async Task<RegisterResponse> RegisterAsync(RegisterRequest req)
    {
        var userName = Validation.UserId(req.UserId);
        var authKey = Validation.AuthKey(req.AuthKey);
        var recoveryAuthKey = Validation.AuthKey(req.RecoveryAuthKey, "recoveryAuthKey");
        var question = Validation.Text(req.SecurityQuestion, "securityQuestion", 5, 200);
        var answer = SecretHasher.NormaliseAnswer(Validation.Text(req.SecurityAnswer, "securityAnswer", 3, 200));
        var publicKey = Validation.Bytes(req.DevicePublicKey, "devicePublicKey", 64, 512);
        if (!DeviceSignature.IsValidPublicKey(publicKey))
            throw ApiException.BadRequest("INVALID_DEVICEPUBLICKEY", "Device key must be an EC P-256 public key.");

        if (await db.Users.AnyAsync(u => u.UserName == userName))
            throw ApiException.Conflict("USER_EXISTS");

        var user = new User
        {
            UserName = userName,
            AuthHash = hasher.Hash(authKey),
            ClientSalt = Validation.Bytes(req.ClientSalt, "clientSalt", 16, 64),
            KdfParams = Validation.KdfParams(req.KdfParams),
            WrappedVaultKey = Validation.WrappedKey(req.WrappedVaultKey, "wrappedVaultKey"),
            RecoveryWrappedVaultKey = Validation.WrappedKey(req.RecoveryWrappedVaultKey, "recoveryWrappedVaultKey"),
            RecoverySalt = Validation.Bytes(req.RecoverySalt, "recoverySalt", 16, 64),
            RecoveryAuthHash = hasher.Hash(recoveryAuthKey),
            SecurityQuestion = question,
            SecurityAnswerHash = hasher.Hash(answer),
        };
        var device = new Device
        {
            UserId = user.Id,
            Name = Validation.Text(req.DeviceName, "deviceName", 1, 100),
            PublicKey = publicKey
        };
        user.Devices.Add(device);
        db.Users.Add(user);
        db.PasswordHistory.Add(new PasswordHistory { UserId = user.Id, AuthHash = user.AuthHash });
        audit.Record("register", user.Id);
        await db.SaveChangesAsync();
        return new RegisterResponse(device.Id);
    }

    // ---------------------------------------------------------------- login steps

    public async Task<LoginStep1Response> LoginAsync(LoginRequest req)
    {
        var userName = Validation.NormaliseUserId(req.UserId);
        var authKey = Validation.AuthKey(req.AuthKey);
        var user = await db.Users.FirstOrDefaultAsync(u => u.UserName == userName);
        if (user is null)
        {
            hasher.Verify(hasher.DummyHash, authKey); // equalise timing
            throw ApiException.InvalidCredentials();
        }
        EnsureNotLocked(user);
        if (!hasher.Verify(user.AuthHash, authKey))
        {
            await RegisterFailureAsync(user, "login_password_failed");
            throw ApiException.InvalidCredentials();
        }

        var token = IssueChallenge(user.Id, MfaStep.SecurityQuestion);
        audit.Record("login_password_ok", user.Id);
        await db.SaveChangesAsync();
        return new LoginStep1Response(token, user.SecurityQuestion, _policy.MfaTokenMinutes * 60);
    }

    public async Task<LoginStep2Response> AnswerSecurityQuestionAsync(SecurityAnswerRequest req)
    {
        var (challenge, user) = await ConsumeChallengeAsync(req.MfaToken, MfaStep.SecurityQuestion);
        EnsureNotLocked(user);
        if (!hasher.Verify(user.SecurityAnswerHash, SecretHasher.NormaliseAnswer(req.Answer ?? "")))
        {
            // The challenge is already consumed: a wrong answer sends the user back to step 1.
            await RegisterFailureAsync(user, "login_answer_failed");
            throw ApiException.InvalidCredentials();
        }

        var nonce = RandomNumberGenerator.GetBytes(32);
        var token = IssueChallenge(user.Id, MfaStep.Device, nonce, out var next);
        audit.Record("login_answer_ok", user.Id);
        await db.SaveChangesAsync();
        return new LoginStep2Response(token, next.Id, Convert.ToBase64String(nonce), _policy.MfaTokenMinutes * 60);
    }

    /// <summary>Step 3 on an enrolled phone: the app verified the PIN locally, then signed the nonce.</summary>
    public async Task<TokenResponse> CompleteWithDeviceAsync(DeviceProofRequest req)
    {
        var (challenge, user) = await ConsumeChallengeAsync(req.MfaToken, MfaStep.Device);
        EnsureNotLocked(user);
        var device = await db.Devices.FirstOrDefaultAsync(d => d.Id == req.DeviceId && d.UserId == user.Id && !d.Revoked);
        var signature = Validation.Bytes(req.Signature, "signature", 8, 128);
        if (device is null || !DeviceSignature.Verify(device.PublicKey,
                DeviceSignature.MessageFor(challenge.Id, challenge.DeviceNonce!), signature))
        {
            await RegisterFailureAsync(user, "login_device_failed");
            throw ApiException.InvalidCredentials();
        }
        device.LastSeenAt = DateTime.UtcNow;
        return await FinishLoginAsync(user, device, "login_ok");
    }

    /// <summary>Step 3 on a new phone: enroll its Keystore key (proof of possession required).</summary>
    public async Task<TokenResponse> EnrollDeviceAsync(EnrollDeviceRequest req)
    {
        var (challenge, user) = await ConsumeChallengeAsync(req.MfaToken, MfaStep.Device);
        EnsureNotLocked(user);
        var publicKey = Validation.Bytes(req.DevicePublicKey, "devicePublicKey", 64, 512);
        var signature = Validation.Bytes(req.Signature, "signature", 8, 128);
        if (!DeviceSignature.IsValidPublicKey(publicKey) ||
            !DeviceSignature.Verify(publicKey, DeviceSignature.MessageFor(challenge.Id, challenge.DeviceNonce!), signature))
            throw ApiException.BadRequest("INVALID_DEVICE_PROOF");

        var device = new Device
        {
            UserId = user.Id,
            Name = Validation.Text(req.DeviceName, "deviceName", 1, 100),
            PublicKey = publicKey
        };
        db.Devices.Add(device);
        return await FinishLoginAsync(user, device, "device_enrolled");
    }

    private async Task<TokenResponse> FinishLoginAsync(User user, Device device, string auditType)
    {
        user.FailedAttempts = 0;
        user.LockoutUntil = null;
        var expiresAt = PasswordExpiresAt(user);
        var expired = DateTime.UtcNow >= expiresAt;
        var scope = expired ? Scopes.PasswordChange : Scopes.Vault;
        audit.Record(auditType, user.Id, expired ? "password_expired" : null);
        var response = IssueTokens(user, device.Id, scope, expired, expiresAt);
        await db.SaveChangesAsync();
        return response;
    }

    // ---------------------------------------------------------------- tokens

    public async Task<TokenResponse> RefreshAsync(RefreshRequest req)
    {
        var hash = TokenService.HashOpaque(req.RefreshToken ?? "");
        var existing = await db.RefreshTokens.FirstOrDefaultAsync(r => r.TokenHash == hash);
        if (existing is null) throw ApiException.InvalidCredentials();

        if (existing.RevokedAt is not null)
        {
            // Reuse of a rotated token means it was stolen: revoke every session of this user.
            await db.RefreshTokens.Where(r => r.UserId == existing.UserId && r.RevokedAt == null)
                .ExecuteUpdateAsync(s => s.SetProperty(r => r.RevokedAt, DateTime.UtcNow));
            audit.Record("refresh_token_reuse", existing.UserId);
            await db.SaveChangesAsync();
            throw ApiException.InvalidCredentials();
        }
        if (existing.ExpiresAt <= DateTime.UtcNow) throw ApiException.InvalidCredentials();

        var device = await db.Devices.FirstOrDefaultAsync(d => d.Id == existing.DeviceId && !d.Revoked);
        if (device is null) throw ApiException.InvalidCredentials();

        var user = await db.Users.FirstAsync(u => u.Id == existing.UserId);
        existing.RevokedAt = DateTime.UtcNow;
        var expiresAt = PasswordExpiresAt(user);
        var expired = DateTime.UtcNow >= expiresAt;
        var response = IssueTokens(user, device.Id, expired ? Scopes.PasswordChange : Scopes.Vault, expired, expiresAt);
        device.LastSeenAt = DateTime.UtcNow;
        await db.SaveChangesAsync();
        return response;
    }

    public async Task LogoutAsync(RefreshRequest req)
    {
        var hash = TokenService.HashOpaque(req.RefreshToken ?? "");
        var existing = await db.RefreshTokens.FirstOrDefaultAsync(r => r.TokenHash == hash && r.RevokedAt == null);
        if (existing is null) return;
        existing.RevokedAt = DateTime.UtcNow;
        audit.Record("logout", existing.UserId);
        await db.SaveChangesAsync();
    }

    // ---------------------------------------------------------------- password lifecycle

    public async Task<TokenResponse> ChangePasswordAsync(Guid userId, Guid deviceId, ChangePasswordRequest req)
    {
        var user = await db.Users.FirstAsync(u => u.Id == userId);
        EnsureNotLocked(user);
        var current = Validation.AuthKey(req.CurrentAuthKey, "currentAuthKey");
        var next = Validation.AuthKey(req.NewAuthKey, "newAuthKey");
        if (!hasher.Verify(user.AuthHash, current))
        {
            await RegisterFailureAsync(user, "change_password_failed");
            throw ApiException.InvalidCredentials();
        }
        await SetNewPasswordAsync(user, next, Validation.WrappedKey(req.NewWrappedVaultKey, "newWrappedVaultKey"));

        // Sign out every other session; keep this device signed in with a fresh token.
        await db.RefreshTokens.Where(r => r.UserId == user.Id && r.RevokedAt == null)
            .ExecuteUpdateAsync(s => s.SetProperty(r => r.RevokedAt, DateTime.UtcNow));
        audit.Record("password_changed", user.Id);
        var response = IssueTokens(user, deviceId, Scopes.Vault, false, PasswordExpiresAt(user));
        await db.SaveChangesAsync();
        return response;
    }

    /// <summary>Forgot password, part 1: security answer unlocks the recovery-wrapped vault key.</summary>
    public async Task<ForgotStartResponse> ForgotStartAsync(ForgotStartRequest req)
    {
        var userName = Validation.NormaliseUserId(req.UserId);
        var user = await db.Users.FirstOrDefaultAsync(u => u.UserName == userName);
        var answer = SecretHasher.NormaliseAnswer(req.SecurityAnswer ?? "");
        if (user is null)
        {
            hasher.Verify(hasher.DummyHash, answer);
            throw ApiException.InvalidCredentials();
        }
        EnsureNotLocked(user);
        if (!hasher.Verify(user.SecurityAnswerHash, answer))
        {
            await RegisterFailureAsync(user, "forgot_answer_failed");
            throw ApiException.InvalidCredentials();
        }
        var token = IssueChallenge(user.Id, MfaStep.PasswordReset);
        audit.Record("forgot_started", user.Id);
        await db.SaveChangesAsync();
        return new ForgotStartResponse(token,
            Convert.ToBase64String(user.RecoveryWrappedVaultKey),
            Convert.ToBase64String(user.RecoverySalt),
            Convert.ToBase64String(user.ClientSalt),
            user.KdfParams,
            _policy.MfaTokenMinutes * 60);
    }

    /// <summary>Forgot password, part 2: the phone proves it holds the recovery code and sets a new password.</summary>
    public async Task ForgotCompleteAsync(ForgotCompleteRequest req)
    {
        var (_, user) = await ConsumeChallengeAsync(req.ResetToken, MfaStep.PasswordReset);
        EnsureNotLocked(user);
        var recoveryAuthKey = Validation.AuthKey(req.RecoveryAuthKey, "recoveryAuthKey");
        if (!hasher.Verify(user.RecoveryAuthHash, recoveryAuthKey))
        {
            await RegisterFailureAsync(user, "forgot_recovery_failed");
            throw ApiException.InvalidCredentials();
        }
        await SetNewPasswordAsync(user, Validation.AuthKey(req.NewAuthKey, "newAuthKey"),
            Validation.WrappedKey(req.NewWrappedVaultKey, "newWrappedVaultKey"));
        user.FailedAttempts = 0;
        user.LockoutUntil = null;
        await db.RefreshTokens.Where(r => r.UserId == user.Id && r.RevokedAt == null)
            .ExecuteUpdateAsync(s => s.SetProperty(r => r.RevokedAt, DateTime.UtcNow));
        audit.Record("password_reset_via_recovery", user.Id);
        await db.SaveChangesAsync();
    }

    public async Task<AccountResponse> GetAccountAsync(Guid userId)
    {
        var user = await db.Users.AsNoTracking().FirstAsync(u => u.Id == userId);
        var expiresAt = PasswordExpiresAt(user);
        var days = (int)Math.Max(0, Math.Ceiling((expiresAt - DateTime.UtcNow).TotalDays));
        return new AccountResponse(user.UserName, user.PasswordChangedAt, expiresAt, days);
    }

    // ---------------------------------------------------------------- helpers

    private async Task SetNewPasswordAsync(User user, byte[] newAuthKey, byte[] newWrappedVaultKey)
    {
        var recent = await db.PasswordHistory.Where(p => p.UserId == user.Id)
            .OrderByDescending(p => p.CreatedAt).Take(_policy.PasswordHistoryCount).ToListAsync();
        if (recent.Any(p => hasher.Verify(p.AuthHash, newAuthKey)) || hasher.Verify(user.AuthHash, newAuthKey))
            throw ApiException.BadRequest("PASSWORD_REUSED", $"Choose a password you haven't used in your last {_policy.PasswordHistoryCount} changes.");

        user.AuthHash = hasher.Hash(newAuthKey);
        user.WrappedVaultKey = newWrappedVaultKey;
        user.PasswordChangedAt = DateTime.UtcNow;
        db.PasswordHistory.Add(new PasswordHistory { UserId = user.Id, AuthHash = user.AuthHash });

        // Keep only the last N history rows.
        var stale = await db.PasswordHistory.Where(p => p.UserId == user.Id)
            .OrderByDescending(p => p.CreatedAt).Skip(_policy.PasswordHistoryCount - 1).ToListAsync();
        db.PasswordHistory.RemoveRange(stale);
    }

    private DateTime PasswordExpiresAt(User user) => user.PasswordChangedAt.AddDays(_policy.PasswordMaxAgeDays);

    private void EnsureNotLocked(User user)
    {
        if (user.LockoutUntil is { } until && until > DateTime.UtcNow) throw ApiException.Locked();
    }

    private async Task RegisterFailureAsync(User user, string auditType)
    {
        user.FailedAttempts++;
        if (user.FailedAttempts >= _policy.MaxFailedAttempts)
        {
            user.LockoutUntil = DateTime.UtcNow.AddMinutes(_policy.LockoutMinutes);
            user.FailedAttempts = 0;
            audit.Record("account_locked", user.Id);
        }
        audit.Record(auditType, user.Id);
        await db.SaveChangesAsync();
    }

    private string IssueChallenge(Guid userId, MfaStep step, byte[]? nonce = null) =>
        IssueChallenge(userId, step, nonce, out _);

    private string IssueChallenge(Guid userId, MfaStep step, byte[]? nonce, out MfaChallenge challenge)
    {
        var (token, hash) = TokenService.CreateOpaqueToken();
        challenge = new MfaChallenge
        {
            UserId = userId,
            TokenHash = hash,
            Step = step,
            DeviceNonce = nonce,
            ExpiresAt = DateTime.UtcNow.AddMinutes(_policy.MfaTokenMinutes)
        };
        db.MfaChallenges.Add(challenge);
        return token;
    }

    /// <summary>Validates and burns an MFA token. A token is only valid for the exact step it was issued for.</summary>
    private async Task<(MfaChallenge, User)> ConsumeChallengeAsync(string? token, MfaStep step)
    {
        var hash = TokenService.HashOpaque(token ?? "");
        var challenge = await db.MfaChallenges.FirstOrDefaultAsync(c => c.TokenHash == hash);
        if (challenge is null || challenge.Consumed || challenge.Step != step || challenge.ExpiresAt <= DateTime.UtcNow)
            throw new ApiException(401, "MFA_TOKEN_INVALID", "Your sign-in session expired. Start again.");
        challenge.Consumed = true;
        var user = await db.Users.FirstAsync(u => u.Id == challenge.UserId);
        await db.SaveChangesAsync();
        return (challenge, user);
    }

    private TokenResponse IssueTokens(User user, Guid deviceId, string scope, bool expired, DateTime expiresAt)
    {
        var (access, expiresIn) = tokens.CreateAccessToken(user.Id, deviceId, scope);
        var (refresh, hash) = TokenService.CreateOpaqueToken();
        db.RefreshTokens.Add(new RefreshToken
        {
            UserId = user.Id,
            DeviceId = deviceId,
            TokenHash = hash,
            Scope = scope,
            ExpiresAt = DateTime.UtcNow.AddDays(_jwt.RefreshTokenDays)
        });
        return new TokenResponse(access, refresh, expiresIn, scope, deviceId, expired, expiresAt,
            new AccountKeys(Convert.ToBase64String(user.ClientSalt), user.KdfParams,
                Convert.ToBase64String(user.WrappedVaultKey)));
    }
}
