package app.boxapp.backend

import app.boxapp.core.AppError
import app.boxapp.core.Http
import app.boxapp.core.ItemFilter
import app.boxapp.core.ItemOrder
import app.boxapp.core.ItemPage
import app.boxapp.core.LenientJson
import app.boxapp.core.NewItem
import app.boxapp.core.Place
import app.boxapp.core.RemoteItem
import app.boxapp.core.RemoteItemDetail
import app.boxapp.core.Tag
import app.boxapp.core.clipped
import java.time.Instant
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MultipartBody
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/** Homebox 0.27+, whose unified "entities" API covers both items and locations. */
class HomeboxBackend(baseURL: String, private val token: String) : InventoryBackend {
    private val base = baseURL.toHttpUrl()

    // Wire types

    @Serializable private class Status(val build: Build) { @Serializable class Build(val version: String) }
    @Serializable private class EntityType(val id: String, val name: String, val isLocation: Boolean)
    @Serializable private class TreeNode(val id: String, val name: String, val type: String, val children: List<TreeNode>? = null)
    @Serializable private class Ref(val id: String, val name: String)
    @Serializable private class Attachment(val id: String, val type: String, val title: String? = null, val primary: Boolean? = null)
    @Serializable private class Entity(
        val id: String,
        val name: String,
        val description: String? = null,
        val quantity: Double? = null,
        val createdAt: String? = null,
        val parent: Ref? = null,
        val tags: List<Ref>? = null,
        val imageId: String? = null,
        val thumbnailId: String? = null,
        val manufacturer: String? = null,
        val modelNumber: String? = null,
        val attachments: List<Attachment>? = null,
    ) {
        val remoteItem get() = RemoteItem(
            id, name, description ?: "", (quantity ?: 1.0).toInt(), parent?.name, tags.orEmpty().map { it.name }, thumbnailId ?: imageId,
        )
    }
    @Serializable private class EntityList(val items: List<Entity>? = null, val total: Int)
    @Serializable private class EntityCreate(
        val name: String,
        val description: String,
        val quantity: Int,
        val entityTypeId: String,
        val parentId: String?,
        val tagIds: List<String>,
        val manufacturer: String?,
        val modelNumber: String?,
    )
    @Serializable private class TagCreate(val name: String, val description: String, val color: String)

    // Requests

    private fun url(path: String) = base.newBuilder().addPathSegments(path)

    private fun request(url: HttpUrl) = Request.Builder().url(url).header("Authorization", "Bearer $token").header("Accept", "application/json")

    private suspend inline fun <reified T> get(path: String, vararg query: Pair<String, String>): T {
        val url = url("api/v1/$path").apply { query.forEach { (name, value) -> addQueryParameter(name, value) } }.build()
        return decode(Http.send(request(url).build()))
    }

    private suspend inline fun <reified B, reified T> post(path: String, body: B): T {
        val json = LenientJson.encodeToString(body).toRequestBody("application/json".toMediaType())
        return decode(Http.send(request(url("api/v1/$path").build()).post(json).build()))
    }

    private inline fun <reified T> decode(data: ByteArray): T = try {
        LenientJson.decodeFromString<T>(data.decodeToString())
    } catch (_: IllegalArgumentException) {
        throw AppError("Unexpected response. Is this a Homebox 0.27 or newer server?")
    }

    private suspend fun entityTypeID(location: Boolean): String {
        val matching = get<List<EntityType>>("entity-types").filter { it.isLocation == location }
        val preferred = if (location) "Location" else "Item"
        val type = matching.firstOrNull { it.name == preferred } ?: matching.firstOrNull()
        return type?.id ?: throw AppError("Homebox has no ${preferred.lowercase()} type configured")
    }

    // InventoryBackend

    override suspend fun verify(): String {
        val status = get<Status>("status")
        get<List<EntityType>>("entity-types") // status is public; this proves the key works
        return "Homebox ${status.build.version}"
    }

    override suspend fun places(): List<Place> = buildList {
        fun walk(nodes: List<TreeNode>, parent: String?) {
            for (node in nodes) if (node.type == "location") {
                add(Place(node.id, node.name, parent))
                walk(node.children.orEmpty(), node.id)
            }
        }
        walk(get("entities/tree", "withItems" to "false"), null)
    }

    override suspend fun createPlace(name: String, parentID: String?): Place {
        val body = EntityCreate(name.clipped(255), "", 1, entityTypeID(location = true), parentID, emptyList(), null, null)
        val entity = post<EntityCreate, Entity>("entities", body)
        return Place(entity.id, entity.name, parentID)
    }

    override suspend fun renamePlace(id: String, name: String) = editEntity(id) { put("name", JsonPrimitive(name.clipped(255))) }

    override suspend fun movePlace(id: String, parentID: String?) {
        // Homebox accepts a loop, after which everything in it is missing from its tree. So look at the latest state first.
        val parents = places().associate { it.id to it.parentID }
        val seen = HashSet<String>()
        var next = parentID
        while (next != null && seen.add(next)) {
            if (next == id) throw AppError("A container cannot be inside itself")
            next = parents[next]
        }
        editEntity(id) { put("parentId", parentID?.let(::JsonPrimitive) ?: JsonNull); remove("locationId") }
    }

    /** Homebox can only replace a whole entity and clears whatever is missing (PATCH ignores the name), so send back all it has. */
    private suspend fun editEntity(id: String, change: MutableMap<String, JsonElement>.() -> Unit) {
        val entity = get<JsonObject>("entities/$id")
        fun reference(key: String) = (entity[key] as? JsonObject)?.get("id")
        val body = buildMap<String, JsonElement> {
            putAll(entity - setOf("parent", "location", "entityType", "tags", "attachments"))
            reference("entityType")?.let { put("entityTypeId", it) }
            reference("parent")?.let { put("parentId", it) }
            reference("location")?.takeIf { it != reference("parent") }?.let { put("locationId", it) }
            put("tagIds", JsonArray((entity["tags"] as? JsonArray).orEmpty().mapNotNull { (it as? JsonObject)?.get("id") }))
            change()
        }
        val json = LenientJson.encodeToString(JsonObject(body)).toRequestBody("application/json".toMediaType())
        Http.send(request(url("api/v1/entities/$id").build()).put(json).build())
    }

    override suspend fun tags() = get<List<Ref>>("tags").map { Tag(it.id, it.name) }

    override suspend fun createTag(name: String): Tag {
        val ref = post<TagCreate, Ref>("tags", TagCreate(name.clipped(255), "", ""))
        return Tag(ref.id, ref.name)
    }

    override suspend fun createItem(item: NewItem): String = post<EntityCreate, Entity>("entities", EntityCreate(
        item.name.clipped(255), item.description.clipped(1000), item.quantity, entityTypeID(location = false), item.placeID, item.tagIDs,
        item.manufacturer.clipped(255).ifEmpty { null }, item.modelNumber.clipped(255).ifEmpty { null },
    )).id

    override suspend fun findItem(name: String, placeID: String, createdAfter: Long, excluding: Set<String>): String? =
        get<EntityList>(
            "entities", "parentIds" to placeID, "page" to "1", "pageSize" to "50", "orderBy" to "createdAt", "orderDirection" to "desc",
        ).items.orEmpty().firstOrNull { it.name == name.clipped(255) && it.id !in excluding && millis(it.createdAt) > createdAfter }?.id

    override suspend fun photoNames(itemID: String) = get<Entity>("entities/$itemID").attachments.orEmpty().mapNotNull { it.title }.toSet()

    override suspend fun uploadPhoto(jpeg: ByteArray, name: String, itemID: String, primary: Boolean) {
        val body = MultipartBody.Builder().setType(MultipartBody.FORM)
            .addFormDataPart("name", name).addFormDataPart("type", "photo").addFormDataPart("primary", primary.toString())
            .addFormDataPart("file", name, jpeg.toRequestBody("image/jpeg".toMediaType())).build()
        Http.send(request(url("api/v1/entities/$itemID/attachments").build()).post(body).build(), slow = true)
    }

    override suspend fun items(filter: ItemFilter, page: Int): ItemPage {
        val newest = filter.order == ItemOrder.Newest
        val list = get<EntityList>("entities", *listOfNotNull(
            "page" to "$page", "pageSize" to "50",
            "orderBy" to if (newest) "createdAt" else "name", "orderDirection" to if (newest) "desc" else "asc",
            filter.query.ifEmpty { null }?.let { "q" to it }, filter.tagID?.let { "tags" to it }, filter.placeID?.let { "parentIds" to it },
        ).toTypedArray())
        return ItemPage(list.items.orEmpty().map { it.remoteItem }, list.total)
    }

    override suspend fun itemDetail(id: String): RemoteItemDetail {
        val entity = get<Entity>("entities/$id")
        val photos = entity.attachments.orEmpty().filter { it.type == "photo" }.sortedByDescending { it.primary == true }
        return RemoteItemDetail(entity.remoteItem, entity.manufacturer ?: "", entity.modelNumber ?: "", photos.map { it.id })
    }

    override suspend fun photo(itemID: String, photoID: String) =
        Http.send(request(url("api/v1/entities/$itemID/attachments/$photoID").build()).build())

    override fun itemURL(itemID: String) = url("item/$itemID").build().toString()
    override fun placeURL(placeID: String) = url("location/$placeID").build().toString()

    private fun millis(time: String?) = runCatching { Instant.parse(time).toEpochMilli() }.getOrDefault(0)
}
