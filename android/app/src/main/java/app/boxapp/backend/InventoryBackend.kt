package app.boxapp.backend

import app.boxapp.core.ItemFilter
import app.boxapp.core.ItemPage
import app.boxapp.core.NewItem
import app.boxapp.core.Place
import app.boxapp.core.RemoteItemDetail
import app.boxapp.core.Tag

/**
 * Everything the app needs from an inventory server. To support another app, implement this interface and add an entry
 * to [BackendKind]; no other code knows about Homebox.
 */
interface InventoryBackend {
    /** Checks address and credentials. Returns a short description such as "Homebox v0.27.1". */
    suspend fun verify(): String

    suspend fun places(): List<Place>
    suspend fun createPlace(name: String, parentID: String?): Place
    /** Changes only the name; everything else stored about the container stays. */
    suspend fun renamePlace(id: String, name: String)
    /** Puts a container with all its contents into another one, or at the top level. Must refuse to put it inside itself. */
    suspend fun movePlace(id: String, parentID: String?)

    suspend fun tags(): List<Tag>
    suspend fun createTag(name: String): Tag

    suspend fun createItem(item: NewItem): String
    /** Finds an item whose creation may have succeeded although the response was lost. Time in milliseconds since 1970. */
    suspend fun findItem(name: String, placeID: String, createdAfter: Long, excluding: Set<String>): String?

    /** Names of photos already stored for an item, used to resume uploads. */
    suspend fun photoNames(itemID: String): Set<String>
    suspend fun uploadPhoto(jpeg: ByteArray, name: String, itemID: String, primary: Boolean)

    /** `page` starts at 1. */
    suspend fun items(filter: ItemFilter, page: Int): ItemPage
    suspend fun itemDetail(id: String): RemoteItemDetail
    suspend fun photo(itemID: String, photoID: String): ByteArray
    fun itemURL(itemID: String): String?
    /** The container's web page; printed as a QR code on its label. */
    fun placeURL(placeID: String): String?
}

/** A backend whose items are changed and deleted in this app, because it has no web page for that. */
interface EditableBackend : InventoryBackend {
    suspend fun updateItem(id: String, item: NewItem)
    suspend fun deleteItem(id: String)
    /** Must refuse if anything is in it. */
    suspend fun deletePlace(id: String)
}

enum class BackendKind(val title: String, val whereItemsAre: String) {
    /** No server at all; everything stays on this phone. */
    Local("BoxApp", "On this phone"),
    Homebox("Homebox", "In Homebox"),
}
