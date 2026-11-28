using System.Security.Cryptography;
using System.Text;
using Konscious.Security.Cryptography;
using Microsoft.Extensions.Options;

namespace SecretVault.Api.Security;

public class HashingOptions
{
    /// <summary>Memory in KiB. OWASP minimum for Argon2id is 19 MiB with t=2, p=1.</summary>
    public int MemoryKiB { get; set; } = 19 * 1024;
    public int Iterations { get; set; } = 2;
    public int Parallelism { get; set; } = 1;
}

/// <summary>
/// Argon2id hashing producing PHC strings: $argon2id$v=19$m=..,t=..,p=..$salt$hash.
/// Parameters are embedded so they can be raised later without breaking old hashes.
/// </summary>
public class SecretHasher
{
    private const int SaltLength = 16;
    private const int HashLength = 32;
    private readonly HashingOptions _o;

    public SecretHasher(IOptions<HashingOptions> options)
    {
        _o = options.Value;
        _dummy = new Lazy<string>(() => Hash(RandomNumberGenerator.GetBytes(32)));
    }

    public string Hash(ReadOnlySpan<byte> secret)
    {
        var salt = RandomNumberGenerator.GetBytes(SaltLength);
        var hash = Compute(secret.ToArray(), salt, _o.MemoryKiB, _o.Iterations, _o.Parallelism);
        return $"$argon2id$v=19$m={_o.MemoryKiB},t={_o.Iterations},p={_o.Parallelism}" +
               $"${Convert.ToBase64String(salt)}${Convert.ToBase64String(hash)}";
    }

    public string Hash(string secret) => Hash(Encoding.UTF8.GetBytes(secret));

    public bool Verify(string phc, ReadOnlySpan<byte> secret)
    {
        var parts = phc.Split('$');
        // ["", "argon2id", "v=19", "m=..,t=..,p=..", salt, hash]
        if (parts.Length != 6 || parts[1] != "argon2id") return false;
        var p = parts[3].Split(',').Select(kv => kv.Split('=')).ToDictionary(kv => kv[0], kv => int.Parse(kv[1]));
        var salt = Convert.FromBase64String(parts[4]);
        var expected = Convert.FromBase64String(parts[5]);
        var actual = Compute(secret.ToArray(), salt, p["m"], p["t"], p["p"]);
        return CryptographicOperations.FixedTimeEquals(actual, expected);
    }

    public bool Verify(string phc, string secret) => Verify(phc, Encoding.UTF8.GetBytes(secret));

    /// <summary>Hash that is verified against when the user doesn't exist, so timing doesn't reveal it.</summary>
    public string DummyHash => _dummy.Value;
    private readonly Lazy<string> _dummy;

    private static byte[] Compute(byte[] secret, byte[] salt, int m, int t, int p)
    {
        try
        {
            using var argon = new Argon2id(secret)
            {
                Salt = salt,
                MemorySize = m,
                Iterations = t,
                DegreeOfParallelism = p
            };
            return argon.GetBytes(HashLength);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(secret);
        }
    }

    /// <summary>Normalises a security answer so "  New York " and "new york" match.</summary>
    public static string NormaliseAnswer(string answer) =>
        string.Join(' ', answer.Trim().ToLowerInvariant().Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));

    public static byte[] Sha256(ReadOnlySpan<byte> data) => SHA256.HashData(data);
}
