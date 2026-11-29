#!/usr/bin/env bash
# Deploys the SecretVault API to Azure (App Service + Azure SQL + Key Vault, Managed Identity).
#
# Run it from Azure Cloud Shell (Bash) in a clone of this repository:
#   git clone https://github.com/MANISH50/SecretVaultApp.git && cd SecretVaultApp
#   git checkout claude/password-vault-app-ylcoit
#   bash deploy/azure/deploy.sh
#
# Safe to re-run: existing resources are kept and the app is simply redeployed.
# Override defaults with environment variables, e.g.  SKU=B1 LOCATION=eastus bash deploy/azure/deploy.sh
set -euo pipefail

PREFIX="${PREFIX:-secretvault}"
LOCATION="${LOCATION:-eastus}"
SKU="${SKU:-F1}"                       # F1 = free; B1 ≈ $13/month (Always On, no cold start)
RG="${RG:-rg-${PREFIX}}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STATE_FILE="${REPO_ROOT}/deploy/azure/.deploy-state"   # remembers the random suffix (git-ignored)

log() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
retry() { # retry <attempts> <sleep> <command...>
  local n=$1 s=$2; shift 2
  for ((i = 1; i <= n; i++)); do "$@" && return 0; echo "   attempt $i/$n failed, retrying in ${s}s..."; sleep "$s"; done
  return 1
}

# ---------------------------------------------------------------- names (globally unique)
if [[ -f "$STATE_FILE" ]]; then
  # shellcheck disable=SC1090
  source "$STATE_FILE"
else
  SUFFIX="$(openssl rand -hex 3)"
  echo "SUFFIX=${SUFFIX}" > "$STATE_FILE"
fi
SQL_SERVER="${PREFIX}-sql-${SUFFIX}"
SQL_DB="SecretVault"
KV_NAME="${PREFIX:0:10}-kv-${SUFFIX}"     # Key Vault names: max 24 chars
PLAN="${PREFIX}-plan"
APP="${PREFIX}-api-${SUFFIX}"

log "Checking Azure CLI login"
az account show --query "{subscription:name, id:id}" -o table
ME_ID="$(az ad signed-in-user show --query id -o tsv)"
ME_UPN="$(az ad signed-in-user show --query userPrincipalName -o tsv)"
echo "Deploying as ${ME_UPN}"

az provider register --namespace Microsoft.Web --wait >/dev/null
az provider register --namespace Microsoft.Sql --wait >/dev/null
az provider register --namespace Microsoft.KeyVault --wait >/dev/null

# ---------------------------------------------------------------- 1. resource group
log "1/8 Resource group ${RG} (${LOCATION})"
az group create -n "$RG" -l "$LOCATION" -o none

# ---------------------------------------------------------------- 2. Azure SQL (Entra-only auth, free serverless DB)
log "2/8 Azure SQL server ${SQL_SERVER} (Microsoft Entra authentication only, no SQL passwords)"
if ! az sql server show -g "$RG" -n "$SQL_SERVER" -o none 2>/dev/null; then
  az sql server create -g "$RG" -n "$SQL_SERVER" -l "$LOCATION" \
    --enable-ad-only-auth --external-admin-principal-type User \
    --external-admin-name "$ME_UPN" --external-admin-sid "$ME_ID" \
    --minimal-tls-version 1.2 -o none
fi

log "   Database ${SQL_DB} (serverless, free offer, auto-pause)"
if ! az sql db show -g "$RG" -s "$SQL_SERVER" -n "$SQL_DB" -o none 2>/dev/null; then
  az sql db create -g "$RG" -s "$SQL_SERVER" -n "$SQL_DB" \
    --edition GeneralPurpose --compute-model Serverless --family Gen5 --capacity 2 \
    --auto-pause-delay 60 --backup-storage-redundancy Local \
    --use-free-limit --free-limit-exhaustion-behavior AutoPause -o none
fi

log "   Firewall: allow Azure services + this shell's IP"
az sql server firewall-rule create -g "$RG" -s "$SQL_SERVER" -n AllowAzureServices \
  --start-ip-address 0.0.0.0 --end-ip-address 0.0.0.0 -o none
MY_IP="$(curl -s https://api.ipify.org)"
az sql server firewall-rule create -g "$RG" -s "$SQL_SERVER" -n DeployShell \
  --start-ip-address "$MY_IP" --end-ip-address "$MY_IP" -o none

# ---------------------------------------------------------------- 3. Key Vault + secrets
log "3/8 Key Vault ${KV_NAME} (RBAC mode)"
if ! az keyvault show -g "$RG" -n "$KV_NAME" -o none 2>/dev/null; then
  az keyvault create -g "$RG" -n "$KV_NAME" -l "$LOCATION" --enable-rbac-authorization true \
    --retention-days 7 -o none
fi
KV_ID="$(az keyvault show -g "$RG" -n "$KV_NAME" --query id -o tsv)"
KV_URI="$(az keyvault show -g "$RG" -n "$KV_NAME" --query properties.vaultUri -o tsv)"
az role assignment create --assignee-object-id "$ME_ID" --assignee-principal-type User \
  --role "Key Vault Secrets Officer" --scope "$KV_ID" -o none 2>/dev/null || true

set_secret_if_missing() {
  local name=$1
  if ! az keyvault secret show --vault-name "$KV_NAME" -n "$name" -o none 2>/dev/null; then
    # Value never printed or written to disk.
    az keyvault secret set --vault-name "$KV_NAME" -n "$name" --value "$(openssl rand -base64 32)" -o none
  fi
}
log "   Creating signing secrets (random 256-bit, generated here, never displayed)"
retry 10 15 set_secret_if_missing "Jwt--SigningKey"           # RBAC can take a minute to apply
retry 10 15 set_secret_if_missing "Security--EnumerationPepper"

# ---------------------------------------------------------------- 4. App Service
log "4/8 App Service plan ${PLAN} (${SKU}, Linux) and web app ${APP}"
if ! az appservice plan show -g "$RG" -n "$PLAN" -o none 2>/dev/null; then
  az appservice plan create -g "$RG" -n "$PLAN" -l "$LOCATION" --is-linux --sku "$SKU" -o none
else
  az appservice plan update -g "$RG" -n "$PLAN" --sku "$SKU" -o none
fi
if ! az webapp show -g "$RG" -n "$APP" -o none 2>/dev/null; then
  az webapp create -g "$RG" -p "$PLAN" -n "$APP" --runtime "DOTNETCORE:8.0" -o none
fi
az webapp update -g "$RG" -n "$APP" --https-only true -o none
ALWAYS_ON=false; [[ "$SKU" != "F1" ]] && ALWAYS_ON=true
az webapp config set -g "$RG" -n "$APP" --min-tls-version 1.2 --ftps-state Disabled --http20-enabled true \
  --always-on "$ALWAYS_ON" --startup-file "dotnet SecretVault.Api.dll" -o none

# ---------------------------------------------------------------- 5. Managed identity -> Key Vault
log "5/8 Managed identity for the app + Key Vault access"
APP_PRINCIPAL="$(az webapp identity assign -g "$RG" -n "$APP" --query principalId -o tsv)"
az role assignment create --assignee-object-id "$APP_PRINCIPAL" --assignee-principal-type ServicePrincipal \
  --role "Key Vault Secrets User" --scope "$KV_ID" -o none 2>/dev/null || true

# ---------------------------------------------------------------- 6. App settings (no secrets here)
log "6/8 App settings"
CONN="Server=tcp:${SQL_SERVER}.database.windows.net,1433;Database=${SQL_DB};Authentication=Active Directory Default;Encrypt=True;TrustServerCertificate=False;Connect Timeout=60;"
az webapp config appsettings set -g "$RG" -n "$APP" -o none --settings \
  ASPNETCORE_ENVIRONMENT=Production \
  KeyVault__Uri="$KV_URI" \
  ConnectionStrings__VaultDb="$CONN" \
  Database__Provider=SqlServer \
  Database__MigrateOnStartup=false

# ---------------------------------------------------------------- 7. Schema + database user for the app identity
log "7/8 Creating tables and the app's database user (the database may take ~1 min to wake up)"
SQLCMD=(sqlcmd -S "tcp:${SQL_SERVER}.database.windows.net,1433" -d "$SQL_DB" --authentication-method ActiveDirectoryDefault -b)
retry 6 20 "${SQLCMD[@]}" -i "${REPO_ROOT}/server/db/secretvault-schema.sql" >/dev/null
retry 3 10 "${SQLCMD[@]}" -Q "
IF NOT EXISTS (SELECT 1 FROM sys.database_principals WHERE name = N'${APP}')
    CREATE USER [${APP}] FROM EXTERNAL PROVIDER;
ALTER ROLE db_datareader ADD MEMBER [${APP}];
ALTER ROLE db_datawriter ADD MEMBER [${APP}];"
# The deploy shell no longer needs database access.
az sql server firewall-rule delete -g "$RG" -s "$SQL_SERVER" -n DeployShell -o none

# ---------------------------------------------------------------- 8. Build + deploy
log "8/8 Building and deploying the API"
BUILD_DIR="$(mktemp -d)"
dotnet publish "${REPO_ROOT}/server/SecretVault.Api/SecretVault.Api.csproj" -c Release -o "${BUILD_DIR}/out" --nologo -v quiet
(cd "${BUILD_DIR}/out" && zip -qr "${BUILD_DIR}/app.zip" .)
az webapp deploy -g "$RG" -n "$APP" --src-path "${BUILD_DIR}/app.zip" --type zip -o none
rm -rf "$BUILD_DIR"

URL="https://${APP}.azurewebsites.net"
log "Smoke test: ${URL}/health"
retry 12 15 curl -fsS "${URL}/health"
echo

cat <<DONE

✅ SecretVault API is live: ${URL}/

Next, for the Android release build, add to ~/.gradle/gradle.properties:
  secretvault.apiBaseUrl=${URL}/
  secretvault.certPins=<pins below>

Certificate pins (intermediate CA + root CA; these survive Microsoft's leaf-certificate renewals):
  openssl s_client -connect ${APP}.azurewebsites.net:443 -servername ${APP}.azurewebsites.net -showcerts </dev/null 2>/dev/null \\
    | awk '/BEGIN CERT/{n++} n>=2{print}' | csplit -s -z -f pin- - '/BEGIN CERT/' '{*}'; \\
    for f in pin-*; do echo "sha256/\$(openssl x509 -in \$f -pubkey -noout | openssl pkey -pubin -outform der | openssl dgst -sha256 -binary | base64)"; done; rm -f pin-*

To remove everything (stops all charges):  az group delete -n ${RG} --yes
DONE
