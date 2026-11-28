namespace SecretVault.Api.Services;

/// <summary>Expected failure with a stable machine-readable code. Messages are deliberately generic.</summary>
public class ApiException(int status, string code, string? message = null) : Exception(message ?? code)
{
    public int Status { get; } = status;
    public string Code { get; } = code;

    public static ApiException BadRequest(string code, string? msg = null) => new(400, code, msg);
    public static ApiException InvalidCredentials() => new(401, "INVALID_CREDENTIALS", "Invalid credentials.");
    public static ApiException Locked() => new(423, "ACCOUNT_LOCKED", "Too many failed attempts. Try again later.");
    public static ApiException NotFound() => new(404, "NOT_FOUND");
    public static ApiException Conflict(string code) => new(409, code);
}
