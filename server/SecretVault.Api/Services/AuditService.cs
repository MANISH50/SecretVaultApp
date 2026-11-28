using SecretVault.Api.Data;

namespace SecretVault.Api.Services;

public class AuditService(VaultDbContext db, IHttpContextAccessor http)
{
    /// <summary>Queues an audit event; it is saved with the caller's next SaveChanges. Never log secrets here.</summary>
    public void Record(string type, Guid? userId, string? detail = null)
    {
        db.AuditEvents.Add(new AuditEvent
        {
            Type = type,
            UserId = userId,
            Detail = detail,
            Ip = http.HttpContext?.Connection.RemoteIpAddress?.ToString()
        });
    }
}
