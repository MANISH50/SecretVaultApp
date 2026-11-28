using System.IdentityModel.Tokens.Jwt;
using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Extensions.Options;
using Microsoft.IdentityModel.Tokens;

namespace SecretVault.Api.Security;

public class JwtOptions
{
    public string Issuer { get; set; } = "secretvault";
    public string Audience { get; set; } = "secretvault-app";
    /// <summary>At least 32 random bytes, base64. Load from Azure Key Vault in production.</summary>
    public string SigningKey { get; set; } = "";
    public int AccessTokenMinutes { get; set; } = 15;
    public int RefreshTokenDays { get; set; } = 7;
}

public static class Scopes
{
    /// <summary>Full access to vault data.</summary>
    public const string Vault = "vault";
    /// <summary>Granted when the 30-day password lifetime has expired: only change-password is allowed.</summary>
    public const string PasswordChange = "password_change";
}

public class TokenService(IOptions<JwtOptions> options)
{
    private readonly JwtOptions _o = options.Value;

    public SymmetricSecurityKey SigningKey => CreateKey(_o.SigningKey);

    public static SymmetricSecurityKey CreateKey(string base64)
    {
        var bytes = Convert.FromBase64String(base64);
        if (bytes.Length < 32) throw new InvalidOperationException("Jwt:SigningKey must be at least 32 bytes.");
        return new SymmetricSecurityKey(bytes);
    }

    public (string token, int expiresIn) CreateAccessToken(Guid userId, Guid deviceId, string scope)
    {
        var now = DateTime.UtcNow;
        var claims = new[]
        {
            new Claim(JwtRegisteredClaimNames.Sub, userId.ToString()),
            new Claim(JwtRegisteredClaimNames.Jti, Guid.NewGuid().ToString()),
            new Claim("device", deviceId.ToString()),
            new Claim("scope", scope)
        };
        var jwt = new JwtSecurityToken(_o.Issuer, _o.Audience, claims, now, now.AddMinutes(_o.AccessTokenMinutes),
            new SigningCredentials(SigningKey, SecurityAlgorithms.HmacSha256));
        return (new JwtSecurityTokenHandler().WriteToken(jwt), _o.AccessTokenMinutes * 60);
    }

    /// <summary>Opaque random token; only its SHA-256 is persisted.</summary>
    public static (string token, byte[] hash) CreateOpaqueToken()
    {
        var raw = RandomNumberGenerator.GetBytes(32);
        var token = Base64UrlEncoder.Encode(raw);
        return (token, HashOpaque(token));
    }

    public static byte[] HashOpaque(string token) => SHA256.HashData(Encoding.ASCII.GetBytes(token));
}
