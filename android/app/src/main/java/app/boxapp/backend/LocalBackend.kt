package app.boxapp.backend

import app.boxapp.core.AppError
import app.boxapp.core.HttpError
import app.boxapp.core.ItemFilter
import app.boxapp.core.ItemOrder
import app.boxapp.core.ItemPage
import app.boxapp.core.LenientJson
import app.boxapp.core.NewItem
import app.boxapp.core.Place
import app.boxapp.core.RemoteItem
import app.boxapp.core.RemoteItemDetail
import app.boxapp.core.Tag
import app.boxapp.store.NaturalOrder
import app.boxapp.store.writeAtomically
import java.io.File
import java.text.Normalizer
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable

/** Keeps the whole inventory on this phone, so the app works without any server. Mirrors LocalBackend.swift. */
class LocalBackend(private val directory: File) : EditableBackend {
    @Serializable
    data class Item(
        val id: String = UUID.randomUUID().toString(),
        /** Milliseconds since 1970. */
        val createdAt: Long = System.currentTimeMillis(),
        val name: String,
        val description: String,
        val quantity: Int,
        val placeID: String,
        val tagIDs: List<String>,
        val manufacturer: String,
        val modelNumber: String,
        /** File names; the first one is the main photo. */
        val photos: List<String> = emptyList(),
    )

    @Serializable
    data class Contents(val places: List<Place> = emptyList(), val tags: List<Tag> = emptyList(), val items: List<Item> = emptyList()) {
        val isEmpty get() = places.isEmpty() && items.isEmpty()
        fun place(id: String) = places.firstOrNull { it.id == id } ?: throw HttpError(404, "The container no longer exists")
        fun item(id: String) = items.firstOrNull { it.id == id } ?: throw HttpError(404, "The item no longer exists")
        fun tagNames(item: Item) = tags.filter { it.id in item.tagIDs }.map { it.name }
        fun remote(item: Item) = RemoteItem(
            item.id, item.name, item.description, item.quantity, places.firstOrNull { it.id == item.placeID }?.name, tagNames(item), item.photos.firstOrNull(),
        )
    }

    private val file = File(directory, "library.json")
    private val photoDirectory = File(directory, "photos")
    private val lock = Mutex()
    private var loaded: Contents? = null

    // Storage

    suspend fun contents(): Contents = lock.withLock { load() }

    private suspend fun load(): Contents = loaded ?: withContext(Dispatchers.IO) {
        // Never start over with an empty file: that would replace everything the user has.
        if (!file.exists()) Contents() else runCatching { LenientJson.decodeFromString<Contents>(file.readText()) }
            .getOrElse { throw AppError("The inventory on this phone could not be read") }
    }.also { loaded = it }

    private suspend fun change(edit: (Contents) -> Contents) = lock.withLock {
        val next = edit(load())
        withContext(Dispatchers.IO) {
            // Not an IOException, which would look like a lost connection.
            runCatching { directory.mkdirs(); file.writeAtomically(LenientJson.encodeToString(next).encodeToByteArray()) }
                .onFailure { throw AppError("Could not save on this phone: ${it.message}") }
        }
        loaded = next
    }

    private suspend fun changeItem(id: String, edit: (Item) -> Item) = change { contents ->
        val old = contents.item(id)
        contents.copy(items = contents.items.map { if (it === old) edit(it) else it })
    }

    private suspend fun deletePhotos(names: List<String>) = withContext(Dispatchers.IO) { names.forEach { File(photoDirectory, it).delete() } }

    // Moving out

    suspend fun copyPhotos(of: Contents, destination: File) = withContext(Dispatchers.IO) {
        for (name in of.items.flatMap { it.photos }) {
            val source = File(photoDirectory, name)
            if (source.exists()) runCatching { source.copyTo(File(destination, name), overwrite = true) }
                .onFailure { throw AppError("Could not copy a photo: ${it.message}") }
        }
    }

    /** Removes what has been moved elsewhere, but nothing added since. */
    suspend fun remove(moved: Contents) {
        val items = moved.items.map { it.id }.toSet()
        val places = moved.places.map { it.id }.toSet()
        change { contents ->
            val left = contents.items.filter { it.id !in items }
            val used = left.map { it.placeID }.toSet()
            contents.copy(items = left, places = contents.places.filter { it.id !in places || it.id in used })
        }
        deletePhotos(moved.items.flatMap { it.photos })
    }

    // InventoryBackend

    override suspend fun verify() = "this phone"

    override suspend fun places() = contents().places

    override suspend fun createPlace(name: String, parentID: String?): Place {
        val place = Place(UUID.randomUUID().toString(), name, parentID)
        change { contents -> parentID?.let(contents::place); contents.copy(places = contents.places + place) }
        return place
    }

    override suspend fun renamePlace(id: String, name: String) = change { contents ->
        val old = contents.place(id)
        contents.copy(places = contents.places.map { if (it === old) it.copy(name = name) else it })
    }

    override suspend fun movePlace(id: String, parentID: String?) = change { contents ->
        val old = contents.place(id)
        var next = parentID
        while (next != null) {
            if (next == id) throw AppError("A container cannot be put inside itself")
            next = contents.place(next).parentID
        }
        contents.copy(places = contents.places.map { if (it === old) it.copy(parentID = parentID) else it })
    }

    override suspend fun deletePlace(id: String) = change { contents ->
        val old = contents.place(id)
        if (contents.places.any { it.parentID == id } || contents.items.any { it.placeID == id }) {
            throw AppError("“${old.name}” is not empty. Move or delete what is in it first.")
        }
        contents.copy(places = contents.places - old)
    }

    override suspend fun tags() = contents().tags

    override suspend fun createTag(name: String): Tag = Tag(UUID.randomUUID().toString(), name).also { tag -> change { it.copy(tags = it.tags + tag) } }

    override suspend fun createItem(item: NewItem): String {
        val new = Item(
            name = item.name, description = item.description, quantity = item.quantity, placeID = item.placeID, tagIDs = item.tagIDs,
            manufacturer = item.manufacturer, modelNumber = item.modelNumber,
        )
        change { contents -> contents.place(item.placeID); contents.copy(items = contents.items + new) }
        return new.id
    }

    override suspend fun updateItem(id: String, item: NewItem) {
        contents().place(item.placeID)
        changeItem(id) {
            it.copy(
                name = item.name, description = item.description, quantity = item.quantity, placeID = item.placeID, tagIDs = item.tagIDs,
                manufacturer = item.manufacturer, modelNumber = item.modelNumber,
            )
        }
    }

    override suspend fun deleteItem(id: String) {
        val photos = contents().item(id).photos
        change { contents -> contents.copy(items = contents.items.filter { it.id != id }) }
        deletePhotos(photos)
    }

    override suspend fun findItem(name: String, placeID: String, createdAfter: Long, excluding: Set<String>) =
        contents().items.firstOrNull { it.name == name && it.placeID == placeID && it.createdAt > createdAfter && it.id !in excluding }?.id

    override suspend fun photoNames(itemID: String) = contents().item(itemID).photos.toSet()

    override suspend fun uploadPhoto(jpeg: ByteArray, name: String, itemID: String, primary: Boolean) {
        withContext(Dispatchers.IO) {
            runCatching { photoDirectory.mkdirs(); File(photoDirectory, name).writeAtomically(jpeg) }
                .onFailure { throw AppError("Could not save the photo: ${it.message}") }
        }
        changeItem(itemID) { it.copy(photos = if (primary) listOf(name) + it.photos else it.photos + name) }
    }

    override suspend fun items(filter: ItemFilter, page: Int): ItemPage {
        val contents = contents()
        return withContext(Dispatchers.Default) {
            val words = plain(filter.query).split(' ').filter { it.isNotEmpty() }
            val found = contents.items.filter { item ->
                (filter.placeID == null || filter.placeID == item.placeID) && (filter.tagID == null || filter.tagID in item.tagIDs) && (words.isEmpty() || run {
                    val text = plain((listOf(item.name, item.description, item.manufacturer, item.modelNumber) + contents.tagNames(item)).joinToString("\n"))
                    words.all { it in text }
                })
            }.sortedWith(if (filter.order == ItemOrder.Newest) compareByDescending { it.createdAt } else compareBy(NaturalOrder) { it.name })
            ItemPage(found.drop((page - 1) * PAGE_SIZE).take(PAGE_SIZE).map(contents::remote), found.size)
        }
    }

    override suspend fun itemDetail(id: String): RemoteItemDetail {
        val contents = contents()
        val item = contents.item(id)
        return RemoteItemDetail(contents.remote(item), item.manufacturer, item.modelNumber, item.photos, item.placeID)
    }

    override suspend fun photo(itemID: String, photoID: String): ByteArray = withContext(Dispatchers.IO) {
        runCatching { File(photoDirectory, photoID).readBytes() }.getOrElse { throw AppError("The photo is missing on this phone") }
    }

    override fun itemURL(itemID: String): String? = null
    /** Opens this app, see AppStore.placeForLink. */
    override fun placeURL(placeID: String) = "boxapp://container/$placeID"

    private companion object {
        const val PAGE_SIZE = 50
        val marks = Regex("\\p{Mn}+")
        /** Ignores case and accents, so "mlotek" finds "Młotek". */
        fun plain(text: String) = Normalizer.normalize(text.lowercase().replace('ł', 'l'), Normalizer.Form.NFD).replace(marks, "")
    }
}
