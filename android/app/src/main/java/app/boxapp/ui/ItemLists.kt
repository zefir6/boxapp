package app.boxapp.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.DriveFileMove
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.AddAPhoto
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.FilterList
import androidx.compose.material.icons.rounded.Inventory2
import androidx.compose.material.icons.rounded.QrCode2
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.InputChip
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.boxapp.backend.InventoryBackend
import app.boxapp.core.ItemFilter
import app.boxapp.core.ItemOrder
import app.boxapp.core.Place
import app.boxapp.core.RemoteItem
import app.boxapp.core.RemoteItemDetail
import app.boxapp.core.isCancelled
import app.boxapp.core.text
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Server items matching a filter, loaded page by page. */
@Stable
class ItemPager(val filter: ItemFilter) {
    var items by mutableStateOf(emptyList<RemoteItem>()); private set
    var hasMore by mutableStateOf(true); private set
    var error by mutableStateOf<String?>(null)
    var page by mutableIntStateOf(0); private set

    suspend fun loadNext(backend: InventoryBackend) {
        try {
            if (filter.query.isNotEmpty() && page == 0) delay(300) // wait until typing pauses
            val result = backend.items(filter, page + 1)
            items = (items + result.items).distinctBy { it.id }
            hasMore = result.items.isNotEmpty() && items.size < result.total
            page++
        } catch (error: Exception) { if (error.isCancelled) throw error else this.error = error.text }
    }
}

fun LazyListScope.itemRows(pager: ItemPager, open: (RemoteItem) -> Unit) {
    items(pager.items, key = { it.id }) { item ->
        ListRow(
            { Text(item.title) }, Modifier.clickable { open(item) },
            leadingContent = { RemotePhoto(item.id, item.imageID, 56.dp) },
            supportingContent = item.placeName?.takeIf { pager.filter.placeID == null }?.let { { Text(it) } },
        )
    }
    item {
        val backend = LocalStore.current.settings.backend
        val error = pager.error
        Box(Modifier.fillMaxWidth().padding(16.dp), Alignment.Center) {
            when {
                error != null -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(error, color = warning)
                    TextButton({ pager.error = null }) { Text("Try again") }
                }
                pager.hasMore -> {
                    CircularProgressIndicator()
                    LaunchedEffect(pager, pager.page) { if (backend != null) pager.loadNext(backend) }
                }
                pager.items.isEmpty() -> Text("No items")
            }
        }
    }
}

/** What the Items tab shows; outlives the tab. */
class ItemsState {
    var search by mutableStateOf("")
    var tagID by mutableStateOf<String?>(null)
    var opened by mutableStateOf<RemoteItem?>(null)
    var refresh by mutableIntStateOf(0)
    private var pager: Pair<Any, ItemPager>? = null
    var list = LazyListState(); private set

    /** The same pager, scrolled to the same spot, until something about the list changes. */
    fun pager(filter: ItemFilter, uploads: Int): ItemPager {
        val key = listOf(filter, uploads, refresh)
        pager?.let { (known, pager) -> if (known == key) return pager }
        list = LazyListState()
        return ItemPager(filter).also { pager = key to it }
    }
}

/** Every item on the server in one list, whatever container it is in. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ItemsScreen(state: ItemsState) {
    state.opened?.let { return ItemDetailScreen(it) { state.opened = null } }
    val store = LocalStore.current
    var order by rememberEnum("itemOrder", ItemOrder.Newest)
    var menu by remember { mutableStateOf(false) }
    val tag = store.state.tags.firstOrNull { it.id == state.tagID } // null also when it was deleted on the server
    val pager = state.pager(ItemFilter(state.search.trim(), tagID = tag?.id, order = order), store.uploadedCount)

    Scaffold(topBar = {
        TopAppBar({ Text("Items") }, actions = {
            IconButton({ menu = true }, Modifier.testTag("itemOptions")) { Icon(Icons.Rounded.FilterList, "Sort and filter") }
            DropdownMenu(menu, { menu = false }) {
                for (choice in ItemOrder.entries) Choice(choice.title, order == choice) { order = choice; menu = false }
                HorizontalDivider()
                Choice("All categories", tag == null) { state.tagID = null; menu = false }
                for (choice in store.state.tags) Choice(choice.name, choice == tag) { state.tagID = choice.id; menu = false }
            }
        })
    }) { padding ->
        Column(Modifier.padding(padding)) {
            SearchField(state.search, "Search items") { state.search = it }
            if (tag != null) InputChip(true, { state.tagID = null }, { Text("${tag.name}  ✕") }, Modifier.padding(horizontal = 16.dp).testTag("clearCategory"))
            Refreshable(afterwards = { state.refresh++ }) {
                LazyColumn(Modifier.fillMaxSize().testTag("itemList"), state.list) { itemRows(pager) { state.opened = it } }
            }
        }
    }
}

@Composable
private fun Choice(title: String, selected: Boolean, onClick: () -> Unit) =
    DropdownMenuItem({ Text(title) }, onClick, leadingIcon = { RadioButton(selected, null) })

/** One level of the Browse tab. */
class BrowsePage(val placeID: String?, val item: RemoteItem? = null) {
    val list = LazyListState()
    var pager by mutableStateOf(ItemPager(ItemFilter(placeID = placeID)))
    /** The store's count of changes this list was loaded at. */
    var uploads = -1
}

class BrowseState {
    val pages = mutableStateListOf(BrowsePage(null))

    fun open(placeID: String) {
        pages.clear()
        pages += listOf(BrowsePage(null), BrowsePage(placeID))
    }
}

/** What is already on the server, container by container. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BrowseScreen(state: BrowseState, startCapture: () -> Unit) {
    val store = LocalStore.current
    val page = state.pages.last()
    fun back() { state.pages.removeAt(state.pages.lastIndex) }
    if (page.item != null) return ItemDetailScreen(page.item, ::back)
    BackHandler(state.pages.size > 1, ::back)

    val place = store.place(page.placeID)
    var creating by remember { mutableStateOf(false) }
    var showLabels by remember { mutableStateOf(false) }
    var renaming by remember { mutableStateOf<Place?>(null) }
    var moving by remember { mutableStateOf<Place?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val delete: ((Place) -> Unit)? = if (store.editableBackend == null) null else { target ->
        scope.launch { try { store.deletePlace(target.id) } catch (error: Exception) { if (error.isCancelled) throw error else problem = error.text } }
    }
    LaunchedEffect(store.uploadedCount) { // its items may have changed
        if (page.uploads != store.uploadedCount) page.pager = ItemPager(ItemFilter(placeID = place?.id))
        page.uploads = store.uploadedCount
    }
    Scaffold(topBar = {
        TopAppBar(
            { Text(place?.name ?: "Browse", maxLines = 1, overflow = TextOverflow.Ellipsis) },
            navigationIcon = { if (state.pages.size > 1) IconButton(::back) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Back") } },
            actions = {
                if (place != null) IconButton({ renaming = place }) { Icon(Icons.Rounded.Edit, "Rename") }
                IconButton({ showLabels = true }) { Icon(Icons.Rounded.QrCode2, if (page.placeID == null) "QR labels" else "QR label") }
                if (place != null) IconButton({ store.selectPlace(place.id); startCapture() }) { Icon(Icons.Rounded.AddAPhoto, "Add items here") }
            },
        )
    }) { padding ->
        Refreshable(Modifier.padding(padding), { page.pager = ItemPager(ItemFilter(placeID = place?.id)) }) {
            LazyColumn(Modifier.fillMaxSize(), page.list) {
                if (place != null) item {
                    ListRow(
                        { Text("Inside") }, Modifier.clickable { moving = place }.testTag("movePlace"),
                        supportingContent = { Text(place.parentID?.let(store::path) ?: "Top level") },
                        trailingContent = { Icon(Icons.AutoMirrored.Rounded.DriveFileMove, "Move") },
                    )
                }
                if (page.placeID != null) item { SectionTitle("Containers") }
                items(store.children(page.placeID), key = { it.id }) {
                    ContainerRow(it, { state.pages += BrowsePage(it.id) }, { moving = it }, { renaming = it }, delete)
                }
                item { ListRow({ Text("New container") }, Modifier.clickable { creating = true }, leadingContent = { Icon(Icons.Rounded.Add, null) }) }
                if (place != null && !place.isLocal) {
                    item { SectionTitle("Items") }
                    itemRows(page.pager) { state.pages += BrowsePage(null, it) }
                }
            }
        }
    }
    problem?.let { text -> AlertDialog({ problem = null }, { TextButton({ problem = null }) { Text("OK") } }, title = { Text("Could not delete") }, text = { Text(text) }) }
    if (creating) NewPlaceScreen("", place?.id, { creating = false })
    renaming?.let { target -> RenameDialog(target.name, { renaming = null }) { store.renamePlace(target.id, it) } }
    moving?.let { target ->
        PlacePicker(
            target.parentID, { moving = null }, "Move “${target.name}” into", excluding = target.id,
            onTopLevel = { store.movePlace(target.id, null) },
        ) { store.movePlace(target.id, it) }
    }
    if (showLabels) page.placeID.let { if (it == null) LabelSelectionScreen { showLabels = false } else LabelsScreen(listOf(it)) { showLabels = false } }
}

/** Opens on tap; a long press offers to move or rename. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ContainerRow(place: Place, open: () -> Unit, move: () -> Unit, rename: () -> Unit, delete: ((Place) -> Unit)?) = Box {
    var menu by remember { mutableStateOf(false) }
    ListRow(
        { Text(place.name) }, Modifier.combinedClickable(onLongClickLabel = "Move or rename", onLongClick = { menu = true }, onClick = open),
        leadingContent = { Icon(Icons.Rounded.Inventory2, null) },
    )
    DropdownMenu(menu, { menu = false }) {
        DropdownMenuItem({ Text("Move") }, { menu = false; move() }, leadingIcon = { Icon(Icons.AutoMirrored.Rounded.DriveFileMove, null) })
        DropdownMenuItem({ Text("Rename") }, { menu = false; rename() }, leadingIcon = { Icon(Icons.Rounded.Edit, null) })
        if (delete != null) DropdownMenuItem({ Text("Delete") }, { menu = false; delete(place) }, leadingIcon = { Icon(Icons.Rounded.Delete, null) })
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ItemDetailScreen(item: RemoteItem, onBack: () -> Unit) {
    val store = LocalStore.current
    val settings = store.settings
    val backend = settings.backend
    val scope = rememberCoroutineScope()
    var editing by remember { mutableStateOf(false) }
    var confirmingDelete by remember { mutableStateOf(false) }
    var detail by remember(item) { mutableStateOf<RemoteItemDetail?>(null) }
    var error by remember(item) { mutableStateOf<String?>(null) }
    BackHandler(onBack = onBack)
    LaunchedEffect(item, store.uploadedCount) {
        try { detail = backend?.itemDetail(item.id) } catch (failure: Exception) { if (failure.isCancelled) throw failure else error = failure.text }
    }
    Scaffold(topBar = {
        TopAppBar(
            { Text((detail?.item ?: item).name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
            navigationIcon = { IconButton(onBack) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Back") } },
            actions = {
                if (store.editableBackend != null && detail != null) {
                    IconButton({ editing = true }) { Icon(Icons.Rounded.Edit, "Edit") }
                    IconButton({ confirmingDelete = true }) { Icon(Icons.Rounded.Delete, "Delete") }
                }
            },
        )
    }) { padding ->
        val shown = detail?.item ?: item
        LazyColumn(Modifier.padding(padding).fillMaxSize()) {
            item {
                LazyRow(Modifier.padding(16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(detail?.photoIDs.orEmpty()) { RemotePhoto(item.id, it, 240.dp) }
                }
            }
            val rows = listOf(
                "Description" to shown.description, "Quantity" to "${shown.quantity}", "Container" to (shown.placeName ?: ""),
                "Categories" to shown.tagNames.joinToString(), "Manufacturer" to (detail?.manufacturer ?: ""), "Model" to (detail?.modelNumber ?: ""),
            )
            items(rows.filter { it.second.isNotEmpty() }) { (title, value) -> ListRow({ Text(value) }, overlineContent = { Text(title) }) }
            error?.let { item { Text(it, Modifier.padding(16.dp), color = warning) } }
            backend?.itemURL(item.id)?.let { url ->
                item {
                    val links = LocalUriHandler.current
                    Button({ links.openUri(url) }, Modifier.padding(16.dp)) {
                        Text("Edit in ${settings.backendKind.title}")
                    }
                }
            }
        }
    }
    if (editing) detail?.let { ItemEditor(it) { editing = false } }
    if (confirmingDelete) AlertDialog(
        { confirmingDelete = false }, title = { Text("Delete “${(detail?.item ?: item).name}” and its photos?") },
        dismissButton = { TextButton({ confirmingDelete = false }) { Text("Cancel") } },
        confirmButton = {
            TextButton({
                confirmingDelete = false
                scope.launch { try { store.deleteItem(item.id); onBack() } catch (failure: Exception) { if (failure.isCancelled) throw failure else error = failure.text } }
            }) { Text("Delete item") }
        },
    )
}
