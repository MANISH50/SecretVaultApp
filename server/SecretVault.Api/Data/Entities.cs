namespace SecretVault.Api.Data;

/// <summary>
/// A vault account. The server never stores the master password, the vault key or any plaintext secret.
/// Everything that unlocks data is either a one-way Argon2id hash (PHC string) or an opaque
/// client-side ciphertext ("wrapped" key).
/// </summary>
public class User
{
    public Guid Id { get; set; } = Guid.NewGuid();

    /// <summary>Normalised (lower-case, trimmed) login identifier.</summary>
    public string UserName { get; set; } = "";

    /// <summary>Argon2id(authKey) where authKey is derived on the device from the master password.</summary>
    public string AuthHash { get; set; } = "";

    /// <summary>Salt the client uses for its own master-password KDF (not secret, fixed per account).</summary>
    public byte[] ClientSalt { get; set; } = [];

    /// <summary>Client KDF parameters, e.g. "argon2id;m=65536;t=3;p=1".</summary>
    public string KdfParams { get; set; } = "";

    /// <summary>Vault key encrypted (AES-256-GCM) with the client's masterKey.</summary>
    public byte[] WrappedVaultKey { get; set; } = [];

    /// <summary>Vault key encrypted with a key derived from (recovery code + security answer).</summary>
    public byte[] RecoveryWrappedVaultKey { get; set; } = [];
    public byte[] RecoverySalt { get; set; } = [];

    /// <summary>Argon2id(recoveryAuthKey): proof the client really holds the recovery code.</summary>
    public string RecoveryAuthHash { get; set; } = "";

    public string SecurityQuestion { get; set; } = "";
    public string SecurityAnswerHash { get; set; } = "";

    public DateTime CreatedAt { get; set; } = DateTime.UtcNow;
    public DateTime PasswordChangedAt { get; set; } = DateTime.UtcNow;

    public int FailedAttempts { get; set; }
    public DateTime? LockoutUntil { get; set; }

    public List<Device> Devices { get; set; } = [];
}

public class PasswordHistory
{
    public long Id { get; set; }
    public Guid UserId { get; set; }
    public string AuthHash { get; set; } = "";
    public DateTime CreatedAt { get; set; } = DateTime.UtcNow;
}

/// <summary>An enrolled phone. PublicKey is an EC P-256 key held in Android Keystore (SPKI DER).</summary>
public class Device
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Guid UserId { get; set; }
    public string Name { get; set; } = "";
    public byte[] PublicKey { get; set; } = [];
    public DateTime CreatedAt { get; set; } = DateTime.UtcNow;
    public DateTime LastSeenAt { get; set; } = DateTime.UtcNow;
    public bool Revoked { get; set; }
}

public class RefreshToken
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Guid UserId { get; set; }
    public Guid DeviceId { get; set; }
    public byte[] TokenHash { get; set; } = [];
    public string Scope { get; set; } = "";
    public DateTime CreatedAt { get; set; } = DateTime.UtcNow;
    public DateTime ExpiresAt { get; set; }
    public DateTime? RevokedAt { get; set; }
}

public enum MfaStep
{
    SecurityQuestion = 1,
    Device = 2,
    PasswordReset = 3
}

/// <summary>Single-use, short-lived token that carries a login through its MFA steps in order.</summary>
public class MfaChallenge
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Guid UserId { get; set; }
    public byte[] TokenHash { get; set; } = [];
    public MfaStep Step { get; set; }
    public byte[]? DeviceNonce { get; set; }
    public DateTime ExpiresAt { get; set; }
    public bool Consumed { get; set; }
}

/// <summary>Current (latest) version of a vault entry. Payload is nonce||ciphertext||tag produced on the phone.</summary>
public class VaultItem
{
    public Guid Id { get; set; }
    public Guid UserId { get; set; }
    public int Version { get; set; }
    public byte[] Payload { get; set; } = [];
    public DateTime UpdatedAt { get; set; } = DateTime.UtcNow;
    public bool IsDeleted { get; set; }
    public DateTime? DeletedAt { get; set; }
}

/// <summary>Previous versions of an entry. At most <see cref="Services.VaultService.MaxOldVersions"/> are kept.</summary>
public class VaultItemVersion
{
    public long Id { get; set; }
    public Guid ItemId { get; set; }
    public Guid UserId { get; set; }
    public int Version { get; set; }
    public byte[] Payload { get; set; } = [];
    public DateTime CreatedAt { get; set; } = DateTime.UtcNow;
}

public class AuditEvent
{
    public long Id { get; set; }
    public Guid? UserId { get; set; }
    public string Type { get; set; } = "";
    public string? Ip { get; set; }
    public string? Detail { get; set; }
    public DateTime At { get; set; } = DateTime.UtcNow;
}
