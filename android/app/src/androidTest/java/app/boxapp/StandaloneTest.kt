package app.boxapp

import android.Manifest
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.isOn
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.rule.GrantPermissionRule
import app.boxapp.backend.BackendKind
import app.boxapp.store.Tab
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.ExternalResource
import org.junit.rules.RuleChain

/** Without any server, as after installing. */
@OptIn(ExperimentalTestApi::class)
class StandaloneTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app get() = instrumentation.targetContext.applicationContext as BoxApplication
    private val compose = createAndroidComposeRule<MainActivity>()

    private val standalone = object : ExternalResource() {
        override fun before() = instrumentation.runOnMainSync {
            app.store.useThisPhone()
            app.store.settings.allowAI() // another test covers the question
            app.store.settings.startTab = Tab.Browse
        }
        // The other tests share this process and expect a server.
        override fun after() = instrumentation.runOnMainSync {
            val arguments = InstrumentationRegistry.getArguments()
            app.store.settings.setConnection(arguments.getString("homeboxURL") ?: "", arguments.getString("homeboxKey") ?: "")
            app.store.connectionChanged()
        }
    }

    @get:Rule val rules: RuleChain = RuleChain.outerRule(GrantPermissionRule.grant(Manifest.permission.CAMERA)).around(standalone).around(compose)

    private fun waitFor(text: String) = compose.waitUntilAtLeastOneExists(hasText(text, substring = true), 15_000)
    private fun shot(name: String) {
        compose.waitForIdle()
        Thread.sleep(400)
        val image = instrumentation.uiAutomation.takeScreenshot() ?: return
        File(File(app.cacheDir, "shots").apply { mkdirs() }, "$name.png").outputStream().use { image.compress(Bitmap.CompressFormat.PNG, 90, it) }
    }

    @Test fun addEditDelete() {
        assertEquals(BackendKind.Local, app.store.settings.backendKind)
        compose.onNodeWithText("New container").performClick()
        compose.onNodeWithTag("newPlaceName").performTextInput("Shelf")
        if (compose.onAllNodes(hasTestTag("makeLabel") and isOn()).fetchSemanticsNodes().isNotEmpty()) compose.onNodeWithTag("makeLabel").performClick()
        compose.onNodeWithText("Create").performClick()
        compose.waitUntilDoesNotExist(isDialog(), 5_000)
        compose.waitUntil(5_000) { app.store.state.pendingPlaces.isEmpty() }
        val shelf = app.store.children(null).single()

        // As a scanned label does.
        instrumentation.runOnMainSync {
            compose.activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(app.store.label(shelf.id)!!.url)).setPackage(app.packageName))
        }
        compose.waitUntilExactlyOneExists(hasTestTag("movePlace"), 10_000)

        instrumentation.runOnMainSync { app.store.selectPlace(shelf.id) }
        compose.onNodeWithTag("tabInbox").performClick()
        compose.onNodeWithContentDescription("Add without photo").performClick()
        compose.onNodeWithTag("draftName").performTextInput("Kettle")
        compose.onNodeWithText("Save").performClick()
        waitFor("All done")
        compose.onNodeWithTag("tabItems").performClick()
        waitFor("Kettle")
        compose.onNodeWithText("Kettle").performClick()
        compose.waitUntilExactlyOneExists(hasContentDescription("Edit"), 5_000)
        shot("s2-detail")
        compose.onNodeWithContentDescription("Edit").performClick()
        compose.onNodeWithTag("draftName").performTextReplacement("Teapot")
        shot("s3-edit")
        compose.onNodeWithText("Save").performClick()
        compose.waitUntilDoesNotExist(isDialog(), 5_000)
        waitFor("Teapot")
        compose.onNodeWithContentDescription("Delete").performClick()
        compose.onNodeWithText("Delete item").performClick()
        waitFor("No items")
        assertEquals(0, compose.onAllNodesWithText("Teapot").fetchSemanticsNodes().size)

        compose.onNodeWithTag("tabSettings").performClick()
        waitFor("No server or account needed")
        shot("s1-settings")
        assertNull(app.store.syncError)
    }
}
