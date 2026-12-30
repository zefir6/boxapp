package app.boxapp.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CloudOff
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.dp
import app.boxapp.core.Place

/** Pick a container or create one without leaving the flow. */
@Composable
fun PlacePicker(
    selection: String?, onClose: () -> Unit, title: String = "Container", canCreate: Boolean = true,
    /** Not offered, and neither is anything in it. */
    excluding: String? = null,
    /** Offers the top level too, when set. */
    onTopLevel: (() -> Unit)? = null,
    onSelect: (String) -> Unit,
) {
    val store = LocalStore.current
    var search by remember { mutableStateOf("") }
    var newName by remember { mutableStateOf<String?>(null) }
    fun choose(place: Place) { onSelect(place.id); onClose() }
    val recent = store.recentPlaces.filter { !store.isInside(it.id, excluding) }
    val tree = store.placeTree.filter { (place, _) -> !store.isInside(place.id, excluding) }

    FullScreen(title, onClose, actions = {
        if (canCreate) IconButton({ newName = "" }) { Icon(Icons.Rounded.Add, "New container") }
    }) { padding ->
        LazyColumn(contentPadding = padding) {
            item { SearchField(search, if (canCreate) "Find or create" else "Find") { search = it } }
            val query = search.trim()
            if (query.isEmpty()) {
                if (onTopLevel != null) item {
                    ListRow(
                        { Text("Top level") }, Modifier.clickable { onTopLevel(); onClose() },
                        trailingContent = { if (selection == null) Icon(Icons.Rounded.Check, "Selected") },
                    )
                }
                if (recent.isNotEmpty()) {
                    item { SectionTitle("Recent") }
                    items(recent) { PlaceRow(it, store.path(it.id), selected = it.id == selection) { choose(it) } }
                }
                item { SectionTitle("All containers") }
                items(tree) { (place, depth) -> PlaceRow(place, place.name, depth, place.id == selection) { choose(place) } }
            } else {
                items(tree.map { it.first }.filter { it.name.contains(query, ignoreCase = true) }) {
                    PlaceRow(it, store.path(it.id), selected = it.id == selection) { choose(it) }
                }
                if (canCreate) item {
                    ListRow({ Text("Create “$query”") }, Modifier.clickable { newName = query }, leadingContent = { Icon(Icons.Rounded.Add, null) })
                }
            }
        }
    }
    newName?.let { name -> NewPlaceScreen(name, store.place(selection)?.id, { newName = null }) { choose(it) } }
}

@Composable
private fun PlaceRow(place: Place, title: String, depth: Int = 0, selected: Boolean, onClick: () -> Unit) = ListRow(
    { Text(title) }, Modifier.clickable(onClick = onClick).padding(start = 18.dp * depth),
    trailingContent = {
        if (selected) Icon(Icons.Rounded.Check, "Selected") else if (place.isLocal) Icon(Icons.Rounded.CloudOff, "Not synced yet")
    },
)

@Composable
fun SearchField(value: String, hint: String, onChange: (String) -> Unit) = OutlinedTextField(
    value, onChange, Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp).testTag("search"),
    placeholder = { Text(hint) }, leadingIcon = { Icon(Icons.Rounded.Search, null) }, singleLine = true,
    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
)

@Composable
fun NewPlaceScreen(initialName: String, initialParent: String?, onClose: () -> Unit, onCreate: (Place) -> Unit = {}) {
    val store = LocalStore.current
    var name by remember { mutableStateOf(initialName) }
    var parent by remember { mutableStateOf(initialParent) }
    var makeLabel by rememberFlag("labelAfterCreate")
    var pickingParent by remember { mutableStateOf(false) }
    /** Set while the label of the new container is shown. */
    var created by remember { mutableStateOf<Place?>(null) }
    val focus = remember { FocusRequester() }

    fun finish(place: Place) {
        onClose()
        onCreate(store.place(place.id) ?: place) // it may have got its server id meanwhile
    }
    fun create() {
        if (name.isBlank()) return
        val place = store.createPlace(name, parent)
        if (makeLabel) created = place else finish(place)
    }

    created?.let { return LabelsScreen(listOf(it.id)) { finish(it) } }
    FullScreen("New container", onClose, actions = {
        TextButton(::create, enabled = name.isNotBlank()) { Text("Create") }
    }) { padding ->
        Column(Modifier.padding(padding)) {
            OutlinedTextField(
                name, { name = it }, Modifier.fillMaxWidth().padding(16.dp).focusRequester(focus).testTag("newPlaceName"),
                label = { Text("Name, e.g. Box 12") }, singleLine = true,
                keyboardOptions = KeyboardOptions(KeyboardCapitalization.Sentences, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { create() }),
            )
            ListRow(
                { Text("Inside") }, Modifier.clickable { pickingParent = true },
                supportingContent = { Text(parent?.let(store::path) ?: "Top level") },
                trailingContent = { if (parent != null) TextButton({ parent = null }) { Text("Top level") } },
            )
            ListRow(
                { Text("Make a QR label") }, Modifier.clickable { makeLabel = !makeLabel },
                trailingContent = { Switch(makeLabel, { makeLabel = it }, Modifier.testTag("makeLabel")) },
            )
        }
        LaunchedEffect(Unit) { focus.requestFocus() }
    }
    if (pickingParent) PlacePicker(parent, { pickingParent = false }, "Inside", canCreate = false) { parent = it }
}

@Composable
fun RenameDialog(current: String, onClose: () -> Unit, onSave: (String) -> Unit) {
    var name by remember { mutableStateOf(TextFieldValue(current, TextRange(current.length))) }
    val focus = remember { FocusRequester() }
    fun save() { if (name.text.isNotBlank()) { onSave(name.text); onClose() } }
    AlertDialog(
        onClose, title = { Text("Rename container") },
        confirmButton = { TextButton(::save, enabled = name.text.isNotBlank()) { Text("Save") } },
        dismissButton = { TextButton(onClose) { Text("Cancel") } },
        text = {
            Column {
                OutlinedTextField(
                    name, { name = it }, Modifier.fillMaxWidth().focusRequester(focus).testTag("renameField"),
                    label = { Text("Name") }, singleLine = true,
                    keyboardOptions = KeyboardOptions(KeyboardCapitalization.Sentences, imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { save() }),
                )
                Text("Printed QR labels keep working, but show the old name.", Modifier.padding(top = 8.dp))
            }
            LaunchedEffect(Unit) { focus.requestFocus() }
        },
    )
}
