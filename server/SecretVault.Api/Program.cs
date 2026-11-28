using System.Threading.RateLimiting;
using Azure.Identity;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.HttpOverrides;
using Microsoft.EntityFrameworkCore;
using Microsoft.IdentityModel.Tokens;
using SecretVault.Api.Data;
using SecretVault.Api.Endpoints;
using SecretVault.Api.Security;
using SecretVault.Api.Services;

var builder = WebApplication.CreateBuilder(args);

// Secrets (Jwt:SigningKey, Security:EnumerationPepper) come from Azure Key Vault in production,
// read with the App Service's Managed Identity. Nothing secret lives in appsettings.json.
if (builder.Configuration["KeyVault:Uri"] is { Length: > 0 } kvUri)
    builder.Configuration.AddAzureKeyVault(new Uri(kvUri), new DefaultAzureCredential());

builder.Services.Configure<JwtOptions>(builder.Configuration.GetSection("Jwt"));
builder.Services.Configure<HashingOptions>(builder.Configuration.GetSection("Hashing"));
builder.Services.Configure<SecurityPolicyOptions>(builder.Configuration.GetSection("Security"));

// Azure SQL: use "Authentication=Active Directory Default" in the connection string so the
// App Service Managed Identity is used and no database password exists anywhere.
var provider = builder.Configuration["Database:Provider"] ?? "SqlServer";
var connectionString = builder.Configuration.GetConnectionString("VaultDb")
                       ?? throw new InvalidOperationException("ConnectionStrings:VaultDb is required.");
builder.Services.AddDbContext<VaultDbContext>(o =>
{
    if (provider == "Sqlite") o.UseSqlite(connectionString);
    else o.UseSqlServer(connectionString, sql => sql.EnableRetryOnFailure());
});

builder.Services.AddHttpContextAccessor();
builder.Services.AddSingleton<SecretHasher>();
builder.Services.AddSingleton<TokenService>();
builder.Services.AddScoped<AuditService>();
builder.Services.AddScoped<AuthService>();
builder.Services.AddScoped<VaultService>();
if (builder.Configuration.GetValue("Maintenance:Enabled", true))
    builder.Services.AddHostedService<MaintenanceService>();

var jwt = builder.Configuration.GetSection("Jwt").Get<JwtOptions>() ?? new JwtOptions();
// Fail fast if required secrets are missing (set them with `dotnet user-secrets` locally, Key Vault in Azure).
TokenService.CreateKey(jwt.SigningKey);
if (Convert.FromBase64String(builder.Configuration["Security:EnumerationPepper"] ?? "").Length < 32)
    throw new InvalidOperationException("Security:EnumerationPepper must be at least 32 random bytes (base64).");
builder.Services.AddAuthentication(JwtBearerDefaults.AuthenticationScheme).AddJwtBearer(o =>
{
    o.MapInboundClaims = false;
    o.TokenValidationParameters = new TokenValidationParameters
    {
        ValidIssuer = jwt.Issuer,
        ValidAudience = jwt.Audience,
        IssuerSigningKey = TokenService.CreateKey(jwt.SigningKey),
        ValidAlgorithms = [SecurityAlgorithms.HmacSha256],
        ClockSkew = TimeSpan.FromSeconds(30),
        NameClaimType = "sub"
    };
});
builder.Services.AddAuthorizationBuilder()
    .AddPolicy(Endpoints.VaultPolicy, p => p.RequireAuthenticatedUser().RequireClaim("scope", Scopes.Vault))
    .AddPolicy(Endpoints.AnySessionPolicy, p => p.RequireAuthenticatedUser()
        .RequireClaim("scope", Scopes.Vault, Scopes.PasswordChange));

// Per-IP throttle on /auth/* in addition to the per-account lockout in AuthService.
builder.Services.AddRateLimiter(o =>
{
    o.RejectionStatusCode = StatusCodes.Status429TooManyRequests;
    o.AddPolicy(Endpoints.AuthRateLimit, ctx => RateLimitPartition.GetFixedWindowLimiter(
        ctx.Connection.RemoteIpAddress?.ToString() ?? "unknown",
        _ => new FixedWindowRateLimiterOptions
        {
            PermitLimit = builder.Configuration.GetValue("RateLimit:AuthPerMinute", 20),
            Window = TimeSpan.FromMinutes(1)
        }));
});

builder.Services.Configure<ForwardedHeadersOptions>(o =>
{
    // App Service terminates TLS in front of the app.
    o.ForwardedHeaders = ForwardedHeaders.XForwardedFor | ForwardedHeaders.XForwardedProto;
    o.KnownNetworks.Clear();
    o.KnownProxies.Clear();
});
builder.Services.AddHsts(o =>
{
    o.MaxAge = TimeSpan.FromDays(365);
    o.IncludeSubDomains = true;
});
builder.Services.AddProblemDetails();
builder.WebHost.ConfigureKestrel(k => k.AddServerHeader = false);

var app = builder.Build();

app.UseForwardedHeaders();
app.UseExceptionHandler(e => e.Run(ctx =>
    Results.Problem(statusCode: 500, title: "Something went wrong.",
        extensions: new Dictionary<string, object?> { ["code"] = "SERVER_ERROR" }).ExecuteAsync(ctx)));
// Expected failures (bad credentials, conflicts...) become RFC 7807 problems with a stable "code".
app.Use(async (ctx, next) =>
{
    try
    {
        await next();
    }
    catch (ApiException a)
    {
        await Results.Problem(statusCode: a.Status, title: a.Message,
            extensions: new Dictionary<string, object?> { ["code"] = a.Code }).ExecuteAsync(ctx);
    }
    catch (BadHttpRequestException)
    {
        await Results.Problem(statusCode: 400, title: "Malformed request.",
            extensions: new Dictionary<string, object?> { ["code"] = "BAD_REQUEST" }).ExecuteAsync(ctx);
    }
});
if (!app.Environment.IsDevelopment() && !app.Environment.IsEnvironment("Testing"))
{
    app.UseHsts();
    app.UseHttpsRedirection();
}
app.Use(async (ctx, next) =>
{
    var h = ctx.Response.Headers;
    h["X-Content-Type-Options"] = "nosniff";
    h["X-Frame-Options"] = "DENY";
    h["Referrer-Policy"] = "no-referrer";
    h["Cache-Control"] = "no-store";
    h["Content-Security-Policy"] = "default-src 'none'; frame-ancestors 'none'";
    await next();
});
app.UseRateLimiter();
app.UseAuthentication();
app.UseAuthorization();

using (var scope = app.Services.CreateScope())
{
    var db = scope.ServiceProvider.GetRequiredService<VaultDbContext>();
    if (provider == "Sqlite") db.Database.EnsureCreated();
    else if (app.Configuration.GetValue("Database:MigrateOnStartup", false)) db.Database.Migrate();
}

app.MapSecretVault();
app.Run();

public partial class Program;
