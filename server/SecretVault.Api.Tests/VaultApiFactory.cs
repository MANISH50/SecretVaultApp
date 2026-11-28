using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Security.Cryptography;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;
using SecretVault.Api.Contracts;
using SecretVault.Api.Data;
using SecretVault.Api.Security;

namespace SecretVault.Api.Tests;

public class VaultApiFactory : WebApplicationFactory<Program>
{
    private readonly string _dbPath = Path.Combine(Path.GetTempPath(), $"secretvault-test-{Guid.NewGuid():N}.db");

    protected override void ConfigureWebHost(IWebHostBuilder builder)
    {
        builder.UseEnvironment("Testing");
        builder.UseSetting("ConnectionStrings:VaultDb", $"Data Source={_dbPath}");
        builder.UseSetting("Database:Provider", "Sqlite");
        builder.UseSetting("Jwt:SigningKey", Convert.ToBase64String(RandomNumberGenerator.GetBytes(32)));
        builder.UseSetting("Security:EnumerationPepper", Convert.ToBase64String(RandomNumberGenerator.GetBytes(32)));
        // Cheap hashing parameters keep tests fast; production uses 19 MiB / t=2.
        builder.UseSetting("Hashing:MemoryKiB", "1024");
        builder.UseSetting("Hashing:Iterations", "1");
        builder.UseSetting("RateLimit:AuthPerMinute", "10000");
        builder.UseSetting("Maintenance:Enabled", "false");
    }

    public T WithDb<T>(Func<VaultDbContext, T> f)
    {
        using var scope = Services.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<VaultDbContext>();
        var result = f(db);
        db.SaveChanges();
        return result;
    }

    protected override void Dispose(bool disposing)
    {
        base.Dispose(disposing);
        Microsoft.Data.Sqlite.SqliteConnection.ClearAllPools();
        try { File.Delete(_dbPath); } catch (IOException) { }
    }
}

/// <summary>
/// Simulates the phone: it holds the Keystore-like device key and the client-derived secrets.
/// The server only ever sees authKey, wrapped keys and opaque ciphertext.
/// </summary>
public sealed class FakePhone : IDisposable
{
    public const string Question = "What was the name of your first school?";
    public const string Answer = "  Green Valley   High ";

    public string UserId { get; }
    public byte[] AuthKey { get; set; } = RandomNumberGenerator.GetBytes(32);
    public byte[] RecoveryAuthKey { get; } = RandomNumberGenerator.GetBytes(32);
    public ECDsa DeviceKey { get; } = ECDsa.Create(ECCurve.NamedCurves.nistP256);
    public Guid DeviceId { get; set; }
    public HttpClient Http { get; }
    public TokenResponse? Session { get; private set; }

    public FakePhone(HttpClient http, string? userId = null)
    {
        Http = http;
        UserId = userId ?? "user" + Guid.NewGuid().ToString("N")[..8];
    }

    public static string B64(byte[] b) => Convert.ToBase64String(b);
    public static string Rand(int n) => B64(RandomNumberGenerator.GetBytes(n));

    public async Task RegisterAsync()
    {
        var res = await Http.PostAsJsonAsync("/auth/register", new RegisterRequest(
            UserId, B64(AuthKey), Rand(16), "argon2id;m=65536;t=3;p=1", Rand(60), Rand(60), Rand(16),
            B64(RecoveryAuthKey), Question, Answer, "Pixel test", B64(DeviceKey.ExportSubjectPublicKeyInfo())));
        res.EnsureSuccessStatusCode();
        DeviceId = (await res.Content.ReadFromJsonAsync<RegisterResponse>())!.DeviceId;
    }

    public Task<HttpResponseMessage> Step1Async(byte[]? authKey = null) =>
        Http.PostAsJsonAsync("/auth/login", new LoginRequest(UserId, B64(authKey ?? AuthKey)));

    public Task<HttpResponseMessage> Step2Async(string mfaToken, string answer = "green valley high") =>
        Http.PostAsJsonAsync("/auth/mfa/security-answer", new SecurityAnswerRequest(mfaToken, answer));

    public string Sign(LoginStep2Response s2, ECDsa? key = null) =>
        B64((key ?? DeviceKey).SignData(DeviceSignature.MessageFor(s2.ChallengeId, Convert.FromBase64String(s2.DeviceNonce)),
            HashAlgorithmName.SHA256, DSASignatureFormat.Rfc3279DerSequence));

    public async Task<TokenResponse> LoginAsync()
    {
        var s1 = await (await Step1Async()).EnsureSuccessStatusCode().Content.ReadFromJsonAsync<LoginStep1Response>();
        var s2 = await (await Step2Async(s1!.MfaToken)).EnsureSuccessStatusCode().Content.ReadFromJsonAsync<LoginStep2Response>();
        var res = await Http.PostAsJsonAsync("/auth/mfa/device", new DeviceProofRequest(s2!.MfaToken, DeviceId, Sign(s2)));
        res.EnsureSuccessStatusCode();
        UseSession((await res.Content.ReadFromJsonAsync<TokenResponse>())!);
        return Session!;
    }

    public void UseSession(TokenResponse t)
    {
        Session = t;
        Http.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", t.AccessToken);
    }

    public void Dispose() => DeviceKey.Dispose();
}
