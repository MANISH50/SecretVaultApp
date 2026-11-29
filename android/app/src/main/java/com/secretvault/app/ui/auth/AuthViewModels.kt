package com.secretvault.app.ui.auth

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.secretvault.app.AppContainer
import com.secretvault.app.data.LoginContext
import com.secretvault.app.data.remote.ApiException
import com.secretvault.core.crypto.DecryptionException
import com.secretvault.core.pin.PinException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** Maps failures to messages that are helpful but don't reveal whether an account exists. */
fun Throwable.userMessage(): String = when (this) {
    is ApiException -> when (code) {
        "INVALID_CREDENTIALS" -> "The details you entered are incorrect."
        "ACCOUNT_LOCKED" -> "Too many failed attempts. Your account is locked for 15 minutes."
        "MFA_TOKEN_INVALID" -> "Your sign-in timed out. Please start again."
        "USER_EXISTS" -> "That user ID is taken. Choose another."
        "PASSWORD_REUSED" -> message ?: "You used that password recently. Choose a new one."
        else -> message ?: "Something went wrong."
    }
    is PinException -> message ?: "PIN error."
    is DecryptionException -> "The recovery code or security answer is wrong."
    is IllegalArgumentException -> message ?: "Please check your input."
    else -> "Something went wrong. Please try again."
}

enum class LoginStep { PASSWORD, SECURITY_QUESTION, PIN, NEW_PIN }

data class LoginUiState(
    val step: LoginStep = LoginStep.PASSWORD,
    val userId: String = "",
    val question: String = "",
    val busy: Boolean = false,
    val error: String? = null,
)

/** Drives the three-step sign-in: user ID + password → security question → phone PIN. */
class LoginViewModel(private val c: AppContainer, initialUserId: String?) : ViewModel() {
    private val _state = MutableStateFlow(LoginUiState(userId = initialUserId ?: c.settings.userId.orEmpty()))
    val state: StateFlow<LoginUiState> = _state.asStateFlow()
    private var ctx: LoginContext? = null

    fun submitPassword(userId: String, password: CharArray) = launchStep {
        val context = c.auth.loginWithPassword(userId, password)
        ctx = context
        _state.update { it.copy(step = LoginStep.SECURITY_QUESTION, userId = context.userId, question = context.securityQuestion) }
    }

    fun submitAnswer(answer: String) = launchStep {
        val context = ctx ?: return@launchStep restart()
        try {
            c.auth.answerSecurityQuestion(context, answer)
        } catch (e: ApiException) {
            // A wrong answer invalidates this sign-in attempt: go back to step 1.
            restart()
            throw e
        }
        val next = if (c.auth.isDeviceEnrolled(context.userId)) LoginStep.PIN else LoginStep.NEW_PIN
        _state.update { it.copy(step = next) }
    }

    fun submitPin(pin: CharArray) = launchStep {
        val context = ctx ?: return@launchStep restart()
        try {
            c.auth.completeWithPin(context, pin)
        } catch (e: PinException.LockedOut) {
            // PIN unlock was wiped: this phone must be re-enrolled with a new PIN.
            _state.update { it.copy(step = LoginStep.NEW_PIN) }
            throw e
        }
        afterLogin()
    }

    fun submitNewPin(pin: CharArray, confirm: CharArray) = launchStep {
        val context = ctx ?: return@launchStep restart()
        require(pin.contentEquals(confirm)) { "The PINs don't match." }
        confirm.fill('\u0000')
        c.auth.enrollWithNewPin(context, pin)
        afterLogin()
    }

    private fun afterLogin() {
        // Session is now unlocked; the vault screen takes over (and syncs if cloud backup is on).
        ctx = null
    }

    fun restart() {
        ctx?.wipe()
        ctx = null
        _state.update { it.copy(step = LoginStep.PASSWORD, question = "") }
    }

    private fun launchStep(block: suspend () -> Unit) {
        if (_state.value.busy) return
        _state.update { it.copy(busy = true, error = null) }
        viewModelScope.launch {
            try {
                block()
                _state.update { it.copy(busy = false) }
            } catch (e: Exception) {
                _state.update { it.copy(busy = false, error = e.userMessage()) }
            }
        }
    }

    override fun onCleared() {
        ctx?.wipe()
    }
}

data class FormState(val busy: Boolean = false, val error: String? = null, val done: Boolean = false)

/** Small helper VM for one-shot forms (register, forgot password, change password, PIN unlock). */
open class FormViewModel : ViewModel() {
    protected val _form = MutableStateFlow(FormState())
    val form: StateFlow<FormState> = _form.asStateFlow()

    protected fun submit(block: suspend () -> Unit) {
        if (_form.value.busy) return
        _form.value = FormState(busy = true)
        viewModelScope.launch {
            _form.value = try {
                block()
                FormState(done = true)
            } catch (e: Exception) {
                FormState(error = e.userMessage())
            }
        }
    }

    fun clearError() = _form.update { it.copy(error = null) }
}

class RegisterViewModel(private val c: AppContainer) : FormViewModel() {
    var recoveryCode: CharArray? = null
        private set
    var userId: String = ""
        private set

    fun register(userId: String, password: CharArray, confirm: CharArray, question: String, answer: String, pin: CharArray, pinConfirm: CharArray) = submit {
        require(password.contentEquals(confirm)) { "The passwords don't match." }
        require(pin.contentEquals(pinConfirm)) { "The PINs don't match." }
        require(question.trim().length >= 5) { "Choose a security question." }
        confirm.fill('\u0000'); pinConfirm.fill('\u0000')
        recoveryCode = c.auth.register(userId, password, question, answer, pin)
        this.userId = userId.trim().lowercase()
    }

    fun forgetRecoveryCode() {
        recoveryCode?.fill('\u0000')
        recoveryCode = null
    }

    override fun onCleared() = forgetRecoveryCode()
}

class ForgotPasswordViewModel(private val c: AppContainer) : FormViewModel() {
    fun reset(userId: String, answer: String, code: CharArray, newPassword: CharArray, confirm: CharArray) = submit {
        require(newPassword.contentEquals(confirm)) { "The passwords don't match." }
        confirm.fill('\u0000')
        c.auth.resetForgottenPassword(userId, answer, code, newPassword)
    }
}

class ChangePasswordViewModel(private val c: AppContainer) : FormViewModel() {
    fun change(current: CharArray, new: CharArray, confirm: CharArray) = submit {
        require(new.contentEquals(confirm)) { "The new passwords don't match." }
        require(!current.contentEquals(new)) { "The new password must be different." }
        confirm.fill('\u0000')
        c.auth.changePassword(current, new)
    }

    fun signOut() = submit { c.auth.signOut() }
}

class UnlockViewModel(private val c: AppContainer) : FormViewModel() {
    fun unlock(pin: CharArray) = submit {
        try {
            c.auth.unlockWithPin(pin)
        } catch (e: PinException.LockedOut) {
            c.auth.signOut() // PIN wiped: require the full sign-in again
            throw e
        }
    }

    fun signOut() = submit { c.auth.signOut() }
}
