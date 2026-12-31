package app.boxapp

import app.boxapp.ai.ItemRecognizer
import app.boxapp.ai.RecognitionContext
import app.boxapp.ai.RecognitionPrompt
import app.boxapp.ai.Suggestion
import app.boxapp.ai.phoneLanguage
import app.boxapp.backend.BackendKind
import app.boxapp.core.AppError
import app.boxapp.core.Draft
import app.boxapp.core.Draft.Phase
import app.boxapp.core.ItemFilter
import app.boxapp.core.ItemOrder
import app.boxapp.core.MemoryPrefs
import app.boxapp.core.Place
import app.boxapp.store.AppStore
import app.boxapp.store.PhotoStore
import app.boxapp.store.Tab
import java.io.File
import java.io.IOException
import java.util.Locale
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.plus
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class StoreTest {
    @get:Rule val folder = TemporaryFolder()
    private val server = FakeBackend()
    private lateinit var scope: CoroutineScope

    private fun test(block: suspend () -> Unit) = runBlocking {
        scope = this + Job()
        try { block() } finally { scope.cancel() }
    }

    private fun recognizes(vararg suggestions: Suggestion) = ItemRecognizer { _, _ -> suggestions.toList() }

    private fun makeStore(recognizer: ItemRecognizer? = null, autoSave: Boolean = false): AppStore {
        val settings = settings(library = File(folder.root, "library"))
        settings.autoSave = autoSave
        settings.backendOverride = server
        settings.recognizerOverride = recognizer
        return AppStore(settings, folder.root, scope, PhotoStore(File(folder.root, "photos")) { data, _, _ -> data })
    }

    private suspend fun wait(what: String, until: () -> Boolean) {
        repeat(300) { if (until()) return; delay(10) }
        fail("Timed out: $what")
    }

    private suspend fun capture(store: AppStore, photos: Int = 1, multiple: Boolean = false): Draft {
        repeat(photos) { store.addCaptured(byteArrayOf(1, 2)) }
        store.finishCapture(multiple)
        wait("review") { store.state.drafts.last().phase != Phase.Recognizing }
        return store.state.drafts.last()
    }

    private val photoFiles get() = File(folder.root, "photos").list().orEmpty().size

    @Test fun fullFlowUploadsAndCleansUp() = test {
        val store = makeStore(recognizes(suggestion("Hammer", listOf("tools", "Invented"), "Hand tools")))
        store.sync(); store.selectPlace("p1")
        val draft = capture(store, photos = 2)
        assertEquals("Hammer", draft.name)
        assertEquals(listOf("Tools"), draft.tags) // matched ignoring case, unknown ones dropped
        assertEquals("Hand tools", draft.suggestedTag) // new tags need the user's consent
        store.save(listOf(draft.id))
        wait("upload") { store.state.drafts.isEmpty() }
        val item = server.created.single().item
        assertEquals(listOf("t1"), item.tagIDs)
        assertEquals(2, item.quantity)
        assertEquals("p1", item.placeID)
        assertEquals(2, server.photos["i1"]?.size)
        assertEquals(0, photoFiles)
        assertEquals(1, store.uploadedCount)
        assertFalse(store.hasWaitingWork)
    }

    @Test fun offlineContainerAndItemSyncLater() = test {
        val store = makeStore(recognizes(suggestion("Drill")))
        store.sync()
        server.offline = true
        val shelf = store.createPlace("Shelf", "p1")
        val box = store.createPlace("Box", shelf.id)
        store.selectPlace(box.id)
        assertEquals("Garage › Shelf › Box", store.path(box.id))
        assertNull(store.label(box.id)) // its address is not known yet
        val draft = capture(store)
        store.save(listOf(draft.id))
        store.sync()
        wait("idle") { !store.isSyncing }
        assertEquals(Phase.Queued, store.draft(draft.id)?.phase)
        assertNotNull(store.syncError)
        assertTrue(store.hasWaitingWork)

        server.offline = false
        store.sync()
        wait("upload") { store.state.drafts.isEmpty() }
        assertEquals(listOf("Garage", "Shelf", "Box"), server.placesList.map { it.name })
        assertEquals(server.placesList[1].id, server.placesList[2].parentID)
        assertEquals(server.placesList[2].id, server.created.single().item.placeID)
        assertEquals(server.placesList[2].id, store.currentPlace?.id)
        assertEquals("Garage › Shelf › Box", store.path(box.id)) // old local id still resolves
        assertNull(store.syncError)
        val label = store.label(box.id)!!
        assertEquals("https://fake.example/location/" + server.placesList[2].id, label.url)
        assertEquals("Garage › Shelf", label.location)
        assertFalse(Place.LOCAL_PREFIX in label.url)
    }

    @Test fun offlineRenameSyncsAfterRestart() = test {
        var store = makeStore()
        store.sync()
        server.offline = true
        store.renamePlace("p1", "  ")
        assertEquals("Garage", store.path("p1"))
        val box = store.createPlace("Box", "p1")
        store.renamePlace("p1", " Shed ")
        store.renamePlace(box.id, "Crate")
        assertEquals("Shed › Crate", store.path(box.id))
        wait("failed sync") { store.syncError != null && !store.isSyncing }
        assertTrue(store.hasWaitingWork)
        store = makeStore()
        assertEquals("Shed › Crate", store.path(box.id))
        server.offline = false
        store.sync()
        assertEquals(listOf("Shed", "Crate"), server.placesList.map { it.name })
        assertFalse(store.hasWaitingWork)
        assertNull(store.syncError)
    }

    @Test fun refusedRenameRestoresName() = test {
        val store = makeStore()
        store.sync()
        server.rejectRename = true
        store.renamePlace("p1", "Shed")
        assertEquals("Shed", store.place("p1")?.name)
        wait("refusal") { store.syncError != null && !store.isSyncing }
        assertEquals("Garage", store.place("p1")?.name)
        assertTrue("Shed" in store.syncError!!)
    }

    @Test fun renameWhileContainerIsBeingCreated() = test {
        val store = makeStore()
        store.sync()
        server.whileCreatingPlace = { store.renamePlace(store.state.pendingPlaces.first().id, "Crate") }
        val box = store.createPlace("Box", null)
        wait("rename") { server.placesList.map { it.name } == listOf("Garage", "Crate") }
        assertEquals("Crate", store.place(box.id)?.name)
    }

    private fun serverHas(vararg places: Place) { server.placesList.clear(); server.placesList += places }

    @Test fun offlineMovesSyncAfterRestart() = test {
        serverHas(Place("a", "A"), Place("b", "B", "a"), Place("c", "C", "b"), Place("d", "D"))
        var store = makeStore()
        store.sync()
        store.movePlace("a", "c") // would be inside itself
        store.movePlace("a", "a")
        assertEquals("A › B › C", store.path("c"))
        assertFalse(store.hasWaitingWork)

        server.offline = true
        val box = store.createPlace("Box", "a")
        val shelf = store.createPlace("Shelf", null)
        store.movePlace(box.id, shelf.id) // now the later one has to be created first
        store.movePlace("d", box.id)
        // Turn the nesting inside out; sent in another order this would form a loop.
        store.movePlace("c", null); store.movePlace("b", "c"); store.movePlace("a", "b")
        wait("failed sync") { store.syncError != null && !store.isSyncing }
        store = makeStore()
        assertEquals(listOf("C › B › A", "Shelf › Box › D"), listOf("a", "d").map(store::path))
        server.offline = false
        store.sync()
        assertNull(store.syncError)
        assertFalse(store.hasWaitingWork)
        assertEquals(listOf("c", "b", "a"), server.moves - "d")
        store = makeStore()
        store.sync()
        assertEquals(listOf("C › B › A", "Shelf › Box › D"), listOf("a", "d").map(store::path))
    }

    @Test fun refusedMoveGoesBackButOthersContinue() = test {
        serverHas(Place("a", "A"), Place("b", "B"), Place("c", "C"))
        val store = makeStore()
        store.sync()
        server.offline = true
        store.movePlace("a", "b")
        store.movePlace("c", "b")
        store.renamePlace("c", "C2")
        wait("failed sync") { store.syncError != null && !store.isSyncing }
        serverHas(Place("a", "A"), Place("b", "B", "a"), Place("c", "C")) // meanwhile someone else put B into A
        server.offline = false
        store.sync()
        assertTrue("“A”" in store.syncError!!)
        assertEquals("A › B › C2", store.path("c"))
        assertFalse(store.hasWaitingWork)
    }

    @Test fun moveWhileContainerIsBeingCreated() = test {
        val store = makeStore()
        store.sync()
        server.whileCreatingPlace = { store.movePlace(store.state.pendingPlaces.first().id, null) }
        val box = store.createPlace("Box", "p1")
        wait("move") { server.moves.size == 1 }
        assertEquals("Box", store.path(box.id))
        assertNull(server.placesList.last().parentID)
    }

    @Test fun startTabIsRemembered() {
        val prefs = MemoryPrefs()
        assertEquals(Tab.Capture, settings(prefs).startTab)
        settings(prefs).startTab = Tab.Browse
        assertEquals(Tab.Browse, settings(prefs).startTab)
    }

    @Test fun lostCreateResponseDoesNotDuplicate() = test {
        val store = makeStore(recognizes(suggestion("Saw")))
        store.sync(); store.selectPlace("p1")
        server.loseCreateResponse = true
        store.save(listOf(capture(store).id))
        wait("first attempt") { store.syncError != null && !store.isSyncing }
        store.sync()
        wait("second attempt") { store.state.drafts.isEmpty() }
        assertEquals(1, server.created.size)
        assertEquals(1, server.photos["i1"]?.size)
    }

    @Test fun interruptedPhotoUploadResumesAfterRestart() = test {
        var store = makeStore(recognizes(suggestion("Lamp")))
        store.sync(); store.selectPlace("p1")
        server.failPhotoNumber = 2
        val draft = capture(store, photos = 3)
        store.save(listOf(draft.id))
        wait("first attempt") { store.syncError != null && !store.isSyncing }
        store = makeStore()
        store.sync()
        assertTrue(store.state.drafts.isEmpty())
        assertEquals(1, server.created.size)
        assertEquals(draft.photos.sorted(), server.photos["i1"]?.sorted())
    }

    @Test fun identicalItemsStaySeparate() = test {
        val store = makeStore(recognizes(suggestion("Cable")))
        store.sync(); store.selectPlace("p1")
        store.save(listOf(capture(store).id))
        wait("first") { store.state.drafts.isEmpty() }
        server.loseCreateResponse = true
        store.save(listOf(capture(store).id))
        wait("second attempt") { store.syncError != null && !store.isSyncing }
        store.sync()
        wait("second") { store.state.drafts.isEmpty() }
        assertEquals(2, server.created.size)
        assertEquals(2, server.photos.size)
    }

    @Test fun rejectedItemIsKept() = test {
        val store = makeStore(recognizes(suggestion("X")))
        store.sync(); store.selectPlace("p1")
        server.rejectCreate = true
        val draft = capture(store)
        store.save(listOf(draft.id))
        wait("failure") { store.draft(draft.id)?.phase == Phase.Failed }
        assertEquals(1, photoFiles)
        server.rejectCreate = false
        store.save(listOf(draft.id))
        wait("retry") { store.state.drafts.isEmpty() }
    }

    @Test fun missingPhotoFailsVisiblyInsteadOfWaitingForever() = test {
        val store = makeStore(recognizes(suggestion("X")))
        store.sync(); store.selectPlace("p1")
        val draft = capture(store)
        File(folder.root, "photos").listFiles()!!.forEach { it.delete() }
        store.save(listOf(draft.id))
        wait("failure") { store.draft(draft.id)?.phase == Phase.Failed }
    }

    @Test fun severalItemsSplitAndSharePhoto() = test {
        val store = makeStore(recognizes(suggestion("A"), suggestion("B")))
        store.sync(); store.selectPlace("p1")
        capture(store, multiple = true)
        assertEquals(listOf("A", "B"), store.state.drafts.map { it.name })
        assertEquals(1, photoFiles)
        store.delete(store.state.drafts[0].id)
        assertEquals(1, photoFiles) // still used by B
        store.delete(store.state.drafts[0].id)
        assertEquals(0, photoFiles)
    }

    @Test fun autoSaveSkipsReview() = test {
        val store = makeStore(recognizes(suggestion("Tape")), autoSave = true)
        store.sync(); store.selectPlace("p1")
        store.addCaptured(byteArrayOf(1))
        store.finishCapture(false)
        wait("auto upload") { store.state.drafts.isEmpty() }
        assertEquals(1, server.created.size)
    }

    @Test fun aiProblemsNeverLoseThePhoto() = test {
        val draft = capture(makeStore({ _, _ -> throw AppError("boom") }))
        assertEquals(Phase.Review, draft.phase)
        assertTrue("boom" in draft.message!!)
        val manual = capture(makeStore())
        assertEquals(Phase.Review, manual.phase)
        assertNull(manual.message)
    }

    @Test fun offlineRecognitionStaysInLine() = test {
        val store = makeStore({ _, _ -> throw IOException("offline") })
        store.addCaptured(byteArrayOf(1))
        store.finishCapture(false)
        wait("message") { store.state.drafts.first().message != null }
        assertEquals(Phase.Recognizing, store.state.drafts.first().phase)
        store.settings.recognizerOverride = recognizes(suggestion("Later"))
        store.resume()
        wait("retry") { store.state.drafts.first().name == "Later" }
    }

    @Test fun unreadableStateIsKeptAside() = test {
        File(folder.root, "state.json").writeText("{broken")
        val photo = File(folder.root, "photos").apply { mkdirs() }.resolve("a.jpg").apply { writeText("x") }
        val store = makeStore()
        store.sync()
        assertTrue(photo.exists())
        assertEquals("{broken", folder.root.listFiles()!!.single { it.name.startsWith("state-") }.readText())
    }

    @Test fun waitsToBeAskedWhenRecognitionIsManual() = test {
        val store = makeStore(recognizes(suggestion("Drill")))
        store.settings.autoRecognize = false
        repeat(2) { store.addCaptured(byteArrayOf(1, 2)); store.finishCapture(false) }
        store.resume() // coming back to the app must not start it either
        delay(200)
        assertEquals(listOf(Phase.Review, Phase.Review), store.state.drafts.map { it.phase })
        store.recognize(store.unrecognizedDrafts.map { it.id })
        wait("names") { store.state.drafts.all { it.name == "Drill" } }
        assertEquals(2, store.state.drafts.size)
        assertTrue(store.unrecognizedDrafts.isEmpty())
    }

    @Test fun photosTakenWithoutAKeyCanBeRecognisedLater() = test {
        val store = makeStore()
        store.addCaptured(byteArrayOf(1, 2)); store.finishCapture(false)
        assertTrue(store.unrecognizedDrafts.isEmpty()) // nothing to ask yet
        store.settings.recognizerOverride = recognizes(suggestion("Drill"))
        assertEquals(1, store.unrecognizedDrafts.size)
    }

    @Test fun onePhotoPerItemSkipsDone() = test {
        val store = makeStore(recognizes(suggestion("Drill")))
        store.addCaptured(byteArrayOf(1, 2)) // still waiting for Done when the option is switched on
        store.settings.onePhotoPerItem = true
        store.addCaptured(byteArrayOf(1, 2))
        store.addCaptured(byteArrayOf(1, 2), multiple = true)
        assertEquals(1, store.state.captured.size)
        assertEquals(listOf(1, 1), store.state.drafts.map { it.photos.size })
        assertEquals(listOf(false, true), store.state.drafts.map { it.multiple })
        wait("names") { store.state.drafts.all { it.name == "Drill" } }
    }

    @Test fun worksWithoutAI() = test {
        val store = makeStore({ _, _ -> throw IOException("offline") })
        store.sync(); store.selectPlace("p1")
        store.addCaptured(byteArrayOf(1, 2)); store.finishCapture(false)
        wait("offline") { store.state.drafts[0].message != null }
        store.settings.useAI = false
        store.resume()
        assertEquals(Phase.Review, store.state.drafts[0].phase) // no longer waits for the AI
        assertNull(store.state.drafts[0].message)
        assertTrue(store.unrecognizedDrafts.isEmpty())

        val empty = store.addBlankDraft()
        store.discardBlankDrafts()
        assertNull(store.draft(empty))
        assertEquals(1, store.state.drafts.size) // the photo stays

        val blank = store.addBlankDraft()
        store.update(blank) { it.copy(name = "Rope") }
        store.discardBlankDrafts()
        store.update(store.state.drafts[0].id) { it.copy(name = "Lamp") }
        store.save(store.state.drafts.map { it.id })
        wait("upload") { store.state.drafts.isEmpty() }
        assertEquals(listOf("Lamp" to "p1", "Rope" to "p1"), server.created.map { it.item.name to it.item.placeID })
        assertNull(server.photos["i2"])
    }

    @Test fun answersInThePhonesLanguageUnlessToldOtherwise() = test {
        assertEquals("Polish (Poland)", phoneLanguage(Locale.forLanguageTag("pl-PL")))
        assertTrue("newTag in Polish" in RecognitionPrompt.text(RecognitionContext(listOf("Tools"), false, "Polish")))

        val asked = mutableListOf<String>()
        val store = makeStore({ _, context -> asked += context.language; emptyList() })
        capture(store)
        store.settings.aiLanguage = "Klingon"
        capture(store)
        assertEquals(listOf(phoneLanguage(), "Klingon"), asked)
    }

    /** No server set up, as after installing. */
    private fun makeStandalone() = makeStore().also { it.settings.backendOverride = null }

    private suspend fun addItem(store: AppStore, name: String, place: Place, tags: List<String> = emptyList()) {
        store.addCaptured(byteArrayOf(1, 2))
        val id = store.finishCapture(false)!!
        store.update(id) { it.copy(name = name, tags = tags, placeID = store.resolve(place.id)) }
        store.save(listOf(id))
        wait("saved") { store.draft(id) == null }
        delay(5) // "newest first" needs different times
    }

    @Test fun worksWithoutAServer() = test {
        val store = makeStandalone()
        assertEquals(BackendKind.Local, store.settings.backendKind)
        val garage = store.createPlace("Garage", null)
        val box = store.createPlace("Box", garage.id)
        addItem(store, "Młotek", box, listOf("Tools"))
        addItem(store, "Drill", garage)
        assertNull(store.syncError)

        // Everything is still there after a restart.
        val again = makeStandalone()
        again.sync()
        val backend = again.editableBackend!!
        suspend fun names(filter: ItemFilter = ItemFilter()) = backend.items(filter, 1).items.map { it.name }
        assertEquals(listOf("Drill", "Młotek"), names(ItemFilter(order = ItemOrder.Newest)))
        assertEquals(listOf("Młotek"), names(ItemFilter("TOOL mlo")))
        assertEquals(listOf("Młotek"), names(ItemFilter(tagID = again.state.tags.single().id)))
        val savedGarage = again.children(null).single()
        val savedBox = again.children(savedGarage.id).single()
        assertEquals(listOf("Drill"), names(ItemFilter(placeID = savedGarage.id)))
        val hammer = backend.items(ItemFilter(placeID = savedBox.id), 1).items.single()
        assertEquals(2, backend.photo(hammer.id, hammer.imageID!!).size)
        assertEquals(savedBox, again.placeForLink(again.label(savedBox.id)!!.url))
        assertNull(again.placeForLink("https://example.com"))

        // Change and delete.
        val draft = Draft(photos = emptyList(), name = "Hammer", quantity = 3, tags = listOf("New"), placeID = savedGarage.id)
        again.updateItem(hammer.id, draft)
        val changed = backend.itemDetail(hammer.id)
        assertEquals(listOf("Hammer", 3, listOf("New"), "Garage"), changed.item.run { listOf(name, quantity, tagNames, placeName) })
        assertEquals(1, changed.photoIDs.size)
        assertTrue(runCatching { again.deletePlace(savedGarage.id) }.exceptionOrNull() is AppError)
        again.deletePlace(savedBox.id)
        assertNull(again.place(savedBox.id))
        again.deleteItem(hammer.id)
        assertEquals(listOf("Drill"), names())
        assertEquals(1, File(folder.root, "library/photos").list()!!.size)
    }

    @Test fun movesFromThePhoneToAServer() = test {
        val store = makeStandalone()
        val shed = store.createPlace("Shed", null)
        val box = store.createPlace("Box", shed.id)
        addItem(store, "Rake", box, listOf("Tools", "Garden"))
        store.selectPlace(store.resolve(box.id))
        val link = store.label(box.id)!!.url
        store.addCaptured(byteArrayOf(1, 2)) // still being worked on during the switch
        val unfinished = store.finishCapture(false)!!

        server.offline = true
        store.settings.backendOverride = server
        store.useHomebox("https://box.example.com", "t", movingLibrary = true)
        wait("offline") { store.syncError != null && !store.isSyncing }
        assertEquals(2, store.state.drafts.size) // nothing is lost without a connection
        assertTrue(store.settings.library.contents().items.isEmpty())

        server.offline = false
        store.sync()
        wait("moved") { store.state.drafts.size == 1 }
        assertEquals(listOf("Garage", "Shed", "Box"), server.placesList.map { it.name })
        val moved = server.placesList[2]
        assertEquals(server.placesList[1].id, moved.parentID)
        assertEquals("Rake" to moved.id, server.created.single().item.run { name to placeID })
        assertEquals(listOf("Tools", "Garden"), server.tagsList.map { it.name })
        assertEquals(2, server.created.single().item.tagIDs.size)
        assertEquals(1, server.photos["i1"]?.size)
        assertEquals(moved.id, store.draft(unfinished)?.placeID)
        assertEquals(moved.id, store.currentPlace?.id)
        assertEquals(moved.id, store.placeForLink(link)?.id) // the printed label still works
    }

    @Test fun neverReplacesAnUnreadableLibrary() = test {
        val file = File(folder.root, "library/library.json").apply { parentFile!!.mkdirs(); writeText("broken") }
        val store = makeStandalone()
        store.createPlace("Garage", null)
        wait("error") { store.syncError != null }
        assertEquals("broken", file.readText())
        assertEquals(1, store.state.pendingPlaces.size)
    }

    @Test fun captureOptionsAreRemembered() {
        val prefs = MemoryPrefs()
        val first = settings(prefs)
        assertTrue(first.useAI && first.autoRecognize && !first.onePhotoPerItem)
        first.useAI = false
        first.autoRecognize = false
        first.onePhotoPerItem = true
        val second = settings(prefs)
        assertTrue(!second.useAI && !second.autoRecognize && second.onePhotoPerItem)
    }
}
