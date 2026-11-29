package com.secretvault.app.ui

import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import com.secretvault.app.AppContainer
import com.secretvault.app.SecretVaultApplication
import com.secretvault.app.security.LockState
import com.secretvault.app.ui.auth.ChangePasswordScreen
import com.secretvault.app.ui.auth.ChangePasswordViewModel
import com.secretvault.app.ui.auth.ForgotPasswordScreen
import com.secretvault.app.ui.auth.ForgotPasswordViewModel
import com.secretvault.app.ui.auth.LoginScreen
import com.secretvault.app.ui.auth.LoginViewModel
import com.secretvault.app.ui.auth.PinUnlockScreen
import com.secretvault.app.ui.auth.RecoveryCodeScreen
import com.secretvault.app.ui.auth.RegisterViewModel
import com.secretvault.app.ui.auth.RegisterScreen
import com.secretvault.app.ui.auth.UnlockViewModel
import com.secretvault.app.ui.theme.SecretVaultTheme
import com.secretvault.app.ui.vault.EditEntryScreen
import com.secretvault.app.ui.vault.EntryDetailScreen
import com.secretvault.app.ui.vault.EntryViewModel
import com.secretvault.app.ui.vault.HistoryScreen
import com.secretvault.app.ui.vault.SettingsScreen
import com.secretvault.app.ui.vault.SettingsViewModel
import com.secretvault.app.ui.vault.VaultListScreen
import com.secretvault.app.ui.vault.VaultListViewModel
import java.util.UUID

class MainActivity : ComponentActivity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        // Block screenshots, screen recording and the task-switcher thumbnail on every screen.
        window.setFlags(WindowManager.LayoutParams.FLAG_SECURE, WindowManager.LayoutParams.FLAG_SECURE)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) setRecentsScreenshotEnabled(false)
        // Tapjacking: hide other apps' overlays (Android 12+) and ignore touches through overlays.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) window.setHideOverlayWindows(true)
        super.onCreate(savedInstanceState)
        window.decorView.filterTouchesWhenObscured = true
        enableEdgeToEdge()

        val c = (application as SecretVaultApplication).container
        setContent {
            SecretVaultTheme {
                Surface(Modifier.fillMaxSize().safeDrawingPadding()) { Root(c) }
            }
        }
    }
}

@Composable
private fun Root(c: AppContainer) {
    val state by c.session.state.collectAsState()
    when (state) {
        LockState.SIGNED_OUT -> AuthNav(c)
        LockState.LOCKED -> {
            val vm: UnlockViewModel = viewModel { UnlockViewModel(c) }
            PinUnlockScreen(vm, c.auth.pinAttemptsLeft)
        }
        // VaultNav leaves composition on lock, so each unlock starts a fresh nav graph and
        // no screen holding decrypted data survives a lock.
        LockState.UNLOCKED -> VaultNav(c)
    }
}

@Composable
private fun AuthNav(c: AppContainer) {
    val nav = rememberNavController()
    val integrity = c.integrity.warnings
    NavHost(nav, startDestination = "login?user={user}") {
        composable("login?user={user}", arguments = listOf(navArgument("user") { type = NavType.StringType; nullable = true })) { entry ->
            val user = entry.arguments?.getString("user")
            val vm: LoginViewModel = viewModel(key = "login-$user") { LoginViewModel(c, user) }
            LoginScreen(vm, integrity, onRegister = { nav.navigate("register") }, onForgot = { nav.navigate("forgot") })
        }
        composable("register") {
            val vm: RegisterViewModel = viewModel { RegisterViewModel(c) }
            RegisterScreen(vm, onRegistered = { nav.navigate("recovery-code") }, onBack = { nav.popBackStack() })
        }
        composable("recovery-code") {
            // Same ViewModel instance as the register screen (scoped to its back-stack entry).
            val parent = nav.getBackStackEntry("register")
            val vm: RegisterViewModel = viewModel(parent) { RegisterViewModel(c) }
            RecoveryCodeScreen(vm) { userId ->
                nav.navigate("login?user=$userId") { popUpTo(0) }
            }
        }
        composable("forgot") {
            val vm: ForgotPasswordViewModel = viewModel { ForgotPasswordViewModel(c) }
            ForgotPasswordScreen(vm, onDone = { nav.popBackStack() }, onBack = { nav.popBackStack() })
        }
    }
}

@Composable
private fun VaultNav(c: AppContainer) {
    val nav = rememberNavController()
    // Expired password (30 days): the only thing allowed is changing it.
    val start = if (c.session.passwordExpired) "change-password?forced=true" else "list"
    NavHost(nav, startDestination = start) {
        composable("list") {
            val vm: VaultListViewModel = viewModel { VaultListViewModel(c) }
            VaultListScreen(vm,
                onOpen = { nav.navigate("entry/$it") },
                onAdd = { nav.navigate("edit") },
                onSettings = { nav.navigate("settings") },
                onChangePassword = { nav.navigate("change-password?forced=false") })
        }
        composable("entry/{id}") { e ->
            val id = UUID.fromString(e.arguments!!.getString("id"))
            val vm: EntryViewModel = viewModel { EntryViewModel(c, id) }
            EntryDetailScreen(vm, onBack = { nav.popBackStack() },
                onEdit = { nav.navigate("edit?id=$id") },
                onHistory = { nav.navigate("history/$id") })
        }
        composable("edit?id={id}", arguments = listOf(navArgument("id") { type = NavType.StringType; nullable = true })) { e ->
            val id = e.arguments?.getString("id")?.let(UUID::fromString)
            val vm: EntryViewModel = viewModel { EntryViewModel(c, id) }
            EditEntryScreen(vm, isNew = id == null, onDone = { nav.popBackStack() }, onBack = { nav.popBackStack() })
        }
        composable("history/{id}") { e ->
            val id = UUID.fromString(e.arguments!!.getString("id"))
            val vm: EntryViewModel = viewModel { EntryViewModel(c, id) }
            HistoryScreen(vm, onBack = { nav.popBackStack() })
        }
        composable("settings") {
            val vm: SettingsViewModel = viewModel { SettingsViewModel(c) }
            SettingsScreen(vm, onBack = { nav.popBackStack() }, onChangePassword = { nav.navigate("change-password?forced=false") })
        }
        composable("change-password?forced={forced}", arguments = listOf(navArgument("forced") { type = NavType.BoolType; defaultValue = false })) { e ->
            val forced = e.arguments?.getBoolean("forced") ?: false
            val vm: ChangePasswordViewModel = viewModel { ChangePasswordViewModel(c) }
            ChangePasswordScreen(vm, forced, c.settings.userId.orEmpty(),
                onDone = { nav.navigate("list") { popUpTo(0) } },
                onBack = if (forced) null else ({ nav.popBackStack() }))
        }
    }
}
