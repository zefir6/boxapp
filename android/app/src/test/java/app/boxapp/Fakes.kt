package app.boxapp

import app.boxapp.ai.PrivatemodeConnection
import app.boxapp.ai.Suggestion
import app.boxapp.backend.InventoryBackend
import app.boxapp.backend.LocalBackend
import app.boxapp.core.AppError
import app.boxapp.core.HttpError
import app.boxapp.core.ItemFilter
import app.boxapp.core.ItemPage
import app.boxapp.core.MemoryPrefs
import app.boxapp.core.NewItem
import app.boxapp.core.Place
import app.boxapp.core.RemoteItemDetail
import app.boxapp.core.Tag
import app.boxapp.store.AppSettings
import java.io.File
import java.io.IOException
import kotlinx.coroutines.yield

/** In-memory server that can fail in the ways a phone in a basement sees. */
class FakeBackend : InventoryBackend {
    class Created(val id: String, val item: NewItem, val at: Long)

    val placesList = mutableListOf(Place("p1", "Garage"))
    val tagsList = mutableListOf(Tag("t1", "Tools"))
    val created = mutableListOf<Created>()
    val photos = HashMap<String, MutableList<String>>()
    var offline = false
    var loseCreateResponse = false
    var failPhotoNumber: Int? = null
    var rejectCreate = false
    var rejectRename = false
    val moves = mutableListOf<String>()
    var whileCreatingPlace: () -> Unit = {}
    private var uploads = 0

    private suspend fun check() { yield(); if (offline) throw IOException("offline") }

    override suspend fun verify() = "Fake"
    override suspend fun places(): List<Place> { check(); return placesList.toList() }
    override suspend fun createPlace(name: String, parentID: String?): Place {
        check()
        whileCreatingPlace()
        return Place("p${placesList.size + 1}", name, parentID).also(placesList::add)
    }
    override suspend fun renamePlace(id: String, name: String) {
        check()
        if (rejectRename) throw HttpError(422, "Validation Error")
        val index = placesList.indexOfFirst { it.id == id }
        if (index < 0) throw HttpError(404, "Not Found")
        placesList[index] = placesList[index].copy(name = name)
    }
    /** Refuses loops like the real backend does. */
    override suspend fun movePlace(id: String, parentID: String?) {
        check()
        val index = placesList.indexOfFirst { it.id == id }
        if (index < 0) throw HttpError(404, "Not Found")
        var next = parentID
        while (next != null) {
            if (next == id) throw AppError("Loop")
            next = (placesList.firstOrNull { it.id == next } ?: throw HttpError(404, "Not Found")).parentID
        }
        placesList[index] = placesList[index].copy(parentID = parentID)
        moves += id
    }
    override suspend fun tags(): List<Tag> { check(); return tagsList.toList() }
    override suspend fun createTag(name: String): Tag { check(); return Tag("t${tagsList.size + 1}", name).also(tagsList::add) }
    override suspend fun createItem(item: NewItem): String {
        check()
        if (rejectCreate) throw HttpError(422, "Validation Error")
        val id = "i${created.size + 1}"
        created += Created(id, item, System.currentTimeMillis())
        if (loseCreateResponse) { loseCreateResponse = false; throw IOException("lost") }
        return id
    }
    override suspend fun findItem(name: String, placeID: String, createdAfter: Long, excluding: Set<String>): String? {
        check()
        return created.firstOrNull { it.item.name == name && it.item.placeID == placeID && it.at > createdAfter && it.id !in excluding }?.id
    }
    override suspend fun photoNames(itemID: String): Set<String> { check(); return photos[itemID].orEmpty().toSet() }
    override suspend fun uploadPhoto(jpeg: ByteArray, name: String, itemID: String, primary: Boolean) {
        check()
        if (++uploads == failPhotoNumber) throw IOException("timeout")
        photos.getOrPut(itemID) { mutableListOf() } += name
    }
    override suspend fun items(filter: ItemFilter, page: Int) = ItemPage(emptyList(), 0)
    override suspend fun itemDetail(id: String): RemoteItemDetail = error("unused")
    override suspend fun photo(itemID: String, photoID: String) = ByteArray(0)
    override fun itemURL(itemID: String): String? = null
    override fun placeURL(placeID: String) = "https://fake.example/location/$placeID"
}

object NoPrivatemode : PrivatemodeConnection {
    override suspend fun verify(apiKey: String) = error("unused")
    override suspend fun chatCompletion(apiKey: String, body: String): ByteArray = error("unused")
}

fun settings(prefs: MemoryPrefs = MemoryPrefs(), secrets: MemoryPrefs = MemoryPrefs(), library: File = File("unused")) =
    AppSettings(prefs, secrets, NoPrivatemode, LocalBackend(library))

fun suggestion(name: String, tags: List<String> = emptyList(), newTag: String? = null) = Suggestion(name, "d", 2, tags, newTag, "Acme", "")
