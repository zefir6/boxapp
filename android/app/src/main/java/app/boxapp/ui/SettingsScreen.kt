package app.boxapp.ui

import android.text.format.DateUtils
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExposedDropdownMenuAnchorType
import androidx.compose.material3.ExposedDropdownMenuBox
import androidx.compose.material3.ExposedDropdownMenuDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedSecureTextField
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import app.boxapp.ai.AIProvider
import app.boxapp.ai.phoneLanguage
import app.boxapp.backend.BackendKind
import app.boxapp.backend.HomeboxBackend
import app.boxapp.core.isCancelled
import app.boxapp.core.text
import app.boxapp.store.AppSettings
import app.boxapp.store.Tab
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch

private val wide = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp)

/** Outcome of checking a key: null while unknown. */
private data class Outcome(val text: String, val failed: Boolean)

@Composable
private fun Outcome.Show() = Text(text, wide, color = if (failed) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen() {
    val store = LocalStore.current
    Scaffold(topBar = { TopAppBar({ Text(if (store.settings.isConnected) "Settings" else "Welcome") }) }) { padding ->
        Column(Modifier.padding(padding).imePadding().verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            StorageSection()
            AISection()
            if (store.settings.isConnected) {
                SectionTitle("Start")
                Dropdown("Open the app with", Tab.entries - Tab.Settings, store.settings.startTab, { it.name }) { store.settings.startTab = it }
                SwitchRow("One photo per item", store.settings.onePhotoPerItem, "Every photo goes straight to the Inbox and you never tap Done.") {
                    store.settings.onePhotoPerItem = it
                }
                if (store.settings.backendKind != BackendKind.Local) SyncSection()
            }
            val links = LocalUriHandler.current
            TextButton({ links.openUri("https://github.com/zefir6/boxapp/blob/main/PRIVACY.md") }) { Text("Privacy policy") }
        }
    }
}

@Composable
private fun StorageSection() {
    val store = LocalStore.current
    val settings = store.settings
    val scope = rememberCoroutineScope()
    var kind by remember { mutableStateOf(settings.backendKind) }
    var url by remember { mutableStateOf(settings.serverURL) }
    var token by remember { mutableStateOf(settings.serverToken) }
    var checking by remember { mutableStateOf(false) }
    var offeringMove by remember { mutableStateOf(false) }
    var outcome by remember { mutableStateOf<Outcome?>(null) }
    val address = AppSettings.normalize(url)

    fun work(block: suspend () -> Unit) = scope.launch {
        checking = true
        try { block() } catch (error: Exception) { if (error.isCancelled) throw error else outcome = Outcome(error.text, true) } finally { checking = false }
    }
    suspend fun switchToHomebox(moving: Boolean) {
        store.useHomebox(url, token, moving)
        outcome = Outcome(if (moving) "Moving to Homebox. See the Inbox." else "Connected to Homebox", false)
    }
    fun connect() = work {
        if (address == null) return@work
        outcome = Outcome("Connected to " + HomeboxBackend(address, token.trim()).verify(), false)
        if (settings.backendKind == BackendKind.Local) {
            if (settings.library.contents().isEmpty) switchToHomebox(false) else { outcome = null; offeringMove = true }
        } else {
            val sameServer = AppSettings.normalize(settings.serverURL) == address
            settings.setConnection(url, token)
            if (sameServer) store.sync() else store.connectionChanged()
        }
    }

    SectionTitle("Storage")
    Dropdown("Items are kept", BackendKind.entries, kind, { it.whereItemsAre }) { kind = it; outcome = null }
    if (kind == BackendKind.Local) {
        if (settings.backendKind == BackendKind.Local) {
            Note("No server or account needed. Everything is stored only on this phone. You can move it to Homebox later.")
        } else {
            Note("Your items stay in Homebox, and you start with what is on this phone.")
            Button({ store.useThisPhone() }, wide) { Text("Use this phone") }
        }
    } else {
        OutlinedTextField(
            url, { url = it }, wide, label = { Text("Server address") }, singleLine = true,
            keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Uri),
        )
        KeyField("API key", token) { token = it }
        if (address?.startsWith("http://") == true) Note("This address uses http, so the API key is sent unencrypted. Use it only on a network you trust.")
        Button({ connect() }, wide, enabled = !checking && token.isNotBlank() && address != null) {
            Text(if (checking) "Checking…" else if (settings.backendKind == BackendKind.Homebox) "Check and save" else "Connect")
        }
    }
    outcome?.Show()
    if (offeringMove) AlertDialog(
        { offeringMove = false }, title = { Text("Move what is on this phone to Homebox?") },
        text = { Text("Containers, items and photos go through your Inbox and leave this phone once Homebox has them.") },
        confirmButton = { TextButton({ offeringMove = false; work { switchToHomebox(true) } }) { Text("Move to Homebox") } },
        dismissButton = { TextButton({ offeringMove = false; work { switchToHomebox(false) } }) { Text("Leave it on this phone") } },
    )
}

@Composable
private fun Note(text: String) = Text(text, wide, style = MaterialTheme.typography.bodySmall)

@Composable
private fun AISection() {
    val store = LocalStore.current
    val settings = store.settings
    val scope = rememberCoroutineScope()
    val provider = settings.aiProvider
    var checking by remember { mutableStateOf(false) }
    var outcome by remember(provider, settings.aiKey) { mutableStateOf<Outcome?>(null) }

    fun check() = scope.launch {
        checking = true
        val result = try { settings.checkAIKey(); Outcome(provider.keyAcceptedMessage, false) } catch (error: Exception) {
            if (error.isCancelled) throw error else Outcome(error.text, true)
        } finally { checking = false }
        if (provider == settings.aiProvider) outcome = result
    }

    SectionTitle("AI recognition")
    SwitchRow("Use AI", settings.useAI) { settings.useAI = it; store.resume() } // also releases items waiting for the AI
    if (!settings.useAI) return Text("No photo is sent to an AI. You fill in the details yourself, right after each item.", wide, style = MaterialTheme.typography.bodySmall)
    Dropdown("Service", AIProvider.entries, provider, { it.title }) { settings.aiProvider = it }
    KeyField("${provider.title} API key", settings.aiKey) { settings.aiKey = it }
    Dropdown("Model", provider.models, provider.models.first { it.id == settings.aiModel }, { it.title }) { settings.aiModel = it.id }
    Button(::check, wide, enabled = !checking && settings.aiKey.isNotBlank()) { Text(if (checking) "Checking…" else "Check key") }
    outcome?.Show()
    OutlinedTextField(
        settings.aiLanguage, { settings.aiLanguage = it }, wide, label = { Text("Language (empty: ${phoneLanguage()})") }, singleLine = true,
    )
    SwitchRow("Recognise automatically", settings.autoRecognize) { settings.autoRecognize = it }
    SwitchRow("Save without review", settings.autoSave) { settings.autoSave = it }
    val start = if (settings.autoRecognize) " This starts as soon as an item is in the Inbox." else " This starts only when you tap Recognise in the Inbox."
    Text(provider.privacyNote + start + " Without a key nothing is sent and you fill in the details yourself.", wide, style = MaterialTheme.typography.bodySmall)
}

@Composable
private fun SwitchRow(title: String, on: Boolean, note: String? = null, onChange: (Boolean) -> Unit) = ListRow(
    { Text(title) }, Modifier.clickable { onChange(!on) }.testTag(title),
    supportingContent = note?.let { { Text(it) } }, trailingContent = { Switch(on, onChange) },
)

@Composable
private fun SyncSection() {
    val store = LocalStore.current
    val scope = rememberCoroutineScope()
    SectionTitle("Sync")
    val last = store.state.lastSync?.let { DateUtils.getRelativeTimeSpanString(it).toString() } ?: "Never"
    ListRow({ Text("Last sync") }, supportingContent = { Text(last) })
    store.syncError?.let { Text(it, wide, color = warning) }
    Button({ scope.launch { store.sync() } }, wide, enabled = !store.isSyncing) { Text(if (store.isSyncing) "Syncing…" else "Sync now") }
}

@Composable
private fun KeyField(title: String, value: String, onChange: (String) -> Unit) = key(title) { // each AI service has its own
    val field = rememberTextFieldState(value)
    val changed by rememberUpdatedState(onChange)
    LaunchedEffect(field) { snapshotFlow { field.text.toString() }.drop(1).collect { changed(it) } }
    OutlinedSecureTextField(field, wide, label = { Text(title) })
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun <T> Dropdown(title: String, choices: List<T>, selected: T, name: (T) -> String, onSelect: (T) -> Unit) {
    var open by remember { mutableStateOf(false) }
    ExposedDropdownMenuBox(open, { open = it }) {
        OutlinedTextField(
            name(selected), {}, wide.menuAnchor(ExposedDropdownMenuAnchorType.PrimaryNotEditable), readOnly = true, singleLine = true,
            label = { Text(title) }, trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(open) },
        )
        DropdownMenu(open, { open = false }, Modifier.exposedDropdownSize()) {
            for (choice in choices) DropdownMenuItem({ Text(name(choice)) }, { onSelect(choice); open = false })
        }
    }
}
