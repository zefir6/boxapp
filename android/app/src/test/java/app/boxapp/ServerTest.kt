package app.boxapp

import app.boxapp.ai.AIProvider
import app.boxapp.ai.RecognitionContext
import app.boxapp.backend.HomeboxBackend
import app.boxapp.core.AppError
import app.boxapp.core.HttpError
import app.boxapp.core.ItemFilter
import app.boxapp.core.ItemOrder
import app.boxapp.core.NewItem
import app.boxapp.core.isAccessDenied
import java.util.Base64
import java.util.UUID
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.Test

/** Runs against the disposable Homebox and fake AI started by scripts/test-android.sh. */
class ServerTest {
    private fun env(name: String): String {
        val value = System.getenv(name).orEmpty()
        assumeTrue("$name is not set", value.isNotEmpty())
        return value
    }

    private val jpeg = Base64.getDecoder().decode("/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAMCAgICAgMCAgIDAwMDBAYEBAQEBAgGBgUGCQgKCgkICQkKDA8MCgsOCwkJDRENDg8QEBEQCgwSExIQEw8QEBD/yQALCAABAAEBAREA/8wABgAQEAX/2gAIAQEAAD8A0s8g/9k=")

    private inline fun <reified E : Throwable> assertFails(block: () -> Unit): E {
        try { block() } catch (error: Throwable) { if (error is E) return error else throw error }
        fail("Should have failed")
        error("unreachable")
    }

    @Test fun roundTrip() = runBlocking {
        val backend = HomeboxBackend(env("TEST_HOMEBOX_URL"), env("TEST_HOMEBOX_API"))
        assertTrue(backend.verify().startsWith("Homebox v"))
        val garage = backend.places().first()
        val name = "Pudło ł ${UUID.randomUUID()}"
        val box = backend.createPlace(name, garage.id)
        assertTrue(box in backend.places())
        val tag = backend.createTag("Tag ${UUID.randomUUID().toString().take(6)}")
        assertTrue(tag in backend.tags())

        val now = System.currentTimeMillis()
        val id = backend.createItem(NewItem("Wiertarka", "Niebieska", 3, box.id, listOf(tag.id), "Bosch", "GSR 12V"))
        assertEquals(id, backend.findItem("Wiertarka", box.id, now - 60_000, emptySet()))
        assertNull(backend.findItem("Wiertarka", box.id, now - 60_000, setOf(id)))
        assertNull(backend.findItem("Wiertarka", box.id, now + 600_000, emptySet()))

        backend.uploadPhoto(jpeg, "b.jpg", id, false)
        backend.uploadPhoto(jpeg, "a.jpg", id, true)
        assertEquals(setOf("a.jpg", "b.jpg"), backend.photoNames(id))
        val detail = backend.itemDetail(id)
        assertEquals(listOf(3, "Niebieska", name, listOf(tag.name)), detail.item.run { listOf(quantity, description, placeName, tagNames) })
        assertEquals("Bosch" to "GSR 12V", detail.manufacturer to detail.modelNumber)
        assertEquals(2, detail.photoIDs.size)
        assertArrayEquals(jpeg, backend.photo(id, detail.photoIDs[0]))

        delay(1100) // so the creation times differ
        val second = backend.createItem(NewItem("Zszywacz", "", 1, box.id, emptyList(), "", ""))
        suspend fun ids(filter: ItemFilter) = backend.items(filter, 1).items.map { it.id }
        assertEquals(listOf(second, id), ids(ItemFilter(placeID = box.id, order = ItemOrder.Newest)))
        assertEquals(listOf(id, second), ids(ItemFilter(placeID = box.id)))
        assertEquals(listOf(id), ids(ItemFilter(tagID = tag.id)))
        assertTrue(id in ids(ItemFilter(query = "Wiertarka")))
        assertEquals(env("TEST_HOMEBOX_URL") + "/location/" + box.id, backend.placeURL(box.id))
    }

    @Test fun badKeyIsReported() = runBlocking {
        val backend = HomeboxBackend(env("TEST_HOMEBOX_URL"), "hb_wrong")
        assertTrue(assertFails<HttpError> { backend.verify() }.isAccessDenied)
    }

    @Test fun recognizesThroughHTTP() = runBlocking {
        val url = env("TEST_AI_URL")
        val context = RecognitionContext(listOf("Appliances"), false)
        for (provider in listOf(AIProvider.Claude, AIProvider.OpenAI)) {
            fun make(key: String) = provider.make(key, provider.models[0].id, NoPrivatemode, url)
            val result = make("k").recognize(listOf(jpeg), context).single()
            assertEquals("Test hammer" to "Tools", result.name to result.newTag)
            assertFails<AppError> { make("refuse").recognize(listOf(jpeg), context) }
            provider.checkKey("k", NoPrivatemode, url)
            assertFails<HttpError> { provider.checkKey("bad", NoPrivatemode, url) }
        }
    }
}
