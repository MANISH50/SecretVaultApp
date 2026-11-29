# SecretVault

A secure Android password vault with optional encrypted cloud backup to **Azure SQL**.

* Store passwords, cards, notes, IDs and custom private fields. Everything is encrypted on the phone (zero-knowledge).
* Sign-in in 3 steps: **user ID + master password → security question → phone PIN**.
* Secrets are shown **masked** until you tap the eye icon, and they re-mask after 30 seconds.
* Update and delete entries. The last **3 old versions** of each entry are kept, and older ones are deleted automatically.
* Master password must be changed **every 30 days**. **Forgot password** works with your security answer + recovery code.
* Android hardening: Keystore/StrongBox keys, SQLCipher, no backups, screenshot blocking, certificate pinning, auto-lock and more.

See **[docs/SECURITY.md](docs/SECURITY.md)** for the full design.

```
android/vault-core   Pure Kotlin crypto + domain logic (JVM unit tests)
android/app          Android app (Kotlin, Jetpack Compose, Room + SQLCipher, Retrofit)
server/              ASP.NET Core 8 API (EF Core, Azure SQL), integration tests
server/db/           Idempotent SQL schema script for Azure SQL
```

## Run the API locally

Requires the .NET 8 SDK. In development the API uses SQLite.

```bash
cd server/SecretVault.Api
dotnet user-secrets set "Jwt:SigningKey" "$(openssl rand -base64 32)"
dotnet user-secrets set "Security:EnumerationPepper" "$(openssl rand -base64 32)"
dotnet run --launch-profile http        # http://localhost:5026 (emulator reaches it as 10.0.2.2)
```

Run the tests:

```bash
cd server && dotnet test
```

## Deploy to Azure

**Step-by-step guide with costs: [docs/AZURE_DEPLOYMENT.md](docs/AZURE_DEPLOYMENT.md).** One command in Azure Cloud Shell does it all:
`bash deploy/azure/deploy.sh` (about $0–1/month on the free tiers). The manual steps are:

1. **Azure SQL Database.** Create a server with Microsoft Entra authentication. Run `server/db/secretvault-schema.sql`
   (it is idempotent), or set `Database__MigrateOnStartup=true` once.
2. **App Service** (Linux, .NET 8). Turn on the **system-assigned managed identity**, *HTTPS only*, and minimum TLS 1.2.
3. Give the identity database access (run as the Entra admin in the SecretVault database):
   ```sql
   CREATE USER [<app-service-name>] FROM EXTERNAL PROVIDER;
   ALTER ROLE db_datareader ADD MEMBER [<app-service-name>];
   ALTER ROLE db_datawriter ADD MEMBER [<app-service-name>];
   ```
4. **Key Vault.** Add the secrets `Jwt--SigningKey` and `Security--EnumerationPepper` (32+ random bytes, base64),
   and grant the managed identity the *Key Vault Secrets User* role.
5. App settings:
   ```
   KeyVault__Uri          = https://<vault>.vault.azure.net/
   ConnectionStrings__VaultDb = Server=tcp:<server>.database.windows.net,1433;Database=SecretVault;Authentication=Active Directory Default;Encrypt=True;
   ```
   No database password exists anywhere.
6. Deploy: `dotnet publish server/SecretVault.Api -c Release` and push it with zip deploy or a GitHub Action.

## Build the Android app

Requires Android Studio (Ladybug or newer) / JDK 17 / Android SDK 35.

```bash
cd android
./gradlew -p vault-core test           # crypto unit tests (no Android SDK needed)
./gradlew :app:assembleDebug           # debug build talks to http://10.0.2.2:5026
```

For release builds, add these to `~/.gradle/gradle.properties` (not committed):

```properties
secretvault.apiBaseUrl=https://<your-app>.azurewebsites.net/
# SHA-256 SPKI pins of the API certificate chain: include a backup (for example the intermediate CA)
secretvault.certPins=sha256/AAAA...=,sha256/BBBB...=
```

To get a pin:
`openssl s_client -connect <host>:443 </dev/null | openssl x509 -pubkey -noout | openssl pkey -pubin -outform der | openssl dgst -sha256 -binary | base64`.

Release signing reads `android/keystore.properties` (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`). Never commit it.

```bash
./gradlew :app:assembleRelease         # R8-minified, obfuscated, logging stripped
```

## How to use

1. **Create account:** choose a user ID, a strong master password, a security question and answer, and a 6–12 digit phone PIN.
   Write down the **recovery code** that appears. It is shown once and is needed if you forget your password.
2. **Sign in:** user ID + password → answer your security question → enter your PIN.
3. **Cloud backup:** turn it on in Settings to upload encrypted entries to Azure. On a new phone, sign in,
   set a PIN for that phone, then turn on cloud backup to restore your entries.
