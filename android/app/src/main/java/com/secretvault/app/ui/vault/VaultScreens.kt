package com.secretvault.app.ui.vault

import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Badge
import androidx.compose.material.icons.filled.CloudSync
import androidx.compose.material.icons.filled.CreditCard
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.Key
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.automirrored.filled.StickyNote2
import androidx.compose.material.icons.filled.Category
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.secretvault.app.ui.auth.IntegrityWarnings
import com.secretvault.app.ui.components.CopyButton
import com.secretvault.app.ui.components.ErrorText
import com.secretvault.app.ui.components.LabeledRow
import com.secretvault.app.ui.components.MaskedValue
import com.secretvault.app.ui.components.PlainField
import com.secretvault.app.ui.components.PrimaryButton
import com.secretvault.app.ui.components.SecretField
import com.secretvault.core.model.CustomField
import com.secretvault.core.model.EntryType
import com.secretvault.core.model.SecretEntry
import com.secretvault.core.model.VersionHistory
import com.secretvault.core.policy.PasswordGenerator
import java.text.DateFormat
import java.util.Date

private fun EntryType.icon(): ImageVector = when (this) {
    EntryType.PASSWORD -> Icons.Filled.Key
    EntryType.CARD -> Icons.Filled.CreditCard
    EntryType.NOTE -> Icons.AutoMirrored.Filled.StickyNote2
    EntryType.IDENTITY -> Icons.Filled.Badge
    EntryType.OTHER -> Icons.Filled.Category
}

private fun EntryType.label() = name.lowercase().replaceFirstChar { it.uppercase() }

private fun formatTime(millis: Long): String =
    DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(millis))

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun BackBar(title: String, onBack: () -> Unit, actions: @Composable () -> Unit = {}) {
    TopAppBar(
        title = { Text(title) },
        navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") } },
        actions = { actions() },
    )
}

// ---------------------------------------------------------------------------------------- list

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun VaultListScreen(vm: VaultListViewModel, onOpen: (String) -> Unit, onAdd: () -> Unit, onSettings: () -> Unit, onChangePassword: () -> Unit) {
    val entries by vm.entries.collectAsState()
    val query by vm.query.collectAsState()
    val message by vm.message.collectAsState()
    val syncing by vm.syncing.collectAsState()
    val daysLeft by vm.passwordDaysLeft.collectAsState()
    val snackbar = remember { SnackbarHostState() }
    LaunchedEffect(message) { message?.let { snackbar.showSnackbar(it); vm.consumeMessage() } }

    Scaffold(
        topBar = {
            TopAppBar(title = { Text("SecretVault") }, actions = {
                if (vm.cloudSync) IconButton(onClick = vm::sync, enabled = !syncing) { Icon(Icons.Filled.CloudSync, "Sync with cloud") }
                IconButton(onClick = vm::lock) { Icon(Icons.Filled.Lock, "Lock now") }
                IconButton(onClick = onSettings) { Icon(Icons.Filled.Settings, "Settings") }
            })
        },
        floatingActionButton = { FloatingActionButton(onClick = onAdd) { Icon(Icons.Filled.Add, "Add entry") } },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { pad ->
        Column(Modifier.padding(pad).fillMaxSize()) {
            if (daysLeft != null && daysLeft!! <= 5) {
                Card(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp).clickable(onClick = onChangePassword),
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.tertiaryContainer)) {
                    Text("Your master password expires in $daysLeft day(s). Tap to change it now.", Modifier.padding(12.dp))
                }
            }
            OutlinedTextField(
                value = query, onValueChange = { vm.query.value = it },
                leadingIcon = { Icon(Icons.Filled.Search, null) }, placeholder = { Text("Search") }, singleLine = true,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
            )
            if (entries.isEmpty()) {
                Column(Modifier.fillMaxSize().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center) {
                    Text(if (query.isBlank()) "Your vault is empty" else "No matches", style = MaterialTheme.typography.titleMedium)
                    if (query.isBlank()) Text("Tap + to add a password, card, note or ID.", style = MaterialTheme.typography.bodyMedium)
                }
            } else {
                LazyColumn(contentPadding = PaddingValues(bottom = 88.dp)) {
                    items(entries, key = { it.id }) { e ->
                        ListItem(
                            headlineContent = { Text(e.title) },
                            supportingContent = { if (e.username.isNotEmpty()) Text(e.username) },
                            leadingContent = { Icon(e.type.icon(), contentDescription = e.type.label()) },
                            modifier = Modifier.clickable { onOpen(e.id.toString()) },
                        )
                        HorizontalDivider()
                    }
                }
            }
        }
    }
}

// ---------------------------------------------------------------------------------------- detail

@Composable
fun EntryDetailScreen(vm: EntryViewModel, onBack: () -> Unit, onEdit: () -> Unit, onHistory: () -> Unit) {
    val s by vm.state.collectAsState()
    var confirmDelete by remember { mutableStateOf(false) }
    LaunchedEffect(s.deleted) { if (s.deleted) onBack() }

    Scaffold(topBar = {
        BackBar(s.entry?.title ?: "", onBack) {
            IconButton(onClick = onHistory) { Icon(Icons.Filled.History, "Previous versions") }
            IconButton(onClick = onEdit) { Icon(Icons.Filled.Edit, "Edit") }
            IconButton(onClick = { confirmDelete = true }) { Icon(Icons.Filled.Delete, "Delete") }
        }
    }) { pad ->
        val e = s.entry
        Column(Modifier.padding(pad).padding(16.dp).verticalScroll(rememberScrollState())) {
            ErrorText(s.error)
            if (e == null) {
                if (!s.loading) Text("This entry no longer exists.")
                return@Column
            }
            EntryFields(e, onCopy = vm::copy)
            Spacer(Modifier.padding(8.dp))
            Text("Last changed ${formatTime(e.modifiedAt)} · ${s.history.size} of ${VersionHistory.MAX_OLD_VERSIONS} previous versions kept",
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }

    if (confirmDelete) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            title = { Text("Delete entry?") },
            text = { Text("The entry and its previous versions will be deleted from this phone" +
                " (and from the cloud backup, if it is on).") },
            confirmButton = { TextButton(onClick = { confirmDelete = false; vm.delete() }) { Text("Delete") } },
            dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text("Cancel") } },
        )
    }
}

/** Shared read-only rendering of an entry. Every secret value is masked until revealed. */
@Composable
private fun EntryFields(e: SecretEntry, onCopy: ((String, String) -> Unit)?) {
    LabeledRow("Type", e.type.label())
    if (e.username.isNotEmpty()) LabeledRow(if (e.type == EntryType.CARD) "Card holder" else "Username", e.username) {
        if (onCopy != null) CopyButton("username") { onCopy("Username", e.username) }
    }
    if (e.password.isNotEmpty()) MaskedValue(if (e.type == EntryType.CARD) "Card number / PIN" else "Password", e.password,
        onCopy = onCopy?.let { { it("Password", e.password) } })
    if (e.url.isNotEmpty()) LabeledRow("Website", e.url)
    e.fields.forEach { f ->
        if (f.hidden) MaskedValue(f.name, f.value, onCopy = onCopy?.let { { it(f.name, f.value) } })
        else LabeledRow(f.name, f.value) { if (onCopy != null) CopyButton(f.name) { onCopy(f.name, f.value) } }
    }
    // Notes can contain private details too, so they are masked as well.
    if (e.notes.isNotEmpty()) MaskedValue("Notes", e.notes, onCopy = null)
}

// ---------------------------------------------------------------------------------------- edit

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EditEntryScreen(vm: EntryViewModel, isNew: Boolean, onDone: () -> Unit, onBack: () -> Unit) {
    val s by vm.state.collectAsState()
    LaunchedEffect(s.saved) { if (s.saved) onDone() }
    if (s.loading) return

    val initial = s.entry ?: SecretEntry(title = "")
    var type by remember(initial) { mutableStateOf(initial.type) }
    var title by remember(initial) { mutableStateOf(initial.title) }
    var username by remember(initial) { mutableStateOf(initial.username) }
    var password by remember(initial) { mutableStateOf(initial.password) }
    var url by remember(initial) { mutableStateOf(initial.url) }
    var notes by remember(initial) { mutableStateOf(initial.notes) }
    val fields = remember(initial) { mutableStateListOf<CustomField>().apply { addAll(initial.fields) } }

    Scaffold(topBar = { BackBar(if (isNew) "New entry" else "Edit entry", onBack) }) { pad ->
        Column(
            Modifier.padding(pad).imePadding().padding(16.dp).verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())) {
                EntryType.entries.forEach { t ->
                    FilterChip(selected = type == t, onClick = { type = t }, label = { Text(t.label()) })
                }
            }
            PlainField(title, { title = it }, "Title", autoCorrect = true)
            PlainField(username, { username = it }, if (type == EntryType.CARD) "Card holder" else "Username / email",
                keyboardType = KeyboardType.Email)
            SecretField(password, { password = it }, if (type == EntryType.CARD) "Card number / PIN" else "Password",
                trailing = {
                    IconButton(onClick = { password = String(PasswordGenerator.generate(20)) }) {
                        Icon(Icons.Filled.AutoAwesome, "Generate strong password")
                    }
                })
            PlainField(url, { url = it }, "Website", keyboardType = KeyboardType.Uri)
            fields.forEachIndexed { i, f ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        PlainField(f.name, { fields[i] = f.copy(name = it) }, "Field name")
                        if (f.hidden) SecretField(f.value, { fields[i] = f.copy(value = it) }, "Value")
                        else PlainField(f.value, { fields[i] = f.copy(value = it) }, "Value")
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Switch(checked = f.hidden, onCheckedChange = { fields[i] = f.copy(hidden = it) })
                            Spacer(Modifier.width(8.dp))
                            Text("Hide value")
                        }
                    }
                    IconButton(onClick = { fields.removeAt(i) }) { Icon(Icons.Filled.Delete, "Remove field") }
                }
            }
            OutlinedButton(onClick = { fields.add(CustomField("", "")) }) { Text("Add custom field") }
            PlainField(notes, { notes = it }, "Notes", singleLine = false, autoCorrect = false)
            ErrorText(s.error)
            PrimaryButton("Save", busy = false, enabled = title.isNotBlank()) {
                vm.save(SecretEntry(type = type, title = title.trim(), username = username.trim(), password = password,
                    url = url.trim(), notes = notes, fields = fields.filter { it.name.isNotBlank() }))
            }
            if (!isNew) Text("Saving keeps the current version in history (up to ${VersionHistory.MAX_OLD_VERSIONS}); older ones are deleted automatically.",
                style = MaterialTheme.typography.bodySmall)
        }
    }
}

// ---------------------------------------------------------------------------------------- history

@Composable
fun HistoryScreen(vm: EntryViewModel, onBack: () -> Unit) {
    val s by vm.state.collectAsState()
    var confirm by remember { mutableStateOf<Int?>(null) }
    Scaffold(topBar = { BackBar("Previous versions", onBack) }) { pad ->
        LazyColumn(Modifier.padding(pad), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item {
                Text("SecretVault keeps the last ${VersionHistory.MAX_OLD_VERSIONS} versions of each entry. Older versions are deleted automatically.",
                    style = MaterialTheme.typography.bodyMedium)
                ErrorText(s.error)
            }
            if (s.history.isEmpty()) item { Text("No previous versions yet.") }
            items(s.history, key = { it.version }) { h ->
                Card(Modifier.fillMaxWidth()) {
                    Column(Modifier.padding(16.dp)) {
                        Text("Version ${h.version} · saved ${formatTime(h.entry.modifiedAt)}", style = MaterialTheme.typography.titleSmall)
                        EntryFields(h.entry, onCopy = null)
                        TextButton(onClick = { confirm = h.version }) { Text("Restore this version") }
                    }
                }
            }
        }
    }
    confirm?.let { v ->
        AlertDialog(
            onDismissRequest = { confirm = null },
            title = { Text("Restore version $v?") },
            text = { Text("It becomes the current version. The current one moves into history.") },
            confirmButton = { TextButton(onClick = { confirm = null; vm.restore(v) }) { Text("Restore") } },
            dismissButton = { TextButton(onClick = { confirm = null }) { Text("Cancel") } },
        )
    }
}

// ---------------------------------------------------------------------------------------- settings

@Composable
fun SettingsScreen(vm: SettingsViewModel, onBack: () -> Unit, onChangePassword: () -> Unit) {
    val s by vm.state.collectAsState()
    val lockOptions = listOf(0 to "Immediately", 30 to "30 seconds", 60 to "1 minute", 300 to "5 minutes")
    Scaffold(topBar = { BackBar("Settings", onBack) }) { pad ->
        Column(Modifier.padding(pad).padding(16.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            IntegrityWarnings(vm.integrityWarnings)
            Text("Signed in as ${vm.userId}", style = MaterialTheme.typography.titleMedium)

            Card(Modifier.fillMaxWidth()) {
                Column(Modifier.padding(16.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text("Cloud backup (Azure)", style = MaterialTheme.typography.titleSmall)
                            Text("Entries are encrypted on this phone first. The server only stores ciphertext, so it can't read them.",
                                style = MaterialTheme.typography.bodySmall)
                        }
                        Switch(checked = s.cloudSync, enabled = !s.busy, onCheckedChange = vm::setCloudSync)
                    }
                    if (s.cloudSync && s.lastSyncAt > 0) Text("Last sync: ${formatTime(s.lastSyncAt)}", style = MaterialTheme.typography.bodySmall)
                }
            }

            Text("Auto-lock", style = MaterialTheme.typography.titleSmall)
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.horizontalScroll(rememberScrollState())) {
                lockOptions.forEach { (sec, label) ->
                    FilterChip(selected = s.autoLockSeconds == sec, onClick = { vm.setAutoLock(sec) }, label = { Text(label) })
                }
            }

            OutlinedButton(onClick = onChangePassword, modifier = Modifier.fillMaxWidth()) { Text("Change master password") }

            Text("Signed-in devices", style = MaterialTheme.typography.titleSmall)
            s.devices.filter { !it.revoked }.forEach { d ->
                ListItem(
                    headlineContent = { Text(d.name + if (d.current) " (this phone)" else "") },
                    supportingContent = { Text("Last seen ${d.lastSeenAt.take(16).replace('T', ' ')} UTC") },
                    trailingContent = { if (!d.current) TextButton(onClick = { vm.revoke(d.id) }) { Text("Remove") } },
                )
            }
            ErrorText(s.message)

            OutlinedButton(onClick = vm::lock, modifier = Modifier.fillMaxWidth()) { Text("Lock now") }
            OutlinedButton(onClick = vm::signOut, modifier = Modifier.fillMaxWidth()) { Text("Sign out") }
        }
    }
}
