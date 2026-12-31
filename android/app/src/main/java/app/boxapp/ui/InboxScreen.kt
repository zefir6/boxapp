package app.boxapp.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.CloudUpload
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.boxapp.core.Draft
import app.boxapp.core.Draft.Phase
import kotlinx.coroutines.launch

/** Pull down to sync with the server. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Refreshable(modifier: Modifier = Modifier, afterwards: () -> Unit = {}, content: @Composable () -> Unit) {
    val store = LocalStore.current
    val scope = rememberCoroutineScope()
    var refreshing by remember { mutableStateOf(false) }
    PullToRefreshBox(refreshing, {
        scope.launch {
            refreshing = true
            try { store.resume(); store.sync(); afterwards() } finally { refreshing = false }
        }
    }, modifier.fillMaxSize()) { content() }
}

/** Everything photographed but not yet on the server. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun InboxScreen() {
    val store = LocalStore.current
    var editing by remember { mutableStateOf<String?>(null) }
    Scaffold(
        topBar = { TopAppBar({ Text("Inbox") }, actions = {
            IconButton({ editing = store.addBlankDraft() }) { Icon(Icons.Rounded.Add, "Add without photo") }
        }) },
        bottomBar = {
            val ready = store.readyDrafts
            if (ready.isNotEmpty()) Button({ store.save(ready.map { it.id }) }, Modifier.fillMaxWidth().padding(16.dp).testTag("saveAll")) {
                Text("Save all (${ready.size})")
            }
        },
    ) { padding ->
        Refreshable(Modifier.padding(padding)) {
            LazyColumn(Modifier.fillMaxSize()) {
                store.syncError?.let { item { Text(it, Modifier.padding(16.dp), color = warning) } }
                val unnamed = store.unrecognizedDrafts
                if (unnamed.isNotEmpty()) item {
                    TextButton({ store.recognize(unnamed.map { it.id }) }, Modifier.padding(horizontal = 8.dp).testTag("recognizeAll")) {
                        Icon(Icons.Rounded.AutoAwesome, null, Modifier.padding(end = 8.dp).size(20.dp))
                        Text("Recognise all (${unnamed.size})")
                    }
                }
                items(store.state.drafts.reversed(), key = { it.id }) { draft ->
                    DraftRow(draft, Modifier.animateItem().clickable(enabled = draft.id != store.uploadingID) { editing = draft.id })
                }
                if (store.state.drafts.isEmpty()) item {
                    Message(
                        Icons.Rounded.CheckCircle, "All done",
                        "Things you photograph appear here until they are saved to ${store.settings.backendKind.title}.", Modifier.padding(top = 96.dp),
                    )
                }
            }
        }
    }
    editing?.let { id -> DraftEditor(id) { editing = null; store.discardBlankDrafts() } }
}

@Composable
private fun DraftRow(draft: Draft, modifier: Modifier) {
    val store = LocalStore.current
    val faint = MaterialTheme.colorScheme.onSurfaceVariant
    Row(modifier.fillMaxWidth().padding(16.dp, 8.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        LocalPhoto(draft.photos.firstOrNull() ?: "", 64.dp)
        Column(Modifier.weight(1f)) {
            val title = when {
                draft.name.isNotEmpty() -> if (draft.quantity > 1) "${draft.quantity} × ${draft.name}" else draft.name
                draft.phase == Phase.Recognizing -> "Recognising…"
                else -> "Needs a name"
            }
            Text(title, color = if (draft.name.isEmpty()) faint else MaterialTheme.colorScheme.onSurface, maxLines = 2, style = MaterialTheme.typography.titleMedium)
            if (draft.placeID == null) Text("Choose container", color = warning, style = MaterialTheme.typography.bodyMedium)
            else Text(store.path(draft.placeID), color = faint, maxLines = 1, overflow = TextOverflow.StartEllipsis, style = MaterialTheme.typography.bodyMedium)
            if (draft.tags.isNotEmpty()) Text(draft.tags.joinToString(), color = faint, style = MaterialTheme.typography.bodySmall)
            draft.message?.let {
                Text(it, color = if (draft.phase == Phase.Failed) MaterialTheme.colorScheme.error else warning, maxLines = 3, style = MaterialTheme.typography.bodySmall)
            }
        }
        if (draft.id == store.uploadingID) CircularProgressIndicator(Modifier.size(24.dp)) else Box {
            when (draft.phase) {
                Phase.Recognizing -> Icon(Icons.Rounded.AutoAwesome, "Recognising", tint = MaterialTheme.colorScheme.primary)
                Phase.Queued -> Icon(Icons.Rounded.CloudUpload, "Waiting to upload", tint = faint)
                Phase.Failed -> Icon(Icons.Rounded.Warning, "Failed", tint = MaterialTheme.colorScheme.error)
                Phase.Review -> {}
            }
        }
    }
}
