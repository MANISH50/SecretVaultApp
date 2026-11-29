package com.secretvault.app.ui.auth

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.selection.DisableSelection
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExposedDropdownMenuBox
import androidx.compose.material3.ExposedDropdownMenuDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MenuAnchorType
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.secretvault.app.ui.components.ErrorText
import com.secretvault.app.ui.components.FormColumn
import com.secretvault.app.ui.components.PlainField
import com.secretvault.app.ui.components.PrimaryButton
import com.secretvault.app.ui.components.SecretField
import com.secretvault.core.policy.PasswordPolicy

// Note: secrets typed into Compose fields are held as String state only for as long as the screen is
// shown; they are converted to CharArray (and wiped after use) before any key derivation.

@Composable
private fun Header(title: String, subtitle: String? = null) {
    Icon(Icons.Filled.Lock, contentDescription = null, tint = MaterialTheme.colorScheme.primary,
        modifier = Modifier.padding(top = 24.dp))
    Text(title, style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.SemiBold)
    if (subtitle != null) Text(subtitle, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
private fun StepIndicator(step: Int) {
    Text("Step $step of 3", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
    LinearProgressIndicator(progress = { step / 3f }, modifier = Modifier.fillMaxWidth())
}

@Composable
fun IntegrityWarnings(warnings: List<String>) {
    if (warnings.isEmpty()) return
    Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.errorContainer)) {
        Row(Modifier.padding(12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(Icons.Filled.Warning, contentDescription = null)
            Text(warnings.joinToString("\n"), style = MaterialTheme.typography.bodySmall)
        }
    }
}

@Composable
fun LoginScreen(
    vm: LoginViewModel,
    integrityWarnings: List<String>,
    onRegister: () -> Unit,
    onForgot: () -> Unit,
) {
    val s by vm.state.collectAsState()
    FormColumn {
        Header("SecretVault", "Your passwords, encrypted on this phone.")
        IntegrityWarnings(integrityWarnings)
        when (s.step) {
            LoginStep.PASSWORD -> {
                var userId by rememberSaveable { mutableStateOf(s.userId) }
                var password by remember { mutableStateOf("") }
                StepIndicator(1)
                PlainField(userId, { userId = it }, "User ID")
                SecretField(password, { password = it }, "Master password", imeAction = ImeAction.Done)
                ErrorText(s.error)
                PrimaryButton("Next", s.busy, enabled = userId.isNotBlank() && password.isNotEmpty()) {
                    vm.submitPassword(userId, password.toCharArray())
                    password = ""
                }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    TextButton(onClick = onForgot) { Text("Forgot password?") }
                    TextButton(onClick = onRegister) { Text("Create account") }
                }
            }
            LoginStep.SECURITY_QUESTION -> {
                var answer by remember { mutableStateOf("") }
                StepIndicator(2)
                Text("Security question", style = MaterialTheme.typography.titleMedium)
                Text(s.question, style = MaterialTheme.typography.bodyLarge)
                SecretField(answer, { answer = it }, "Your answer", imeAction = ImeAction.Done)
                ErrorText(s.error)
                PrimaryButton("Next", s.busy, enabled = answer.isNotBlank()) { vm.submitAnswer(answer); answer = "" }
                TextButton(onClick = vm::restart) { Text("Start again") }
            }
            LoginStep.PIN -> {
                var pin by remember { mutableStateOf("") }
                StepIndicator(3)
                Text("Enter your phone PIN", style = MaterialTheme.typography.titleMedium)
                SecretField(pin, { if (it.length <= 12 && it.all(Char::isDigit)) pin = it }, "PIN",
                    numeric = true, imeAction = ImeAction.Done, allowReveal = false)
                ErrorText(s.error)
                PrimaryButton("Unlock", s.busy, enabled = pin.length >= 6) { vm.submitPin(pin.toCharArray()); pin = "" }
                TextButton(onClick = vm::restart) { Text("Start again") }
            }
            LoginStep.NEW_PIN -> {
                var pin by remember { mutableStateOf("") }
                var confirm by remember { mutableStateOf("") }
                StepIndicator(3)
                Text("Set a PIN for this phone", style = MaterialTheme.typography.titleMedium)
                Text("This phone isn't set up for your account yet. Choose a 6–12 digit PIN; you'll need it every time you sign in on this phone.",
                    style = MaterialTheme.typography.bodyMedium)
                SecretField(pin, { if (it.length <= 12 && it.all(Char::isDigit)) pin = it }, "New PIN", numeric = true, allowReveal = false)
                SecretField(confirm, { if (it.length <= 12 && it.all(Char::isDigit)) confirm = it }, "Confirm PIN",
                    numeric = true, imeAction = ImeAction.Done, allowReveal = false)
                ErrorText(s.error)
                PrimaryButton("Finish sign-in", s.busy, enabled = pin.length >= 6 && confirm.length >= 6) {
                    vm.submitNewPin(pin.toCharArray(), confirm.toCharArray()); pin = ""; confirm = ""
                }
                TextButton(onClick = vm::restart) { Text("Start again") }
            }
        }
    }
}

val SECURITY_QUESTIONS = listOf(
    "What was the name of your first school?",
    "What is the name of the town where your mother was born?",
    "What was the make and model of your first vehicle?",
    "What is the name of your childhood best friend?",
    "What street did you live on in third grade?",
    "Write my own question…",
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun QuestionPicker(question: String, onChange: (String) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    var custom by rememberSaveable { mutableStateOf(question.isNotEmpty() && question !in SECURITY_QUESTIONS) }
    ExposedDropdownMenuBox(expanded = expanded, onExpandedChange = { expanded = it }) {
        OutlinedTextField(
            value = if (custom) SECURITY_QUESTIONS.last() else question,
            onValueChange = {},
            readOnly = true,
            label = { Text("Security question") },
            trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(expanded) },
            modifier = Modifier.menuAnchor(MenuAnchorType.PrimaryNotEditable).fillMaxWidth(),
        )
        ExposedDropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            SECURITY_QUESTIONS.forEachIndexed { i, q ->
                DropdownMenuItem(text = { Text(q) }, onClick = {
                    expanded = false
                    custom = i == SECURITY_QUESTIONS.lastIndex
                    onChange(if (custom) "" else q)
                })
            }
        }
    }
    if (custom) PlainField(question, onChange, "Your question", autoCorrect = true)
}

@Composable
fun StrengthMeter(password: String, userId: String) {
    if (password.isEmpty()) return
    val chars = password.toCharArray()
    val strength = PasswordPolicy.strength(chars)
    val problems = PasswordPolicy.problems(chars, userId)
    chars.fill('\u0000')
    val (progress, label) = when (strength) {
        PasswordPolicy.Strength.WEAK -> 0.25f to "Weak"
        PasswordPolicy.Strength.FAIR -> 0.5f to "Fair"
        PasswordPolicy.Strength.GOOD -> 0.75f to "Good"
        PasswordPolicy.Strength.STRONG -> 1f to "Strong"
    }
    LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth())
    Text("Strength: $label", style = MaterialTheme.typography.labelMedium)
    if (problems.isNotEmpty()) Text("Still needed: " + problems.joinToString(", "), style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.error)
}

@Composable
fun RegisterScreen(vm: RegisterViewModel, onRegistered: () -> Unit, onBack: () -> Unit) {
    val f by vm.form.collectAsState()
    LaunchedEffect(f.done) { if (f.done) onRegistered() }
    var userId by rememberSaveable { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var confirm by remember { mutableStateOf("") }
    var question by rememberSaveable { mutableStateOf(SECURITY_QUESTIONS.first()) }
    var answer by remember { mutableStateOf("") }
    var pin by remember { mutableStateOf("") }
    var pinConfirm by remember { mutableStateOf("") }

    FormColumn {
        Header("Create your vault", "Your master password never leaves this phone. Choose one you'll remember: it must be changed every 30 days.")
        PlainField(userId, { userId = it.lowercase().filter { c -> c.isLetterOrDigit() || c in "._-" }.take(64) }, "User ID")
        SecretField(password, { password = it }, "Master password")
        StrengthMeter(password, userId)
        SecretField(confirm, { confirm = it }, "Confirm master password",
            isError = confirm.isNotEmpty() && confirm != password,
            supportingText = if (confirm.isNotEmpty() && confirm != password) "Doesn't match" else null)
        QuestionPicker(question) { question = it }
        SecretField(answer, { answer = it }, "Security answer",
            supportingText = "Not case-sensitive. Needed at every sign-in and to recover your vault.")
        SecretField(pin, { if (it.length <= 12 && it.all(Char::isDigit)) pin = it }, "Phone PIN (6–12 digits)", numeric = true, allowReveal = false)
        SecretField(pinConfirm, { if (it.length <= 12 && it.all(Char::isDigit)) pinConfirm = it }, "Confirm PIN",
            numeric = true, allowReveal = false, imeAction = ImeAction.Done)
        ErrorText(f.error)
        PrimaryButton("Create account", f.busy,
            enabled = userId.length >= 3 && password.isNotEmpty() && answer.isNotBlank() && pin.length >= 6) {
            vm.register(userId, password.toCharArray(), confirm.toCharArray(), question, answer, pin.toCharArray(), pinConfirm.toCharArray())
        }
        TextButton(onClick = onBack) { Text("I already have an account") }
    }
}

@Composable
fun RecoveryCodeScreen(vm: RegisterViewModel, onDone: (userId: String) -> Unit) {
    var saved by remember { mutableStateOf(false) }
    val code = remember { vm.recoveryCode?.let { String(it) }.orEmpty() }
    FormColumn {
        Header("Save your recovery code")
        Text("If you forget your master password, this code plus your security answer is the ONLY way to get your vault back. " +
            "SecretVault can't see or reset your data. Write it on paper and keep it somewhere safe. Don't screenshot it (screenshots are blocked anyway).",
            style = MaterialTheme.typography.bodyMedium)
        Card(Modifier.fillMaxWidth()) {
            DisableSelection {
                Text(code, modifier = Modifier.fillMaxWidth().padding(20.dp), textAlign = TextAlign.Center,
                    fontFamily = FontFamily.Monospace, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Checkbox(checked = saved, onCheckedChange = { saved = it })
            Text("I've written down my recovery code")
        }
        PrimaryButton("Continue to sign in", busy = false, enabled = saved) {
            vm.forgetRecoveryCode()
            onDone(vm.userId)
        }
    }
}

@Composable
fun ForgotPasswordScreen(vm: ForgotPasswordViewModel, onDone: () -> Unit, onBack: () -> Unit) {
    val f by vm.form.collectAsState()
    var userId by rememberSaveable { mutableStateOf("") }
    var answer by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var confirm by remember { mutableStateOf("") }
    FormColumn {
        Header("Reset master password", "You need your security answer and the recovery code you saved when you created your account.")
        if (f.done) {
            Text("Your password was reset. Sign in with the new password.", style = MaterialTheme.typography.bodyLarge)
            PrimaryButton("Go to sign in", busy = false, onClick = onDone)
            return@FormColumn
        }
        PlainField(userId, { userId = it.lowercase() }, "User ID")
        SecretField(answer, { answer = it }, "Security answer")
        PlainField(code, { code = it.uppercase().take(40) }, "Recovery code (XXXX-XXXX-…)")
        SecretField(password, { password = it }, "New master password")
        StrengthMeter(password, userId)
        SecretField(confirm, { confirm = it }, "Confirm new password", imeAction = ImeAction.Done)
        ErrorText(f.error)
        PrimaryButton("Reset password", f.busy, enabled = userId.isNotBlank() && answer.isNotBlank() && code.isNotBlank() && password.isNotEmpty()) {
            vm.reset(userId, answer, code.toCharArray(), password.toCharArray(), confirm.toCharArray())
        }
        TextButton(onClick = onBack) { Text("Back to sign in") }
    }
}

@Composable
fun ChangePasswordScreen(vm: ChangePasswordViewModel, forced: Boolean, userId: String, onDone: () -> Unit, onBack: (() -> Unit)?) {
    val f by vm.form.collectAsState()
    LaunchedEffect(f.done) { if (f.done) onDone() }
    var current by remember { mutableStateOf("") }
    var new by remember { mutableStateOf("") }
    var confirm by remember { mutableStateOf("") }
    FormColumn {
        Header("Change master password",
            if (forced) "Your password is more than 30 days old. For your security, choose a new one to continue."
            else "Your vault stays the same; only the key that protects it changes.")
        SecretField(current, { current = it }, "Current password")
        SecretField(new, { new = it }, "New password")
        StrengthMeter(new, userId)
        SecretField(confirm, { confirm = it }, "Confirm new password", imeAction = ImeAction.Done)
        Text("You can't reuse any of your last 5 passwords.", style = MaterialTheme.typography.bodySmall)
        ErrorText(f.error)
        PrimaryButton("Change password", f.busy, enabled = current.isNotEmpty() && new.isNotEmpty()) {
            vm.change(current.toCharArray(), new.toCharArray(), confirm.toCharArray())
        }
        if (onBack != null) TextButton(onClick = onBack) { Text("Cancel") }
        if (forced) TextButton(onClick = vm::signOut) { Text("Sign out") }
    }
}

@Composable
fun PinUnlockScreen(vm: UnlockViewModel, attemptsLeft: Int) {
    val f by vm.form.collectAsState()
    var pin by remember { mutableStateOf("") }
    FormColumn {
        Header("Vault locked", "Enter your phone PIN to continue.")
        SecretField(pin, { if (it.length <= 12 && it.all(Char::isDigit)) pin = it }, "PIN", numeric = true,
            imeAction = ImeAction.Done, allowReveal = false)
        ErrorText(f.error)
        if (attemptsLeft in 1..3) Text("$attemptsLeft attempt(s) left before PIN unlock is disabled.", style = MaterialTheme.typography.bodySmall)
        PrimaryButton("Unlock", f.busy, enabled = pin.length >= 6) { vm.unlock(pin.toCharArray()); pin = "" }
        TextButton(onClick = vm::signOut) { Text("Sign out") }
    }
}
