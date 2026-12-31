package app.boxapp

import android.Manifest
import android.graphics.Bitmap
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.isFocused
import androidx.compose.ui.test.isOff
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.performTouchInput
import androidx.lifecycle.Lifecycle
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.rule.GrantPermissionRule
import app.boxapp.ai.ItemRecognizer
import app.boxapp.core.Draft
import app.boxapp.core.ItemFilter
import app.boxapp.store.Tab
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.ExternalResource
import org.junit.rules.RuleChain

/** Photo -> AI suggestion -> review -> server, using the disposable servers from scripts/test-android.sh. */
@OptIn(ExperimentalTestApi::class)
class FlowTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app get() = instrumentation.targetContext.applicationContext as BoxApplication
    private val compose = createAndroidComposeRule<MainActivity>()

    /** Points the app at the test servers before its first screen appears. */
    private val servers = object : ExternalResource() {
        override fun before() {
            val arguments = InstrumentationRegistry.getArguments()
            val url = arguments.getString("homeboxURL")
            assumeTrue("Run through scripts/test-android.sh", url != null)
            instrumentation.runOnMainSync {
                app.store.settings.adoptEnvironment(mapOf(
                    "HOMEBOX_URL" to url!!, "HOMEBOX_API" to arguments.getString("homeboxKey")!!,
                    "ANTHROPIC_API_KEY" to "test", "AI_BASE_URL" to arguments.getString("aiURL")!!,
                ), replacing = true)
                app.store.settings.startTab = Tab.Items
            }
        }
    }

    @get:Rule val rules: RuleChain = RuleChain.outerRule(GrantPermissionRule.grant(Manifest.permission.CAMERA)).around(servers).around(compose)

    private fun shot(name: String) {
        compose.waitForIdle()
        Thread.sleep(400) // window animations are not Compose's
        val image = instrumentation.uiAutomation.takeScreenshot() ?: return
        File(File(app.cacheDir, "shots").apply { mkdirs() }, "$name.png").outputStream().use { image.compress(Bitmap.CompressFormat.PNG, 90, it) }
    }

    private fun waitFor(text: String, seconds: Long = 15) = compose.waitUntilAtLeastOneExists(hasText(text, substring = true), seconds * 1000)
    /** Asked once, then remembered. */
    private fun allowAI() {
        if (!app.store.settings.needsAIConsent) return
        waitFor("Send photos to Anthropic?")
        shot("0-ai-consent")
        compose.onNodeWithText("Allow").performClick()
        compose.waitUntilDoesNotExist(isDialog(), 5_000)
    }
    private fun tab(name: String) = compose.onNodeWithTag("tab$name").performClick()

    @Test fun captureReviewSave() {
        allowAI()
        // Starts with the list, as chosen above; it has to notice the new item by itself later.
        compose.onNodeWithTag("itemOptions").assertExists()
        tab("Capture")

        // Create a container on the fly, make its label, and use it.
        val box = "Box ${(1000..9999).random()}"
        compose.onNodeWithTag("placeButton").performClick()
        waitFor("Garage")
        shot("1-containers")
        compose.onNodeWithContentDescription("New container").performClick()
        compose.onNodeWithTag("newPlaceName").performTextInput(box)
        if (compose.onAllNodes(hasTestTag("makeLabel") and isOff()).fetchSemanticsNodes().isNotEmpty()) compose.onNodeWithTag("makeLabel").performClick()
        compose.onNodeWithTag("makeLabel").assertIsOn()
        compose.onNodeWithText("Create").performClick()
        compose.waitUntilAtLeastOneExists(hasTestTag("labelPreview"), 15_000)
        shot("2-label")
        compose.onNodeWithText("Done").performClick()
        compose.waitUntilDoesNotExist(isDialog(), 5_000)
        compose.onNodeWithText(box).assertExists()

        // The emulator's virtual camera takes a real picture, once it has started.
        compose.waitUntil(30_000) {
            if (app.store.state.captured.isEmpty()) compose.onNodeWithTag("shutter").performClick()
            Thread.sleep(1500)
            app.store.state.captured.isNotEmpty()
        }
        compose.waitUntilExactlyOneExists(hasTestTag("finishItem"), 5_000)
        shot("3-capture")
        compose.onNodeWithTag("finishItem").performClick()

        tab("Inbox")
        waitFor("2 × Test hammer", 30)
        shot("4-inbox")
        compose.onNodeWithText("2 × Test hammer").performClick()
        compose.waitUntilExactlyOneExists(hasTestTag("draftName"), 5_000)
        compose.onNodeWithText("+ Tools").assertExists()
        shot("5-editor")
        compose.onNodeWithContentDescription("Close").performClick()
        compose.onNodeWithTag("saveAll").performClick()
        waitFor("All done")

        tab("Items")
        waitFor("2 × Test hammer")
        shot("6-items")
        filter("Appliances")
        waitFor("No items")
        assertEquals(0, compose.onAllNodesWithText("2 × Test hammer").fetchSemanticsNodes().size)
        filter("General")
        waitFor("2 × Test hammer")
        shot("7-items-filtered")
        compose.onNodeWithTag("clearCategory").performClick()
        compose.onNodeWithTag("search").performTextInput("hammer")
        waitFor("2 × Test hammer")
        compose.onAllNodesWithText("2 × Test hammer").onFirst().performClick()
        waitFor("Claw hammer")
        shot("8-detail")

        tab("Browse")
        compose.onNodeWithText(box).performClick()
        waitFor("2 × Test hammer")
        shot("9-browse")
        val renamed = "$box B"
        compose.onNodeWithContentDescription("Rename").performClick()
        compose.onNodeWithTag("renameField").performTextReplacement(renamed)
        shot("9b-rename")
        compose.onNodeWithText("Save").performClick()
        waitFor(renamed)
        compose.waitUntil(10_000) { app.store.state.renames.isEmpty() && !app.store.isSyncing }
        assertEquals(null, app.store.syncError)

        compose.onNodeWithTag("movePlace").performClick()
        waitFor("Top level")
        shot("9c-move")
        compose.onAllNodesWithText("Garage").onFirst().performClick()
        compose.waitUntilDoesNotExist(isDialog(), 5_000)
        compose.waitUntil(10_000) { app.store.state.moves.isEmpty() && !app.store.isSyncing }
        assertEquals("Garage › $renamed", app.store.path(app.store.places.first { it.name == renamed }.id))
        shot("9d-moved")
        compose.onNodeWithContentDescription("Back").performClick()
        assertEquals(0, compose.onAllNodesWithText(renamed).fetchSemanticsNodes().size)
        compose.onNodeWithText("Garage").performTouchInput { longClick() }
        waitFor("Rename")
        shot("9e-menu")
        instrumentation.sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK)
        compose.onNodeWithContentDescription("QR labels").performClick()
        compose.onNodeWithText("Select all").performClick()
        compose.onNodeWithText("Next").performClick()
        compose.waitUntilAtLeastOneExists(hasTestTag("labelPreview"), 5_000)
        shot("10-labels")
        compose.onNodeWithText("Done").performClick()
        compose.waitUntilDoesNotExist(isDialog(), 5_000)
        tab("Settings")
        waitFor("AI recognition")
        shot("11-settings")

        val item = runBlocking {
            val backend = app.store.settings.backend!!
            val placeID = backend.places().first { it.name == renamed }.id
            backend.itemDetail(backend.items(ItemFilter(placeID = placeID), 1).items.single().id)
        }
        assertEquals("Test hammer" to 1, item.item.name to item.photoIDs.size)
    }

    /** The capture and AI options, including no AI at all. */
    @Test fun options() {
        allowAI()
        tab("Capture")
        compose.onNodeWithTag("placeButton").performClick()
        waitFor("Garage")
        compose.onAllNodesWithText("Garage").onFirst().performClick()
        compose.waitUntilDoesNotExist(isDialog(), 5_000)
        tab("Settings")
        // One photo per item, recognised only when asked.
        compose.onNodeWithTag("One photo per item").performScrollTo().performClick()
        compose.onNodeWithTag("Recognise automatically").performScrollTo().performClick()
        shot("12-options")
        tab("Capture")
        compose.waitUntil(30_000) {
            if (app.store.state.drafts.isEmpty()) compose.onNodeWithTag("shutter").performClick()
            Thread.sleep(1500)
            app.store.state.drafts.isNotEmpty()
        }
        tab("Inbox")
        waitFor("Needs a name")
        shot("13-manual")
        compose.onNodeWithTag("recognizeAll").performClick()
        waitFor("2 × Test hammer", 30)
        compose.onNodeWithTag("recognizeAll").assertDoesNotExist()
        instrumentation.runOnMainSync {
            app.store.settings.autoRecognize = true
            app.store.settings.onePhotoPerItem = false
            app.store.state.drafts.forEach { app.store.delete(it.id) }
        }

        // No AI at all: the editor opens by itself, and an item needs no photo.
        tab("Settings")
        compose.onNodeWithTag("Use AI").performScrollTo().performClick()
        compose.onNodeWithTag("Recognise automatically").assertDoesNotExist()
        shot("14-no-ai")
        tab("Capture")
        compose.onNodeWithText("Several items").assertDoesNotExist()
        compose.waitUntil(30_000) {
            if (app.store.state.captured.isEmpty()) compose.onNodeWithTag("shutter").performClick()
            Thread.sleep(1500)
            app.store.state.captured.isNotEmpty()
        }
        compose.onNodeWithTag("finishItem").performClick()
        type("Typed lamp")
        shot("15-typed")
        compose.onNodeWithText("Save").performClick()
        compose.waitUntilDoesNotExist(isDialog(), 5_000)
        tab("Inbox")
        compose.onNodeWithContentDescription("Add without photo").performClick()
        type("Typed rope")
        shot("16-no-photo")
        compose.onNodeWithText("Save").performClick()
        waitFor("All done")
        tab("Items")
        waitFor("Typed rope")
        waitFor("Typed lamp")
        instrumentation.runOnMainSync { app.store.settings.useAI = true }
    }

    /** Leaving the app hands unfinished work to Android, which completes it without a screen. */
    @Test fun uploadsAfterLeaving() {
        allowAI()
        val jpeg = ByteArrayOutputStream().also {
            Bitmap.createBitmap(50, 50, Bitmap.Config.ARGB_8888).compress(Bitmap.CompressFormat.JPEG, 90, it)
        }.toByteArray()
        compose.waitUntil(15_000) { app.store.places.isNotEmpty() && !app.store.isSyncing }
        val name = "Late ${System.nanoTime()}"
        val done = app.store.uploadedCount
        runBlocking(Dispatchers.Main) {
            app.store.settings.recognizerOverride = ItemRecognizer { _, _ -> throw IOException("offline") }
            app.store.addCaptured(jpeg)
            app.store.finishCapture(false)
            delay(500)
            // Queued directly rather than through save(), which would upload right away.
            app.store.update(app.store.state.drafts.last().id) {
                it.copy(name = name, placeID = app.store.places.first().id, phase = Draft.Phase.Queued)
            }
            app.store.settings.recognizerOverride = null
        }
        compose.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
        val deadline = System.currentTimeMillis() + 30_000
        while (app.store.uploadedCount == done && System.currentTimeMillis() < deadline) Thread.sleep(200)
        val found = runBlocking { app.store.settings.backend!!.items(ItemFilter(query = name), 1).items }
        assertEquals(listOf(name), found.map { it.name })
    }

    /** The name field already has the cursor. */
    private fun type(name: String) {
        compose.waitUntilExactlyOneExists(hasTestTag("draftName") and isFocused(), 5_000)
        compose.onNodeWithTag("draftName").performTextInput(name)
    }

    private fun filter(category: String) {
        compose.onNodeWithTag("itemOptions").performClick()
        compose.waitUntilAtLeastOneExists(hasText(category), 5_000)
        compose.onAllNodesWithText(category).onFirst().performClick()
    }
}
