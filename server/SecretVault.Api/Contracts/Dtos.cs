namespace SecretVault.Api.Contracts;

// All binary values are standard base64 strings.

public record PreLoginRequest(string UserId);
public record PreLoginResponse(string ClientSalt, string KdfParams);

public record RegisterRequest(
    string UserId,
    string AuthKey,
    string ClientSalt,
    string KdfParams,
    string WrappedVaultKey,
    string RecoveryWrappedVaultKey,
    string RecoverySalt,
    string RecoveryAuthKey,
    string SecurityQuestion,
    string SecurityAnswer,
    string DeviceName,
    string DevicePublicKey);

public record RegisterResponse(Guid DeviceId);

public record LoginRequest(string UserId, string AuthKey);
public record LoginStep1Response(string MfaToken, string SecurityQuestion, int ExpiresIn);

public record SecurityAnswerRequest(string MfaToken, string Answer);
public record LoginStep2Response(string MfaToken, Guid ChallengeId, string DeviceNonce, int ExpiresIn);

public record DeviceProofRequest(string MfaToken, Guid DeviceId, string Signature);
public record EnrollDeviceRequest(string MfaToken, string DeviceName, string DevicePublicKey, string Signature);

public record AccountKeys(string ClientSalt, string KdfParams, string WrappedVaultKey);

public record TokenResponse(
    string AccessToken,
    string RefreshToken,
    int ExpiresIn,
    string Scope,
    Guid DeviceId,
    bool PasswordExpired,
    DateTime PasswordExpiresAt,
    AccountKeys Keys);

public record RefreshRequest(string RefreshToken);

public record ChangePasswordRequest(string CurrentAuthKey, string NewAuthKey, string NewWrappedVaultKey);

public record ForgotStartRequest(string UserId, string SecurityAnswer);
public record ForgotStartResponse(
    string ResetToken,
    string RecoveryWrappedVaultKey,
    string RecoverySalt,
    string ClientSalt,
    string KdfParams,
    int ExpiresIn);

public record ForgotCompleteRequest(string ResetToken, string RecoveryAuthKey, string NewAuthKey, string NewWrappedVaultKey);

public record AccountResponse(string UserId, DateTime PasswordChangedAt, DateTime PasswordExpiresAt, int DaysUntilExpiry);

public record VaultItemDto(Guid Id, int Version, string? Payload, DateTime UpdatedAt, bool IsDeleted);
public record VaultItemVersionDto(Guid ItemId, int Version, string Payload, DateTime CreatedAt);
public record PutVaultItemRequest(int ExpectedVersion, string Payload);
public record SyncResponse(IReadOnlyList<VaultItemDto> Items, DateTime ServerTime);

public record DeviceDto(Guid Id, string Name, DateTime CreatedAt, DateTime LastSeenAt, bool Revoked, bool Current);
