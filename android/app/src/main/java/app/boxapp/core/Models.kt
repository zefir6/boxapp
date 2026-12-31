package app.boxapp.core

import java.util.UUID
import kotlinx.serialization.Serializable

/** A place things live in: a room, shelf, box... Backends map this to their own concept. */
@Serializable
data class Place(val id: String, val name: String, val parentID: String? = null) {
    /** Containers created offline carry a local id until the server assigns a real one. */
    val isLocal get() = id.startsWith(LOCAL_PREFIX)

    companion object { const val LOCAL_PREFIX = "local-" }
}

@Serializable
data class Tag(val id: String, val name: String)

data class NewItem(
    val name: String,
    val description: String,
    val quantity: Int,
    val placeID: String,
    val tagIDs: List<String>,
    val manufacturer: String,
    val modelNumber: String,
)

data class RemoteItem(
    val id: String,
    val name: String,
    val description: String,
    val quantity: Int,
    val placeName: String?,
    val tagNames: List<String>,
    val imageID: String?,
) {
    val title get() = if (quantity > 1) "$quantity × $name" else name
}

data class RemoteItemDetail(
    val item: RemoteItem,
    val manufacturer: String,
    val modelNumber: String,
    val photoIDs: List<String>,
    /** Only needed by backends whose items are edited in this app. */
    val placeID: String? = null,
)

enum class ItemOrder(val title: String) { Newest("Newest first"), Name("Name") }

/** Which items to list. Empty fields do not restrict anything. */
data class ItemFilter(
    val query: String = "",
    val placeID: String? = null,
    val tagID: String? = null,
    val order: ItemOrder = ItemOrder.Name,
)

data class ItemPage(val items: List<RemoteItem>, val total: Int)

/** Something photographed but not yet stored on the server. */
@Serializable
data class Draft(
    val id: String = UUID.randomUUID().toString(),
    val photos: List<String>,
    val placeID: String? = null,
    /** The photos show several different things that should become separate items. */
    val multiple: Boolean = false,

    val name: String = "",
    val details: String = "",
    val quantity: Int = 1,
    val manufacturer: String = "",
    val modelNumber: String = "",
    val tags: List<String> = emptyList(),
    /** Tag the AI proposed that does not exist yet. Only created if the user accepts it. */
    val suggestedTag: String? = null,

    val phase: Phase = Phase.Recognizing,
    val message: String? = null,

    // Upload progress, persisted so an interrupted upload resumes instead of duplicating.
    val remoteID: String? = null,
    /** Milliseconds since 1970. */
    val createAttemptedAt: Long? = null,
) {
    enum class Phase {
        /** Waiting for AI. */ Recognizing,
        /** Waiting for the user. */ Review,
        /** Waiting for upload. */ Queued,
        /** The server rejected it; needs the user. */ Failed,
    }

    val canSave get() = name.isNotBlank() && placeID != null
    val isBlank get() = photos.isEmpty() && tags.isEmpty() && quantity == 1 && listOf(name, details, manufacturer, modelNumber).all { it.isBlank() }
}

/** Limits the length without cutting a character in half. */
fun String.clipped(max: Int): String =
    if (codePointCount(0, length) <= max) this else substring(0, offsetByCodePoints(0, max))

fun String.matches(other: String) = trim().equals(other.trim(), ignoreCase = true)
