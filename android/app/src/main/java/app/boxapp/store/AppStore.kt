package app.boxapp.store

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.boxapp.ai.ItemRecognizer
import app.boxapp.ai.RecognitionContext
import app.boxapp.ai.Suggestion
import app.boxapp.ai.phoneLanguage
import app.boxapp.backend.EditableBackend
import app.boxapp.backend.InventoryBackend
import app.boxapp.backend.LocalBackend
import app.boxapp.core.AppError
import app.boxapp.core.Draft
import app.boxapp.core.Draft.Phase
import app.boxapp.core.HttpError
import app.boxapp.core.LenientJson
import app.boxapp.core.NewItem
import app.boxapp.core.Place
import app.boxapp.core.PlaceLabel
import app.boxapp.core.Tag
import app.boxapp.core.clipped
import app.boxapp.core.isAccessDenied
import app.boxapp.core.isCancelled
import app.boxapp.core.isConnectivity
import app.boxapp.core.matches
import app.boxapp.core.text
import java.io.File
import java.util.UUID
import kotlin.math.max
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

/**
 * App state: the place tree, drafts and their journey photo -> AI -> review -> server. Everything is persisted, so capturing
 * works offline and survives restarts. Use it on one thread only, the one `scope` runs on. Mirrors AppStore.swift.
 */
class AppStore(
    val settings: AppSettings,
    directory: File,
    private val scope: CoroutineScope,
    val photos: PhotoStore = PhotoStore(File(directory, "photos")),
) {
    @Serializable
    data class State(
        val places: List<Place> = emptyList(),
        val pendingPlaces: List<Place> = emptyList(),
        /** New names by server id, not yet sent. */
        val renames: Map<String, String> = emptyMap(),
        /** New parents by server id, not yet sent; empty for the top level. */
        val moves: Map<String, String> = emptyMap(),
        /** Current ids of containers that were moved from this phone to a server, by their old id. */
        val links: Map<String, String> = emptyMap(),
        val tags: List<Tag> = emptyList(),
        val drafts: List<Draft> = emptyList(),
        val captured: List<String> = emptyList(),
        val currentPlaceID: String? = null,
        val recentPlaceIDs: List<String> = emptyList(),
        val createdItemIDs: List<String> = emptyList(),
        /** Milliseconds since 1970. */
        val lastSync: Long? = null,
    ) {
        /** Shows names and places the server does not know yet. */
        fun withEdits() = copy(places = places.map {
            it.copy(name = renames[it.id] ?: it.name, parentID = if (it.id in moves) moves[it.id]!!.ifEmpty { null } else it.parentID)
        })

        /** The container and everything it is in, from the inside out. */
        fun chain(id: String?): Set<String> {
            val result = LinkedHashSet<String>()
            var next = id
            while (next != null && result.add(next)) next = (places + pendingPlaces).firstOrNull { it.id == next }?.parentID
            return result
        }
    }

    private var current by mutableStateOf(State())
    var state: State
        get() = current
        private set(value) { current = value; persist() }
    var isSyncing by mutableStateOf(false); private set
    var uploadingID by mutableStateOf<String?>(null); private set
    var syncError by mutableStateOf<String?>(null); private set
    /** Grows with every finished upload or rename, so lists of server items know when to reload. */
    var uploadedCount by mutableIntStateOf(0); private set

    private val stateFile = File(directory, "state.json")
    private var syncRequested = false
    private val recognizing = HashSet<String>()
    /** Local container ids replaced by server ids in this session, for views still holding the old one. */
    private val resolvedIDs = HashMap<String, String>()

    init {
        directory.mkdirs()
        val saved = runCatching { if (stateFile.exists()) LenientJson.decodeFromString<State>(stateFile.readText()) else State() }.getOrNull()
        if (saved != null) {
            current = saved
            photos.deleteAll(except = usedPhotos)
        } else {
            // Keep an unreadable file (and its photos) instead of overwriting unsaved items.
            stateFile.renameTo(File(directory, "state-${System.currentTimeMillis()}.json"))
        }
    }

    private fun persist() {
        try { stateFile.writeAtomically(LenientJson.encodeToString(current).encodeToByteArray()) } catch (error: Exception) {
            syncError = "Could not save on this phone: ${error.message}"
        }
    }

    /** Call when the app comes to the foreground or the network returns. */
    fun resume() {
        recognizeWaiting()
        scope.launch { sync() }
    }

    /** Something could go on without the user, given a connection. */
    val hasWaitingWork get() = state.pendingPlaces.isNotEmpty() || state.renames.isNotEmpty() || state.moves.isNotEmpty() || state.drafts.any { it.phase == Phase.Recognizing || it.phase == Phase.Queued }
    val isBusy get() = isSyncing || recognizing.isNotEmpty()

    // Places

    val places get() = state.places + state.pendingPlaces

    fun resolve(id: String) = resolvedIDs[id] ?: id

    fun place(id: String?): Place? = id?.let(::resolve)?.let { wanted -> places.firstOrNull { it.id == wanted } }

    val currentPlace get() = place(state.currentPlaceID)

    fun children(of: String?): List<Place> {
        val parent = of?.let(::resolve)
        return places.filter { it.parentID == parent }.sortedWith(compareBy(NaturalOrder) { it.name })
    }

    /** "Garage › Shelf › Box 3" */
    fun path(id: String?): String {
        val names = ArrayDeque<String>()
        val seen = HashSet<String>()
        var next = place(id)
        while (next != null && seen.add(next.id)) {
            names.addFirst(next.name)
            next = place(next.parentID)
        }
        return names.joinToString(" › ")
    }

    /** All places depth first, for an indented list. */
    val placeTree: List<Pair<Place, Int>> get() = buildList {
        fun walk(parent: String?, depth: Int) {
            for (place in children(parent)) {
                add(place to depth)
                if (depth < 20) walk(place.id, depth + 1)
            }
        }
        walk(null, 0)
    }

    val recentPlaces get() = state.recentPlaceIDs.mapNotNull(::place)

    fun selectPlace(id: String?) {
        state = state.copy(currentPlaceID = id, recentPlaceIDs = if (id != null) recent(id) else state.recentPlaceIDs)
    }

    private fun recent(id: String) = (listOf(id) + state.recentPlaceIDs.filter { it != id }).take(4)

    /** Available immediately, even offline; the server learns about it on the next sync. */
    fun createPlace(name: String, parentID: String?): Place {
        val place = Place(Place.LOCAL_PREFIX + UUID.randomUUID(), name.trim().clipped(255), parentID?.let(::resolve))
        state = state.copy(pendingPlaces = state.pendingPlaces + place)
        scope.launch { sync() }
        return place
    }

    /** Visible immediately, even offline; the server learns about it on the next sync. */
    fun renamePlace(id: String, to: String) {
        val name = to.trim().clipped(255)
        val place = place(id)?.takeIf { name.isNotEmpty() && it.name != name } ?: return
        state = if (place.isLocal) state.copy(pendingPlaces = state.pendingPlaces.map { if (it.id == place.id) it.copy(name = name) else it })
        else state.copy(renames = state.renames + (place.id to name)).withEdits()
        scope.launch { sync() }
    }

    /** True for the container itself and everything it is in, directly or not. */
    fun isInside(id: String?, container: String?) = container != null && resolve(container) in state.chain(id?.let(::resolve))

    /** Moves a container with its contents, like [renamePlace]. Null means the top level. */
    fun movePlace(id: String, to: String?) {
        val parent = to?.let(::resolve)
        val place = place(id) ?: return
        if (place.parentID == parent || parent != null && place(parent) == null || isInside(parent, place.id)) return
        state = if (place.isLocal) state.copy(pendingPlaces = state.pendingPlaces.map { if (it.id == place.id) it.copy(parentID = parent) else it })
        else state.copy(moves = state.moves + (place.id to (parent ?: ""))).withEdits()
        scope.launch { sync() }
    }

    /** Null until the container is on the server, because its QR code points there. */
    fun label(id: String): PlaceLabel? {
        val place = place(id)?.takeIf { !it.isLocal } ?: return null
        return settings.backend?.placeURL(place.id)?.let { PlaceLabel(place.name, path(place.parentID), it) }
    }

    // Capturing

    /** Keeps a photo for the current item, or makes it an item right away if the user chose one photo per item. */
    suspend fun addCaptured(data: ByteArray, multiple: Boolean = false) {
        val name = photos.add(data)
        if (settings.onePhotoPerItem) addDraft(listOf(name), multiple) else state = state.copy(captured = state.captured + name)
    }

    fun removeCaptured(name: String) {
        state = state.copy(captured = state.captured - name)
        photos.delete(name)
    }

    /** Turns the captured photos into a draft. The camera is free again right away. */
    fun finishCapture(multiple: Boolean): String? = if (state.captured.isEmpty()) null else addDraft(state.captured, multiple)

    /** An item without a photo, for the user to fill in. */
    fun addBlankDraft() = addDraft(emptyList(), false)

    /** Drops blank items the user opened but did not fill in. */
    fun discardBlankDrafts() = state.drafts.filter { it.phase == Phase.Review && it.isBlank }.forEach { delete(it.id) }

    /** Puts a new item into the inbox and hands it to the AI, unless the user wants to start that themselves. */
    private fun addDraft(photos: List<String>, multiple: Boolean): String {
        val draft = Draft(
            photos = photos, placeID = state.currentPlaceID, multiple = multiple,
            phase = if (photos.isEmpty() || settings.recognizer == null || !settings.autoRecognize) Phase.Review else Phase.Recognizing,
        )
        state = state.copy(captured = state.captured - photos.toSet(), drafts = state.drafts + draft)
        recognizeWaiting()
        return draft.id
    }

    // Drafts

    fun draft(id: String) = state.drafts.firstOrNull { it.id == id }

    fun update(id: String, change: (Draft) -> Draft) {
        val old = draft(id) ?: return
        val new = change(old)
        if (new != old) state = state.copy(drafts = state.drafts.map { if (it.id == id) new else it })
    }

    val readyDrafts get() = state.drafts.filter { it.phase == Phase.Review && it.canSave }

    fun save(ids: List<String>) {
        for (id in ids) {
            val draft = draft(id)?.takeIf { it.canSave && id != uploadingID } ?: continue
            draft.placeID?.let { state = state.copy(recentPlaceIDs = recent(it)) }
            update(id) { it.copy(phase = Phase.Queued, message = null) }
        }
        scope.launch { sync() }
    }

    fun delete(id: String) {
        val draft = draft(id)?.takeIf { id != uploadingID } ?: return
        state = state.copy(drafts = state.drafts - draft)
        releasePhotos(draft.photos)
    }

    private val usedPhotos get() = (state.drafts.flatMap { it.photos } + state.captured).toSet()

    /** Drafts split from one photo share files, so delete only what nobody uses any more. */
    private fun releasePhotos(names: List<String>) = (names - usedPhotos).forEach(photos::delete)

    // AI

    /** Items the AI could still name: never sent, or it failed. */
    val unrecognizedDrafts get() =
        if (settings.recognizer == null) emptyList() else state.drafts.filter { it.phase == Phase.Review && it.name.isBlank() && it.photos.isNotEmpty() }

    fun recognize(ids: List<String>) {
        for (id in ids) update(id) { it.copy(phase = Phase.Recognizing, message = null) }
        recognizeWaiting()
    }

    /** Starts recognition for waiting drafts, a few at a time. */
    private fun recognizeWaiting() {
        val recognizer = settings.recognizer
        for (draft in state.drafts.filter { it.phase == Phase.Recognizing && it.id !in recognizing }) {
            if (recognizer == null) update(draft.id) { it.copy(phase = Phase.Review, message = null) }
            else if (recognizing.size < 3) {
                recognizing += draft.id
                scope.launch { recognize(draft, recognizer) }
            }
        }
    }

    private suspend fun recognize(draft: Draft, recognizer: ItemRecognizer) {
        try {
            val context = RecognitionContext(state.tags.map { it.name }, draft.multiple, settings.aiLanguage.trim().ifEmpty { phoneLanguage() })
            apply(recognizer.recognize(photos.loadForAI(draft.photos), context), draft.id)
        } catch (error: Exception) {
            recognizing -= draft.id
            if (error.isCancelled) throw error
            if (draft(draft.id)?.phase != Phase.Recognizing) return recognizeWaiting()
            // Stay in line while offline; resume() tries again.
            if (error.isConnectivity) return update(draft.id) { it.copy(message = "Waiting for connection") }
            update(draft.id) { it.copy(phase = Phase.Review, message = "AI: ${error.text}") }
        }
        recognizing -= draft.id
        recognizeWaiting()
    }

    private fun apply(suggestions: List<Suggestion>, id: String) {
        // The user may have deleted or saved the draft in the meantime; their version wins.
        val original = draft(id)?.takeIf { it.phase == Phase.Recognizing } ?: return
        if (suggestions.isEmpty()) {
            return update(id) { it.copy(phase = Phase.Review, message = "The AI did not recognise anything") }
        }
        val filled = (if (original.multiple) suggestions else suggestions.take(1)).mapIndexed { index, suggestion ->
            fill(if (index == 0) original else original.copy(id = UUID.randomUUID().toString()), suggestion)
        }
        state = state.copy(drafts = state.drafts.flatMap { if (it.id == id) filled else listOf(it) })
        if (settings.autoSave) save(filled.map { it.id })
    }

    /** Fills only what the user has not typed already. */
    private fun fill(draft: Draft, from: Suggestion): Draft {
        val known = state.tags.map { it.name }
        val new = from.newTag?.trim()?.ifEmpty { null }
        val existing = known.firstOrNull { new != null && it.matches(new) }
        val tags = draft.tags.ifEmpty { known.filter { tag -> from.tags.any(tag::matches) } }
        return draft.copy(
            name = draft.name.ifBlank { from.name.trim().clipped(255) },
            details = draft.details.ifEmpty { from.description.trim().clipped(1000) },
            manufacturer = draft.manufacturer.ifEmpty { from.manufacturer.trim() },
            modelNumber = draft.modelNumber.ifEmpty { from.modelNumber.trim() },
            quantity = if (draft.quantity == 1) max(1, from.quantity) else draft.quantity,
            tags = if (existing != null && existing !in tags) tags + existing else tags,
            suggestedTag = if (existing == null && new != null) new else draft.suggestedTag,
            phase = Phase.Review, message = null,
        )
    }

    // Sync

    /** Stores everything on this phone from now on. What is on the server stays there. */
    fun useThisPhone() {
        settings.setLocal()
        connectionChanged()
    }

    /**
     * Switches to a Homebox server. With `movingLibrary`, everything kept on this phone goes there through the inbox, so it
     * survives a lost connection like any other upload.
     */
    suspend fun useHomebox(url: String, token: String, movingLibrary: Boolean) {
        val moved = if (movingLibrary) settings.library.contents().also { settings.library.copyPhotos(it, photos.directory) } else null
        while (isSyncing) delay(50)
        settings.setConnection(url, token)
        connectionChanged(moved)
        if (moved != null) settings.library.remove(moved)
    }

    /** Forgets cached server data after switching servers. Drafts and containers that were not sent yet stay. */
    fun connectionChanged(adding: LocalBackend.Contents? = null) {
        val library = adding ?: LocalBackend.Contents()
        // Printed labels keep pointing at the ids the containers had on this phone.
        val links = library.places.associate { it.id to Place.LOCAL_PREFIX + it.id }
        val pending = state.pendingPlaces + library.places.map { it.copy(id = links.getValue(it.id), name = state.renames[it.id] ?: it.name) }
        val kept = pending.map { it.id }.toSet()
        fun keep(id: String?) = (links[id] ?: id)?.takeIf { it in kept }
        val drafts = state.drafts.map {
            it.copy(
                placeID = keep(it.placeID), remoteID = null, createAttemptedAt = null,
                phase = if (it.phase == Phase.Queued || it.phase == Phase.Failed) Phase.Review else it.phase,
            )
        }
        val moved = library.items.map { item ->
            Draft(
                photos = item.photos.filter { photos.file(it).exists() }, placeID = links[item.placeID], name = item.name, details = item.description,
                quantity = item.quantity, manufacturer = item.manufacturer, modelNumber = item.modelNumber, tags = library.tagNames(item), phase = Phase.Queued,
            )
        }
        state = State(
            pendingPlaces = pending.map { it.copy(parentID = keep(it.parentID)) }, links = links, captured = state.captured, drafts = drafts + moved,
            currentPlaceID = keep(state.currentPlaceID), recentPlaceIDs = state.recentPlaceIDs.mapNotNull(::keep),
        )
        syncError = null
        resume()
    }

    // Changing stored items

    /** Null when items are changed elsewhere, such as on Homebox's web page. */
    val editableBackend get() = settings.backend as? EditableBackend

    suspend fun updateItem(id: String, draft: Draft) {
        val backend = editableBackend
        val place = place(draft.placeID)
        if (backend == null || place == null) throw AppError("Choose a container")
        backend.updateItem(id, NewItem(
            draft.name.trim(), draft.details.trim(), draft.quantity, place.id, tagIDs(draft.tags, backend), draft.manufacturer.trim(), draft.modelNumber.trim(),
        ))
        uploadedCount++
    }

    suspend fun deleteItem(id: String) {
        editableBackend?.deleteItem(id)
        uploadedCount++
    }

    /** Refused if anything is in it. */
    suspend fun deletePlace(id: String) {
        editableBackend?.deletePlace(place(id)?.id ?: return)
        sync()
    }

    /** The container a label made on this phone belongs to, also after it was moved to a server. */
    fun placeForLink(link: String): Place? {
        val id = link.substringAfter("boxapp://container/", "").ifEmpty { return null }
        return place(state.links[id] ?: id)
    }

    /** Runs a sync, or joins the line if one is running. Leaving the screen that asked for it does not interrupt it. */
    suspend fun sync() = scope.launch { runSync() }.join()

    /** Two-way: fetch places and tags, create new containers, upload saved drafts, move and rename containers. Requests made meanwhile trigger another round. */
    private suspend fun runSync() {
        syncRequested = true
        if (isSyncing) return
        isSyncing = true
        try {
            while (syncRequested) {
                syncRequested = false
                val backend = settings.backend ?: return
                try {
                    pull(backend)
                    pushPlaces(backend)
                    pushDrafts(backend)
                    pushEdits(backend)
                    state = state.copy(lastSync = System.currentTimeMillis())
                    syncError = null
                } catch (error: Exception) {
                    if (error.isCancelled) throw error
                    syncError = if (error.isConnectivity) "Server not reachable. Items are kept here and sent later." else error.text
                    // A round requested by a user action during this one would fail the same way.
                    if (error.isConnectivity || error.isAccessDenied) return
                }
            }
        } finally { isSyncing = false }
    }

    private suspend fun pull(backend: InventoryBackend) {
        val (places, tags) = coroutineScope {
            val places = async { backend.places() }
            val tags = async { backend.tags() }
            places.await() to tags.await()
        }
        val known = (places + state.pendingPlaces).map { it.id }.toSet()
        state = state.copy(
            places = places,
            tags = tags.sortedWith(compareBy(NaturalOrder) { it.name }),
            currentPlaceID = state.currentPlaceID?.takeIf { it in known },
            recentPlaceIDs = state.recentPlaceIDs.filter { it in known },
        ).withEdits()
    }

    private suspend fun pushPlaces(backend: InventoryBackend) {
        while (true) {
            // Outer containers first; the order can change when they are moved before being sent.
            val waiting = state.pendingPlaces.map { it.id }.toSet()
            val pending = state.pendingPlaces.firstOrNull { it.parentID !in waiting } ?: state.pendingPlaces.firstOrNull() ?: return
            val parent = pending.parentID?.let(::resolve)
            // Same name in the same spot: an earlier attempt got through, or it already existed.
            val existing = state.places.firstOrNull { it.parentID == parent && it.name == pending.name }
            val created = existing ?: try {
                // Its own parent could not be created earlier.
                if (parent?.startsWith(Place.LOCAL_PREFIX) == true) throw HttpError(404, "Parent container is missing")
                backend.createPlace(pending.name, parent)
            } catch (error: HttpError) {
                if (error.status !in setOf(400, 404, 422)) throw error
                // The parent vanished or the name was refused; don't block everything behind it.
                state = state.copy(
                    pendingPlaces = state.pendingPlaces.filter { it.id != pending.id }, moves = state.moves.filterValues { it != pending.id },
                )
                pull(backend) // containers that were to go inside return to where they are
                throw AppError("Could not create container “${pending.name}”: ${error.text}")
            }
            resolvedIDs[pending.id] = created.id
            fun fix(id: String?) = if (id == pending.id) created.id else id
            // Renamed or moved while the server was creating it.
            val latest = state.pendingPlaces.firstOrNull { it.id == pending.id } ?: pending
            state = state.copy(
                renames = if (latest.name != pending.name) state.renames + (created.id to latest.name) else state.renames,
                moves = state.moves.mapValues { if (it.value == pending.id) created.id else it.value } +
                    if (latest.parentID != pending.parentID) mapOf(created.id to (latest.parentID ?: "")) else emptyMap(),
                links = state.links.mapValues { if (it.value == pending.id) created.id else it.value },
                places = if (existing == null) state.places + created else state.places,
                pendingPlaces = state.pendingPlaces.filter { it.id != pending.id }.map { it.copy(parentID = fix(it.parentID)) },
                drafts = state.drafts.map { it.copy(placeID = fix(it.placeID)) },
                currentPlaceID = fix(state.currentPlaceID),
                recentPlaceIDs = state.recentPlaceIDs.mapNotNull(::fix),
            ).withEdits()
        }
    }

    /** Sends moves and renames. One that is refused does not hold up the others. */
    private suspend fun pushEdits(backend: InventoryBackend) {
        var refusal: AppError? = null
        suspend fun send(what: String, request: suspend () -> Unit) = try { request(); true } catch (error: Exception) {
            if (error.isConnectivity || error.isAccessDenied || error.isCancelled) throw error
            refusal = AppError("Could not $what: ${error.text}")
            false
        }
        while (true) {
            // Outermost first: then everything above the destination is already in its final place, so no step can form a loop.
            val (id, parent) = state.moves.entries.minByOrNull { state.chain(it.key).size } ?: break
            val sent = send("move container “${place(id)?.name ?: ""}”") {
                if (parent.startsWith(Place.LOCAL_PREFIX)) throw AppError("The other container could not be created")
                backend.movePlace(id, parent.ifEmpty { null })
            }
            // Keep a newer choice made meanwhile; it is sent next.
            if (state.moves[id] == parent) state = state.copy(moves = state.moves - id)
            if (!sent) pull(backend) // back to where the server has it
        }
        while (true) {
            val (id, name) = state.renames.entries.firstOrNull() ?: break
            val sent = send("rename container to “$name”") { backend.renamePlace(id, name) }
            if (state.renames[id] == name) state = state.copy(renames = state.renames - id)
            if (sent) uploadedCount++ else pull(backend)
        }
        refusal?.let { throw it }
    }

    private suspend fun pushDrafts(backend: InventoryBackend) {
        for (id in state.drafts.filter { it.phase == Phase.Queued }.map { it.id }) {
            if (draft(id)?.phase != Phase.Queued) continue
            uploadingID = id
            try {
                upload(id, backend)
                val done = draft(id) ?: continue
                state = state.copy(drafts = state.drafts - done)
                releasePhotos(done.photos)
                uploadedCount++
            } catch (error: Exception) {
                if (error.isConnectivity || error.isAccessDenied || error.isCancelled) throw error
                val gone = error is HttpError && error.status == 404
                update(id) { it.copy(phase = Phase.Failed, message = error.text, remoteID = if (gone) null else it.remoteID) }
            } finally { uploadingID = null }
        }
    }

    private suspend fun upload(id: String, backend: InventoryBackend) {
        val draft = draft(id) ?: return
        val placeID = draft.placeID?.takeIf { wanted -> state.places.any { it.id == wanted } }
            ?: throw AppError("The container no longer exists. Pick another one.")
        val stored = draft.remoteID?.let { backend.photoNames(it) }.orEmpty()
        val itemID = draft.remoteID ?: createItem(draft, placeID, backend)
        draft.photos.forEachIndexed { index, photo ->
            if (photo !in stored) backend.uploadPhoto(photos.load(photo), photo, itemID, primary = index == 0)
        }
    }

    private suspend fun createItem(draft: Draft, placeID: String, backend: InventoryBackend): String {
        val name = draft.name.trim()
        if (draft.createAttemptedAt != null) {
            // The slack tolerates clocks that disagree; items this app knows it created are never adopted.
            backend.findItem(name, placeID, draft.createAttemptedAt - 600_000, state.createdItemIDs.toSet())?.let { return noteCreated(it, draft.id) }
        }
        val item = NewItem(
            name, draft.details.trim(), draft.quantity, placeID, tagIDs(draft.tags, backend), draft.manufacturer.trim(), draft.modelNumber.trim(),
        )
        update(draft.id) { it.copy(createAttemptedAt = System.currentTimeMillis()) }
        try { return noteCreated(backend.createItem(item), draft.id) } catch (error: HttpError) {
            if (error.status < 500) update(draft.id) { it.copy(createAttemptedAt = null) } // definitely not created
            throw error
        }
    }

    private fun noteCreated(itemID: String, id: String): String {
        update(id) { it.copy(remoteID = itemID, createAttemptedAt = null) }
        state = state.copy(createdItemIDs = (state.createdItemIDs + itemID).takeLast(200))
        return itemID
    }

    private suspend fun tagIDs(names: List<String>, backend: InventoryBackend) = names.map { name ->
        val tag = state.tags.firstOrNull { it.name.matches(name) }
            ?: backend.createTag(name.trim()).also { state = state.copy(tags = state.tags + it) }
        tag.id
    }
}

/** "Box 2" before "Box 10", ignoring case. */
object NaturalOrder : Comparator<String> {
    private val part = Regex("\\d+|\\D+")
    private val collator = java.text.Collator.getInstance()

    override fun compare(a: String, b: String): Int {
        val left = part.findAll(a).map { it.value }.toList()
        val right = part.findAll(b).map { it.value }.toList()
        for ((x, y) in left.zip(right)) {
            val result = if (x[0].isDigit() && y[0].isDigit()) x.toBigInteger().compareTo(y.toBigInteger()) else collator.compare(x, y)
            if (result != 0) return result
        }
        return left.size - right.size
    }
}
