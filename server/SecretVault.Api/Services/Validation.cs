using System.Text.RegularExpressions;

namespace SecretVault.Api.Services;

public static partial class Validation
{
    [GeneratedRegex("^[a-z0-9._-]{3,64}$")]
    private static partial Regex UserIdRegex();

    [GeneratedRegex(@"^argon2id;m=\d{4,7};t=\d{1,2};p=\d{1,2}$")]
    private static partial Regex KdfRegex();

    public static string NormaliseUserId(string? userId) => (userId ?? "").Trim().ToLowerInvariant();

    public static string UserId(string? raw)
    {
        var u = NormaliseUserId(raw);
        if (!UserIdRegex().IsMatch(u))
            throw ApiException.BadRequest("INVALID_USER_ID", "User ID must be 3-64 characters: a-z, 0-9, '.', '_' or '-'.");
        return u;
    }

    public static byte[] Bytes(string? b64, string field, int min, int max)
    {
        byte[] bytes;
        try
        {
            bytes = Convert.FromBase64String(b64 ?? "");
        }
        catch (FormatException)
        {
            throw ApiException.BadRequest("INVALID_" + field.ToUpperInvariant(), $"{field} must be base64.");
        }
        if (bytes.Length < min || bytes.Length > max)
            throw ApiException.BadRequest("INVALID_" + field.ToUpperInvariant(), $"{field} has an invalid length.");
        return bytes;
    }

    /// <summary>The client-derived authentication key is exactly 32 bytes.</summary>
    public static byte[] AuthKey(string? b64, string field = "authKey") => Bytes(b64, field, 32, 32);

    /// <summary>AES-256-GCM wrapped 32-byte key: 12 nonce + 32 ciphertext + 16 tag.</summary>
    public static byte[] WrappedKey(string? b64, string field) => Bytes(b64, field, 60, 60);

    public static string KdfParams(string? kdf)
    {
        if (kdf is null || !KdfRegex().IsMatch(kdf))
            throw ApiException.BadRequest("INVALID_KDF", "Unsupported KDF parameters.");
        var m = int.Parse(kdf.Split(';')[1][2..]);
        if (m < 19 * 1024) throw ApiException.BadRequest("WEAK_KDF", "KDF memory must be at least 19 MiB.");
        return kdf;
    }

    public static string Text(string? s, string field, int min, int max)
    {
        var t = (s ?? "").Trim();
        if (t.Length < min || t.Length > max)
            throw ApiException.BadRequest("INVALID_" + field.ToUpperInvariant(), $"{field} must be {min}-{max} characters.");
        return t;
    }
}
