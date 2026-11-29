# SecretVault security design

SecretVault is a **zero-knowledge** password vault. Everything secret is encrypted on the phone before
it is stored anywhere. The API and Azure SQL only ever hold one-way hashes and ciphertext, so a full
database leak, or a malicious server operator, can't reveal vault contents.

## Key hierarchy

```
master password ──Argon2id(clientSalt, 64 MiB, t=3)──▶ stretched
                                                        ├─HKDF "auth"──▶ authKey ──▶ server stores Argon2id(authKey)
                                                        └─HKDF "enc"───▶ masterKey ─┐
                                                                                    │ AES-256-GCM wrap
                                         Vault Key (random 256-bit) ◀───────────────┘
                                              │
                                              ├─▶ encrypts every entry (AES-256-GCM, random nonce, AAD = item id)
                                              │
recovery code (120-bit) + security answer ──Argon2id(recoverySalt)──▶
                                                        ├─HKDF "recovery-auth"─▶ recoveryAuthKey ─▶ server stores Argon2id(...)
                                                        └─HKDF "recovery-enc"──▶ recoveryKey ─▶ wraps a 2nd copy of the Vault Key

phone PIN ──Argon2id(deviceSalt, 19 MiB)──▶ pinKey ─wraps─▶ Vault Key ─wrapped again by─▶ Android Keystore AES key (StrongBox/TEE)
```

* Changing the password (forced every **30 days**) only re-wraps the Vault Key, so entries are not re-encrypted.
  `clientSalt` is fixed per account, which lets the server reject reuse of the last 5 passwords.
* **Forgot password** needs the security answer (checked by the server) *and* the recovery code. The
  server can't reset a vault by itself, and if both the master password and the recovery code are lost
  the data is unrecoverable. That is by design.
* Crypto lives in `android/vault-core` (pure Kotlin + BouncyCastle Argon2/HKDF + JCA AES-GCM) and is unit-tested on the JVM.

## Sign-in: three factors, strictly in order

| Step | Factor | Verified by |
|------|--------|-------------|
| 1 | User ID + master password (as `authKey`) | Server: Argon2id hash |
| 2 | Security question answer | Server: Argon2id hash of the normalised answer |
| 3 | Phone PIN | Phone: PIN unwraps the Keystore-protected key. Server: ECDSA P-256 signature over a one-time nonce by the device's non-exportable Keystore key |

Each step returns a **single-use, 5-minute MFA token valid only for the next step** (`MfaChallenges` table).
Tokens can't be replayed or used to skip a step, and a wrong answer burns the token and sends the user back to step 1.
A new phone completes step 3 by enrolling a new device key (proof-of-possession signature) and choosing a PIN.
Users can see and revoke devices in Settings.

## Brute-force and session controls
* 5 failures (password, answer, device proof, recovery) → account locked for 15 minutes. Auth endpoints
  are also rate-limited per IP (20/min).
* Unknown user IDs get the same generic error and a deterministic fake salt, so accounts can't be enumerated.
* PIN: 5 wrong attempts wipe the PIN-wrapped key and its Keystore key. The counter is written *before*
  each check and is itself Keystore-encrypted. The encrypted vault is kept and can be reopened with the master password.
* Access JWT lasts 15 minutes and has scope `vault`, or `password_change` when the password has expired.
  The refresh token lasts 7 days, rotates on every use and is stored hashed. Reuse of a rotated token revokes every session.

## Data at rest
| Where | Protection |
|-------|------------|
| Phone DB | SQLCipher (random 32-byte key wrapped by Keystore) **and** per-entry AES-GCM under the Vault Key |
| Phone key blobs, refresh token | Keystore-wrapped, `noBackupFilesDir`, excluded from all backups |
| Azure SQL | Entry ciphertext only; Argon2id PHC hashes; TDE on by default |
| Server secrets | JWT signing key + enumeration pepper in Azure Key Vault; SQL via Managed Identity (no password exists) |

Version history: each update moves the previous ciphertext into history. Only the newest **3** old
versions are kept, and older ones are deleted in the same transaction, both on the phone and on the server.
Deleted entries are tombstoned and purged after 30 days.

## Android hardening (OWASP MASVS v2 mapping)

| MASVS | Control | Where |
|-------|---------|-------|
| STORAGE-1/2 | No plaintext at rest; `allowBackup=false`, backup/data-extraction rules exclude everything | `AndroidManifest.xml`, `res/xml/*rules.xml` |
| CRYPTO-1/2 | Argon2id, HKDF, AES-256-GCM, random nonces, keys in Keystore/StrongBox, `setUnlockedDeviceRequired` | `vault-core`, `KeystoreManager.kt` |
| AUTH-1/2/3 | 3-step MFA, device binding, auto-lock (configurable, default 60 s), PIN re-unlock | `AuthRepository.kt`, `Session.kt` |
| NETWORK-1/2 | HTTPS only, TLS 1.2/1.3, system CAs only (user CAs not trusted), OkHttp public-key pinning | `network_security_config.xml`, `ApiClient.kt` |
| PLATFORM-1/3 | `FLAG_SECURE`, no recents screenshot, overlays hidden + `filterTouchesWhenObscured`, single exported launcher activity | `MainActivity.kt` |
| PLATFORM-2 | Clipboard marked `EXTRA_IS_SENSITIVE` and cleared after 30 s | `SensitiveClipboard.kt` |
| CODE-4 | Secrets masked by default and re-masked after 30 s; Password keyboard types (no IME learning, no autocorrect) | `Components.kt` |
| RESILIENCE-1/3 | R8 obfuscation, `Log` calls stripped in release, root/debugger/emulator warnings | `proguard-rules.pro`, `DeviceIntegrity.kt` |

## Known limitations and next steps
* **Play Integrity is not wired up yet.** Local root/emulator checks only warn and can be bypassed. To add it:
  request an integrity token at login step 3 and verify it server-side with the Google Play Integrity API
  (this needs a Google Cloud project).
* A security question is a weak factor on its own. It is hardened with Argon2id and lockout, and the device key + PIN is the strong second factor.
* The PIN attempt counter could be rolled back on a rooted device by restoring old files. The Keystore key still limits guessing to that device.
* Compose text fields hold typed secrets as `String` while a screen is visible. They are converted to `CharArray` and wiped before key derivation.
* Certificate pins must be configured (`secretvault.certPins`) for release builds. Include a backup pin.
* The Android app module has not been compiled in the authoring environment, because the Android SDK wasn't available there. CI builds it.
