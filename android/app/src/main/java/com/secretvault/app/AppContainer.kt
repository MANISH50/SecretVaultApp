package com.secretvault.app

import android.content.Context
import com.secretvault.app.data.AuthRepository
import com.secretvault.app.data.Settings
import com.secretvault.app.data.TokenVault
import com.secretvault.app.data.VaultRepository
import com.secretvault.app.data.local.VaultDatabase
import com.secretvault.app.data.remote.ApiClient
import com.secretvault.app.security.DeviceIntegrity
import com.secretvault.app.security.FileSecureStore
import com.secretvault.app.security.KeystoreManager
import com.secretvault.app.security.SensitiveClipboard
import com.secretvault.app.security.Session
import com.secretvault.core.crypto.randomBytes
import com.secretvault.core.crypto.wipe
import com.secretvault.core.pin.PinVault

/** Manual dependency wiring (keeps the security-relevant object graph explicit and auditable). */
class AppContainer(context: Context) {
    private val app = context.applicationContext

    val settings = Settings(app)
    val keystore = KeystoreManager(app)
    val secureStore = FileSecureStore(app)
    val session = Session { settings.autoLockSeconds * 1000L }
    val clipboard = SensitiveClipboard(app)
    val integrity by lazy { DeviceIntegrity.check(app) }

    val pinVault = PinVault(secureStore, keystore.aesWrapper(KeystoreManager.PIN_KEY))
    val tokens = TokenVault(secureStore, keystore.aesWrapper(KeystoreManager.TOKEN_KEY), session)
    val api = ApiClient(tokens)

    /** SQLCipher passphrase: 32 random bytes, stored only Keystore-wrapped. */
    private val database: VaultDatabase by lazy {
        val wrapper = keystore.aesWrapper(KeystoreManager.DB_KEY)
        val passphrase = secureStore.get(DB_PASSPHRASE)?.let { wrapper.unwrap(it) }
            ?: randomBytes(32).also { secureStore.put(DB_PASSPHRASE, wrapper.wrap(it)) }
        VaultDatabase.open(app, passphrase).also { passphrase.wipe() }
    }

    val vault by lazy { VaultRepository(database.dao(), api, session, settings) }

    val auth by lazy {
        AuthRepository(api, keystore, pinVault, tokens, settings, session, onAccountChanged = {
            // A different account is signing in on this phone: drop the previous account's local data.
            vault.clearLocal()
            settings.cloudSync = false
        })
    }

    private companion object { const val DB_PASSPHRASE = "db.passphrase" }
}
