package app.boxapp.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Remove
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SuggestionChip
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import app.boxapp.core.Draft
import app.boxapp.core.Draft.Phase
import app.boxapp.core.RemoteItemDetail
import app.boxapp.core.clipped
import app.boxapp.core.isCancelled
import app.boxapp.core.matches
import app.boxapp.core.text
import kotlinx.coroutines.launch

@Composable
fun DraftEditor(id: String, onClose: () -> Unit) {
    val store = LocalStore.current
    val draft = store.draft(id)
    val editable = draft != null && store.uploadingID != id
    fun change(change: (Draft) -> Draft) = store.update(id, change)

    // Editing takes an item back out of the upload queue so half-typed changes are not sent.
    LaunchedEffect(id) { if (draft?.phase == Phase.Queued && editable) change { it.copy(phase = Phase.Review) } }

    FullScreen("Item", onClose, actions = {
        TextButton({ store.save(listOf(id)); onClose() }, enabled = editable && draft.canSave) { Text("Save") }
    }) { padding ->
        if (draft == null) return@FullScreen Message(Icons.Rounded.CheckCircle, "Saved", "", Modifier.padding(padding))
        Column(Modifier.verticalScroll(rememberScrollState()).padding(padding).padding(vertical = 8.dp), Arrangement.spacedBy(8.dp)) {
            if (draft.photos.isNotEmpty()) LazyRow(Modifier.padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) { items(draft.photos) { LocalPhoto(it, 150.dp) } }
            if (draft.phase == Phase.Recognizing) Text("Recognising… you can already type.", Modifier.padding(horizontal = 16.dp))
            draft.message?.let { Text(it, Modifier.padding(horizontal = 16.dp), color = warning) }
            if (store.unrecognizedDrafts.any { it.id == id }) {
                TextButton({ store.recognize(listOf(id)) }, Modifier.padding(horizontal = 8.dp)) { Text("Recognise") }
            }
            DraftFields(draft, editable, startsNaming = draft.name.isEmpty() && (draft.photos.isEmpty() || store.settings.recognizer == null), change = ::change)
            TextButton({ store.delete(id); onClose() }, Modifier.padding(horizontal = 8.dp), editable) { Text("Delete", color = MaterialTheme.colorScheme.error) }
        }
    }
}

/** What can be filled in about an item. */
@Composable
private fun DraftFields(draft: Draft, editable: Boolean, startsNaming: Boolean = false, change: ((Draft) -> Draft) -> Unit) {
    val store = LocalStore.current
    val naming = remember { FocusRequester() }
    var pickingPlace by remember { mutableStateOf(false) }
    Field("Name", draft.name, editable, Modifier.focusRequester(naming).testTag("draftName")) { text -> change { it.copy(name = text) } }
    // Without help from the AI the name is what has to be typed.
    LaunchedEffect(Unit) { if (startsNaming) naming.requestFocus() }
    Field("Description", draft.details, editable) { text -> change { it.copy(details = text) } }
    Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
        Text("Quantity: ${draft.quantity}", Modifier.weight(1f))
        IconButton({ change { it.copy(quantity = it.quantity - 1) } }, enabled = editable && draft.quantity > 1) { Icon(Icons.Rounded.Remove, "Fewer") }
        IconButton({ change { it.copy(quantity = it.quantity + 1) } }, enabled = editable && draft.quantity < 9999) { Icon(Icons.Rounded.Add, "More") }
    }
    ListRow(
        { Text("Container") }, Modifier.clickable(editable) { pickingPlace = true },
        supportingContent = { if (draft.placeID == null) Text("Choose", color = warning) else Text(store.path(draft.placeID)) },
    )
    SectionTitle("Categories")
    Categories(draft, editable, change)
    SectionTitle("Details")
    Field("Manufacturer", draft.manufacturer, editable) { text -> change { it.copy(manufacturer = text) } }
    Field("Model", draft.modelNumber, editable) { text -> change { it.copy(modelNumber = text) } }
    if (pickingPlace) PlacePicker(draft.placeID, { pickingPlace = false }) { place -> change { it.copy(placeID = place) } }
}

/** Changes an item that is already stored. Only for backends that allow it; Homebox has its own web page for that. */
@Composable
fun ItemEditor(detail: RemoteItemDetail, onClose: () -> Unit) {
    val store = LocalStore.current
    val scope = rememberCoroutineScope()
    var draft by remember {
        mutableStateOf(detail.item.run {
            Draft(photos = emptyList(), placeID = detail.placeID, name = name, details = description, quantity = quantity, tags = tagNames,
                manufacturer = detail.manufacturer, modelNumber = detail.modelNumber, phase = Phase.Review)
        })
    }
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    fun save() = scope.launch {
        saving = true
        try { store.updateItem(detail.item.id, draft); onClose() } catch (failure: Exception) {
            if (failure.isCancelled) throw failure else error = failure.text
        } finally { saving = false }
    }
    FullScreen("Edit item", onClose, actions = { TextButton({ save() }, enabled = draft.canSave && !saving) { Text("Save") } }) { padding ->
        Column(Modifier.verticalScroll(rememberScrollState()).padding(padding).padding(vertical = 8.dp), Arrangement.spacedBy(8.dp)) {
            error?.let { Text(it, Modifier.padding(horizontal = 16.dp), color = warning) }
            DraftFields(draft, !saving) { draft = it(draft) }
        }
    }
}

@Composable
private fun Field(title: String, value: String, enabled: Boolean, modifier: Modifier = Modifier, onChange: (String) -> Unit) = OutlinedTextField(
    value, onChange, modifier.fillMaxWidth().padding(horizontal = 16.dp), enabled, label = { Text(title) },
    keyboardOptions = KeyboardOptions(KeyboardCapitalization.Sentences),
)

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Categories(draft: Draft, enabled: Boolean, change: ((Draft) -> Draft) -> Unit) {
    val known = LocalStore.current.state.tags.map { it.name }
    var new by remember { mutableStateOf("") }
    fun add() {
        val tag = new.trim().clipped(255)
        if (tag.isNotEmpty()) change { if (it.tags.any(tag::matches)) it else it.copy(tags = it.tags + tag) }
        new = ""
    }
    FlowRow(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) {
        for (tag in known + draft.tags.filter { known.none(it::matches) }) {
            val selected = draft.tags.any(tag::matches)
            FilterChip(selected, {
                change { it.copy(tags = if (selected) it.tags.filterNot(tag::matches) else it.tags + tag) }
            }, { Text(tag) }, enabled = enabled)
        }
        draft.suggestedTag?.let { suggestion ->
            SuggestionChip({ change { it.copy(tags = it.tags + suggestion, suggestedTag = null) } }, { Text("+ $suggestion") }, enabled = enabled)
        }
    }
    OutlinedTextField(
        new, { new = it }, Modifier.fillMaxWidth().padding(horizontal = 16.dp), enabled, label = { Text("New category") }, singleLine = true,
        trailingIcon = { if (new.isNotBlank()) IconButton(::add) { Icon(Icons.Rounded.Add, "Add") } },
        keyboardOptions = KeyboardOptions(KeyboardCapitalization.Sentences, imeAction = ImeAction.Done), keyboardActions = KeyboardActions(onDone = { add() }),
    )
}
