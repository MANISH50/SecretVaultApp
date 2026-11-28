namespace SecretVault.Api.Services;

public class SecurityPolicyOptions
{
    /// <summary>Master password must be changed every N days (monthly by default).</summary>
    public int PasswordMaxAgeDays { get; set; } = 30;
    /// <summary>The new password may not equal any of the last N passwords.</summary>
    public int PasswordHistoryCount { get; set; } = 5;
    public int MaxFailedAttempts { get; set; } = 5;
    public int LockoutMinutes { get; set; } = 15;
    public int MfaTokenMinutes { get; set; } = 5;
    /// <summary>Secret used to derive fake salts for unknown user IDs (prevents user enumeration). Base64.</summary>
    public string EnumerationPepper { get; set; } = "";
}
