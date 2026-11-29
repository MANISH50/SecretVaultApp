# Deploying the SecretVault API to Azure

The script `deploy/azure/deploy.sh` does every step below automatically. This page explains what it
does, what it costs and how to run it.

```
 Android app ──HTTPS (pinned)──▶ App Service (SecretVault API)
                                   │  managed identity (no passwords)
                                   ├──▶ Key Vault: Jwt--SigningKey, Security--EnumerationPepper
                                   └──▶ Azure SQL Database (Entra-only auth, encrypted at rest)
```

## Estimated monthly cost (personal use, East US)

| Resource | Tier used by the script | Cost / month |
|---|---|---|
| App Service plan (Linux) | **Free F1**: 1 GB RAM, 60 CPU-minutes/day, sleeps after ~20 min idle | **$0** |
| Azure SQL Database | **Serverless, free offer**: 100,000 vCore-seconds + 32 GB storage per month, auto-pauses when idle, *stops instead of billing* when the free amount runs out | **$0** |
| Key Vault (Standard) | 2 secrets, ~$0.03 per 10,000 operations | **< $0.05** |
| Outbound data | First 100 GB/month free | **$0** |
| **Total** | | **≈ $0 – $1** |

That is plenty for one person: a sign-in uses well under 1 CPU-second, and the free SQL allowance covers
roughly 14 hours of active database time per month.

If you want it faster (no cold starts), upgrade only the App Service (about **$13/month** in total):

```bash
SKU=B1 bash deploy/azure/deploy.sh      # or: az appservice plan update -g rg-secretvault -n secretvault-plan --sku B1
```

| Option | App Service | SQL | Approx. total |
|---|---|---|---|
| Personal (default) | F1 Free | Serverless free offer | $0 – 1 |
| Personal, always fast | B1 Basic (~$13) | Serverless free offer | ~$13 |
| Family / small team | B1 | Basic DTU 5 (~$5, never pauses) | ~$18 |
| Production | P0v3 (~$60+) + private endpoints | General Purpose provisioned (~$40+) | $100+ |

Prices are approximate list prices. Confirm them in the [Azure pricing calculator](https://azure.microsoft.com/pricing/calculator/)
before you start, and set a **budget alert** (Cost Management → Budgets, e.g. $5) so nothing surprises you.
The free SQL offer allows one free database per subscription.

**Trade-offs of the free tier**
* The first request after the app sleeps, or after the database auto-pauses (after 1 hour idle), can take
  **30–60 seconds**. The app retries automatically; if sign-in times out, tap again.
* F1 has no custom domain TLS and no SLA. Both are fine for personal use.

## Prerequisites
* An Azure account and subscription (a [free account](https://azure.microsoft.com/free/) works).
* Nothing to install: use **Azure Cloud Shell** (the `>_` icon at the top of portal.azure.com, choose **Bash**).
  It already has `az`, `dotnet`, `sqlcmd`, `git`, `zip` and `openssl`, and you're already signed in.

## Run it

In Cloud Shell:

```bash
git clone https://github.com/MANISH50/SecretVaultApp.git
cd SecretVaultApp
git checkout claude/password-vault-app-ylcoit
bash deploy/azure/deploy.sh
```

It takes about 10 minutes and finishes by printing your API URL and the certificate-pin command.
You can run it again at any time: it keeps your resources and data, and redeploys the latest code.

## What each step does

1. **Resource group** `rg-secretvault` in `eastus` holds everything, so one command can delete it all.
2. **Azure SQL server + database.**
   * *Microsoft Entra authentication only*: SQL logins and passwords are disabled entirely. You (the signed-in user)
     become the database admin.
   * The database is **serverless**, using the **free offer**, with auto-pause after 60 minutes. It stops rather than
     bills when the free allowance is used up.
   * Firewall: "Allow Azure services", plus your Cloud Shell IP temporarily (removed again in step 7).
   * TLS 1.2 minimum. Data is encrypted at rest (TDE) by default.
3. **Key Vault** (RBAC mode). Two random 256-bit secrets are generated inside Cloud Shell and stored directly;
   they are never printed:
   * `Jwt--SigningKey`: signs the 15-minute access tokens.
   * `Security--EnumerationPepper`: makes fake salts for unknown user IDs, so attackers can't probe which accounts exist.
4. **App Service** (Linux, .NET 8): HTTPS-only, TLS 1.2+, FTP disabled, HTTP/2.
5. **Managed identity.** The web app gets its own Azure identity and is given *Key Vault Secrets User* on the vault.
6. **App settings**: only the Key Vault URI and a connection string with `Authentication=Active Directory Default`.
   Neither contains a secret.
7. **Database schema and access.** Runs `server/db/secretvault-schema.sql` (idempotent), then:
   ```sql
   CREATE USER [secretvault-api-xxxxxx] FROM EXTERNAL PROVIDER;   -- the app's managed identity
   ALTER ROLE db_datareader ADD MEMBER [secretvault-api-xxxxxx];
   ALTER ROLE db_datawriter ADD MEMBER [secretvault-api-xxxxxx];
   ```
   The app can read and write data but can't change the schema.
8. **Build and deploy.** `dotnet publish` → zip → `az webapp deploy`, then checks `https://<app>.azurewebsites.net/health`.

### Doing it in the Azure Portal instead
The same order works by hand:
1. **SQL databases → Create**: new server with "Use Microsoft Entra-only authentication", yourself as admin.
   Under *Compute + storage* choose **Serverless**, then **Apply free offer**. Under *Networking*, allow Azure services.
2. In the database's **Query editor**, paste and run `server/db/secretvault-schema.sql`.
3. **Key vaults → Create** with *Azure role-based access control*. Give yourself *Key Vault Secrets Officer*, then add the two secrets
   (any 32 random bytes, base64; e.g. run `openssl rand -base64 32` in Cloud Shell).
4. **App Services → Create → Web App**: Linux, .NET 8, Free F1. Then:
   * *Identity*: System assigned **On**.
   * *Key vault → Access control*: give the app *Key Vault Secrets User*.
   * *Configuration*: add the app settings from step 6, set Startup Command `dotnet SecretVault.Api.dll`, HTTPS Only **On**.
5. Back in the Query editor, run the `CREATE USER … FROM EXTERNAL PROVIDER` statements above with your web app's name.
6. Deploy: in Cloud Shell, `dotnet publish server/SecretVault.Api -c Release -o out && cd out && zip -r ../app.zip . && cd .. && az webapp deploy -g <rg> -n <app> --src-path app.zip --type zip`.

## Connect the Android app
Add the values the script printed to `~/.gradle/gradle.properties` on the computer where you build the app:

```properties
secretvault.apiBaseUrl=https://secretvault-api-xxxxxx.azurewebsites.net/
secretvault.certPins=sha256/<intermediate CA pin>=,sha256/<root CA pin>=
```

Pin the **intermediate and root CA** keys (the script's command prints them), not the leaf certificate.
Microsoft renews `*.azurewebsites.net` leaf certificates regularly, which would break a leaf pin. If Microsoft
changes its CA, the app will refuse to connect until you rebuild with new pins. That is the trade-off of pinning.

Then build: `cd android && ./gradlew :app:assembleRelease`.

## Troubleshooting

| Symptom | Fix |
|---|---|
| Script stops at step 3 with `Forbidden` | Azure role assignments take 1–5 minutes to apply. The script retries; if it still fails, wait and re-run. |
| `/health` fails, or the app log says `Jwt:SigningKey must be at least 32 bytes` | The app can't read Key Vault yet (role propagation). Wait 5 minutes, then `az webapp restart -g rg-secretvault -n <app>`. |
| `Login failed for user '<token-identified principal>'` | Step 7 didn't run. Re-run the script, or run the `CREATE USER` statements in the Query editor. |
| First request after a while is very slow or times out | The free-tier app was sleeping and/or the database was paused. Try again; upgrade to B1 to avoid it. |
| `This database has reached the monthly free amount` | The free allowance is used up and the database is paused until next month. Raise the limit in the portal (database → Compute + storage) to allow paid usage. |
| See live logs | `az webapp log config -g rg-secretvault -n <app> --docker-container-logging filesystem` then `az webapp log tail -g rg-secretvault -n <app>` |

## Updating and removing
* **Update to new code:** `git pull` then re-run `bash deploy/azure/deploy.sh`.
* **Remove everything** (stops all charges; deletes all stored vault data):
  `az group delete -n rg-secretvault --yes`. Key Vault stays soft-deleted for 7 days; purge it with
  `az keyvault purge -n <vault-name>` if you want to reuse the name.
