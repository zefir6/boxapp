import Foundation
import Testing
import UIKit
@testable import BoxApp

/// Swift Testing has a `Tag` too.
typealias Tag = BoxApp.Tag

/// In-memory server that can fail in the ways a phone in a basement sees.
actor FakeBackend {
    var placesList = [Place(id: "p1", name: "Garage", parentID: nil)]
    var tagsList = [Tag(id: "t1", name: "Tools")]
    var created: [(id: String, item: NewItem, at: Date)] = []
    var photos: [String: [String]] = [:]
    var offline = false
    var loseCreateResponse = false
    var failPhotoNumber: Int?
    var rejectCreate = false
    var rejectRename = false
    var moves: [String] = []
    var whileCreatingPlace: (@Sendable () async -> Void)?
    private var uploads = 0

    func set(offline: Bool) { self.offline = offline }
    func set(loseCreateResponse: Bool) { self.loseCreateResponse = loseCreateResponse }
    func set(failPhotoNumber: Int?) { self.failPhotoNumber = failPhotoNumber }
    func set(rejectCreate: Bool) { self.rejectCreate = rejectCreate }
    func set(rejectRename: Bool) { self.rejectRename = rejectRename }
    func set(whileCreatingPlace: @escaping @Sendable () async -> Void) { self.whileCreatingPlace = whileCreatingPlace }
    func check() throws { if offline { throw URLError(.notConnectedToInternet) } }

    func create(_ item: NewItem) throws -> String {
        try check()
        if rejectCreate { throw HTTPError(status: 422, message: "Validation Error") }
        let id = "i\(created.count + 1)"
        created.append((id, item, Date()))
        if loseCreateResponse { loseCreateResponse = false; throw URLError(.networkConnectionLost) }
        return id
    }
    func addPlace(_ name: String, _ parent: String?) async throws -> Place {
        try check()
        await whileCreatingPlace?()
        let place = Place(id: "p\(placesList.count + 1)", name: name, parentID: parent)
        placesList.append(place)
        return place
    }
    func renamePlace(_ id: String, _ name: String) throws {
        try check()
        if rejectRename { throw HTTPError(status: 422, message: "Validation Error") }
        guard let index = placesList.firstIndex(where: { $0.id == id }) else { throw HTTPError(status: 404, message: "Not Found") }
        placesList[index].name = name
    }
    /// Refuses loops like the real backend does.
    func movePlace(_ id: String, _ parent: String?) throws {
        try check()
        guard let index = placesList.firstIndex(where: { $0.id == id }) else { throw HTTPError(status: 404, message: "Not Found") }
        var next = parent
        while let current = next {
            if current == id { throw AppError("Loop") }
            guard let found = placesList.first(where: { $0.id == current }) else { throw HTTPError(status: 404, message: "Not Found") }
            next = found.parentID
        }
        placesList[index].parentID = parent
        moves.append(id)
    }
    func set(places: [Place]) { placesList = places }
    func addTag(_ name: String) throws -> Tag {
        try check()
        let tag = Tag(id: "t\(tagsList.count + 1)", name: name)
        tagsList.append(tag)
        return tag
    }
    func upload(_ name: String, _ id: String) throws {
        try check()
        uploads += 1
        if uploads == failPhotoNumber { throw URLError(.timedOut) }
        photos[id, default: []].append(name)
    }
}

struct FakeClient: InventoryBackend {
    let server: FakeBackend
    func verify() async throws -> String { "Fake" }
    func places() async throws -> [Place] { try await server.check(); return await server.placesList }
    func createPlace(name: String, parentID: String?) async throws -> Place { try await server.addPlace(name, parentID) }
    func renamePlace(id: String, name: String) async throws { try await server.renamePlace(id, name) }
    func movePlace(id: String, parentID: String?) async throws { try await server.movePlace(id, parentID) }
    func tags() async throws -> [Tag] { try await server.check(); return await server.tagsList }
    func createTag(name: String) async throws -> Tag { try await server.addTag(name) }
    func createItem(_ item: NewItem) async throws -> String { try await server.create(item) }
    func findItem(name: String, placeID: String, createdAfter: Date, excluding: Set<String>) async throws -> String? {
        try await server.check()
        return await server.created.first { $0.item.name == name && $0.item.placeID == placeID && $0.at > createdAfter && !excluding.contains($0.id) }?.id
    }
    func photoNames(itemID: String) async throws -> Set<String> { try await server.check(); return Set(await server.photos[itemID] ?? []) }
    func uploadPhoto(_ jpeg: Data, name: String, itemID: String, primary: Bool) async throws { try await server.upload(name, itemID) }
    func items(_ filter: ItemFilter, page: Int) async throws -> ItemPage { ItemPage(items: [], total: 0) }
    func itemDetail(id: String) async throws -> RemoteItemDetail { throw AppError("unused") }
    func photo(itemID: String, photoID: String) async throws -> Data { Data() }
    func webURL(itemID: String) -> URL? { nil }
    func webURL(placeID: String) -> URL? { URL(string: "https://fake.example/location/" + placeID) }
}

struct FakeRecognizer: ItemRecognizer {
    var result: Result<[Suggestion], any Error>
    func recognize(jpegs: [Data], context: RecognitionContext) async throws -> [Suggestion] { try result.get() }
}

actor AskedLanguages: ItemRecognizer {
    var languages: [String] = []
    func recognize(jpegs: [Data], context: RecognitionContext) async throws -> [Suggestion] {
        languages.append(context.language)
        return []
    }
}

@MainActor
func testPhoto() -> Data {
    UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).jpegData(withCompressionQuality: 0.8) { context in
        UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
    }
}

func suggestion(_ name: String, tags: [String] = [], newTag: String? = nil) -> Suggestion {
    Suggestion(name: name, description: "d", quantity: 2, tags: tags, newTag: newTag, manufacturer: "Acme", modelNumber: "")
}

@MainActor
struct StoreTests {
    let server = FakeBackend()
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)

    func makeStore(_ recognition: Result<[Suggestion], any Error>? = nil, autoSave: Bool = false) -> AppStore {
        let settings = AppSettings(defaults: UserDefaults(suiteName: UUID().uuidString)!, usesKeychain: false, library: directory.appending(path: "library"))
        settings.autoSave = autoSave
        settings.backendOverride = FakeClient(server: server)
        settings.recognizerOverride = recognition.map { FakeRecognizer(result: $0) }
        return AppStore(settings: settings, directory: directory)
    }

    func wait(_ what: Comment, until condition: () async -> Bool) async throws {
        for _ in 0..<300 { if await condition() { return }; try await Task.sleep(for: .milliseconds(10)) }
        Issue.record("Timed out: \(what)")
    }

    /// Captures photos, waits for the AI and returns the first draft.
    func capture(_ store: AppStore, photos: Int = 1, multiple: Bool = false) async throws -> Draft {
        for _ in 0..<photos { try await store.addCaptured(testPhoto()) }
        store.finishCapture(multiple: multiple)
        try await wait("review") { store.state.drafts.last?.phase != .recognizing }
        return try #require(store.state.drafts.last)
    }

    var photoFiles: Int { (try? FileManager.default.contentsOfDirectory(atPath: directory.appending(path: "photos").path).count) ?? 0 }

    @Test func labelNeedsServerContainer() async throws {
        let store = makeStore()
        let place = store.createPlace(name: "Box", parentID: nil)
        #expect(store.label(for: place.id) == nil)
        await store.sync()
        for _ in 0..<100 where store.label(for: place.id) == nil { try await Task.sleep(for: .milliseconds(20)) }
        let label = try #require(store.label(for: place.id))
        #expect(label.name == "Box" && label.url.absoluteString == "https://fake.example/location/" + store.resolve(place.id))
        #expect(!label.url.absoluteString.contains(Place.localPrefix))
    }

    @Test func fullFlowUploadsAndCleansUp() async throws {
        let store = makeStore(.success([suggestion("Hammer", tags: ["tools", "Invented"], newTag: "Hand tools")]))
        await store.sync()
        store.selectPlace("p1")
        let draft = try await capture(store, photos: 2)
        #expect(draft.name == "Hammer")
        #expect(draft.tags == ["Tools"])                 // matched case-insensitively, unknown ones dropped
        #expect(draft.suggestedTag == "Hand tools")      // new tags need the user's consent
        store.save([draft.id])
        try await wait("upload") { store.state.drafts.isEmpty }
        let created = await server.created
        #expect(created.count == 1)
        #expect(created[0].item.tagIDs == ["t1"] && created[0].item.quantity == 2 && created[0].item.placeID == "p1")
        #expect(await server.photos["i1"]?.count == 2)
        #expect(photoFiles == 0)
    }

    @Test func offlineContainerAndItemSyncLater() async throws {
        let store = makeStore(.success([suggestion("Drill")]))
        await store.sync()
        await server.set(offline: true)
        let shelf = store.createPlace(name: "Shelf", parentID: "p1")
        let box = store.createPlace(name: "Box", parentID: shelf.id)
        store.selectPlace(box.id)
        #expect(store.path(box.id) == "Garage › Shelf › Box")
        let draft = try await capture(store)
        store.save([draft.id])
        await store.sync()
        try await wait("idle") { !store.isSyncing }
        #expect(store.draft(draft.id)?.phase == .queued)
        #expect(store.syncError != nil)

        await server.set(offline: false)
        await store.sync()
        try await wait("upload") { store.state.drafts.isEmpty }
        let places = await server.placesList
        #expect(places.map(\.name) == ["Garage", "Shelf", "Box"])
        #expect(places[2].parentID == places[1].id)
        #expect(await server.created.first?.item.placeID == places[2].id)
        #expect(store.currentPlace?.id == places[2].id)
        #expect(store.path(box.id) == "Garage › Shelf › Box") // old local id still resolves
        #expect(store.syncError == nil)
    }

    @Test func offlineRenameSyncsAfterRestart() async throws {
        var store = makeStore()
        await store.sync()
        await server.set(offline: true)
        store.renamePlace("p1", to: "  ")
        #expect(store.path("p1") == "Garage")
        let box = store.createPlace(name: "Box", parentID: "p1")
        store.renamePlace("p1", to: " Shed ")
        store.renamePlace(box.id, to: "Crate")
        #expect(store.path(box.id) == "Shed › Crate")
        try await wait("failed sync") { store.syncError != nil && !store.isSyncing }
        store = makeStore()
        #expect(store.path(box.id) == "Shed › Crate")
        await server.set(offline: false)
        await store.sync()
        #expect(await server.placesList.map(\.name) == ["Shed", "Crate"])
        #expect(store.state.renames?.isEmpty == true && store.syncError == nil)
    }

    @Test func refusedRenameRestoresName() async throws {
        let store = makeStore()
        await store.sync()
        await server.set(rejectRename: true)
        store.renamePlace("p1", to: "Shed")
        #expect(store.place("p1")?.name == "Shed")
        try await wait("refusal") { store.syncError != nil && !store.isSyncing }
        #expect(store.place("p1")?.name == "Garage")
        #expect(store.syncError?.contains("Shed") == true)
    }

    @Test func renameWhileContainerIsBeingCreated() async throws {
        let store = makeStore()
        await store.sync()
        await server.set(whileCreatingPlace: { @MainActor in
            if let pending = store.state.pendingPlaces.first { store.renamePlace(pending.id, to: "Crate") }
        })
        let box = store.createPlace(name: "Box", parentID: nil)
        try await wait("rename") { await server.placesList.map(\.name) == ["Garage", "Crate"] }
        #expect(store.place(box.id)?.name == "Crate")
    }

    @Test func offlineMovesSyncAfterRestart() async throws {
        await server.set(places: [Place(id: "a", name: "A"), Place(id: "b", name: "B", parentID: "a"), Place(id: "c", name: "C", parentID: "b"),
                                  Place(id: "d", name: "D")])
        var store = makeStore()
        await store.sync()
        store.movePlace("a", to: "c") // would be inside itself
        store.movePlace("a", to: "a")
        #expect(store.path("c") == "A › B › C" && store.state.moves == nil)

        await server.set(offline: true)
        let box = store.createPlace(name: "Box", parentID: "a")
        let shelf = store.createPlace(name: "Shelf", parentID: nil)
        store.movePlace(box.id, to: shelf.id) // now the later one has to be created first
        store.movePlace("d", to: box.id)
        // Turn the nesting inside out; sent in another order this would form a loop.
        store.movePlace("c", to: nil); store.movePlace("b", to: "c"); store.movePlace("a", to: "b")
        try await wait("failed sync") { store.syncError != nil && !store.isSyncing }
        store = makeStore()
        #expect(store.path("a") == "C › B › A" && store.path("d") == "Shelf › Box › D")
        await server.set(offline: false)
        await store.sync()
        #expect(store.syncError == nil && store.state.moves?.isEmpty == true)
        #expect(await server.moves.filter { $0 != "d" } == ["c", "b", "a"])
        store = makeStore()
        await store.sync()
        #expect(store.path("a") == "C › B › A" && store.path("d") == "Shelf › Box › D")
    }

    @Test func refusedMoveGoesBackButOthersContinue() async throws {
        await server.set(places: [Place(id: "a", name: "A"), Place(id: "b", name: "B"), Place(id: "c", name: "C")])
        let store = makeStore()
        await store.sync()
        await server.set(offline: true)
        store.movePlace("a", to: "b")
        store.movePlace("c", to: "b")
        store.renamePlace("c", to: "C2")
        try await wait("failed sync") { store.syncError != nil && !store.isSyncing }
        // Meanwhile someone else put B into A.
        await server.set(places: [Place(id: "a", name: "A"), Place(id: "b", name: "B", parentID: "a"), Place(id: "c", name: "C")])
        await server.set(offline: false)
        await store.sync()
        #expect(store.syncError?.contains("“A”") == true)
        #expect(store.path("c") == "A › B › C2" && store.state.moves?.isEmpty == true)
    }

    @Test func moveWhileContainerIsBeingCreated() async throws {
        let store = makeStore()
        await store.sync()
        await server.set(whileCreatingPlace: { @MainActor in
            if let pending = store.state.pendingPlaces.first { store.movePlace(pending.id, to: nil) }
        })
        let box = store.createPlace(name: "Box", parentID: "p1")
        try await wait("move") { await server.moves.count == 1 }
        #expect(store.path(box.id) == "Box")
        #expect(await server.placesList.last?.parentID == nil)
    }

    @Test func loadsStateOfEarlierVersion() throws {
        var old = AppStore.State()
        old.places = [Place(id: "p1", name: "Garage", parentID: nil)]
        let data = try JSONEncoder().encode(old)
        #expect(!String(decoding: data, as: UTF8.self).contains("renames") && !String(decoding: data, as: UTF8.self).contains("moves")) // so this is what earlier versions wrote
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appending(path: "state.json"))
        #expect(makeStore().place("p1")?.name == "Garage")
    }

    @Test func lostCreateResponseDoesNotDuplicate() async throws {
        let store = makeStore(.success([suggestion("Saw")]))
        await store.sync(); store.selectPlace("p1")
        await server.set(loseCreateResponse: true)
        let draft = try await capture(store)
        store.save([draft.id])
        try await wait("first attempt") { store.syncError != nil && !store.isSyncing }
        await store.sync()
        try await wait("second attempt") { store.state.drafts.isEmpty }
        #expect(await server.created.count == 1)
        #expect(await server.photos["i1"]?.count == 1)
    }

    @Test func interruptedPhotoUploadResumesAfterRestart() async throws {
        var store = makeStore(.success([suggestion("Lamp")]))
        await store.sync(); store.selectPlace("p1")
        await server.set(failPhotoNumber: 2)
        let draft = try await capture(store, photos: 3)
        store.save([draft.id])
        try await wait("first attempt") { store.syncError != nil && !store.isSyncing }
        store = makeStore()
        await store.sync()
        #expect(store.state.drafts.isEmpty)
        #expect(await server.created.count == 1)
        #expect(await server.photos["i1"]?.sorted() == draft.photos.sorted())
    }

    @Test func identicalItemsStaySeparate() async throws {
        let store = makeStore(.success([suggestion("Cable")]))
        await store.sync(); store.selectPlace("p1")
        let first = try await capture(store)
        store.save([first.id])
        try await wait("first") { store.state.drafts.isEmpty }
        await server.set(loseCreateResponse: true)
        let second = try await capture(store)
        store.save([second.id])
        try await wait("second attempt") { store.syncError != nil && !store.isSyncing }
        await store.sync()
        try await wait("second") { store.state.drafts.isEmpty }
        #expect(await server.created.count == 2)
        #expect(await server.photos.count == 2)
    }

    @Test func rejectedItemIsKeptAndDoesNotBlockOthers() async throws {
        let store = makeStore(.success([suggestion("X")]))
        await store.sync(); store.selectPlace("p1")
        await server.set(rejectCreate: true)
        let draft = try await capture(store)
        store.save([draft.id])
        try await wait("failure") { store.draft(draft.id)?.phase == .failed }
        #expect(photoFiles == 1)
        await server.set(rejectCreate: false)
        store.save([draft.id])
        try await wait("retry") { store.state.drafts.isEmpty }
    }

    @Test func severalItemsSplitAndSharePhoto() async throws {
        let store = makeStore(.success([suggestion("A"), suggestion("B")]))
        await store.sync(); store.selectPlace("p1")
        _ = try await capture(store, multiple: true)
        #expect(store.state.drafts.map(\.name) == ["A", "B"])
        #expect(photoFiles == 1)
        store.delete(store.state.drafts[0].id)
        #expect(photoFiles == 1) // still used by B
        store.delete(store.state.drafts[0].id)
        #expect(photoFiles == 0)
    }

    @Test func autoSaveSkipsReview() async throws {
        let store = makeStore(.success([suggestion("Tape")]), autoSave: true)
        await store.sync(); store.selectPlace("p1")
        try await store.addCaptured(testPhoto())
        store.finishCapture(multiple: false)
        try await wait("auto upload") { store.state.drafts.isEmpty }
        #expect(await server.created.count == 1)
    }

    @Test func aiProblemsNeverLoseThePhoto() async throws {
        let failing = makeStore(.failure(AppError("boom")))
        let draft = try await capture(failing)
        #expect(draft.phase == .review && draft.message?.contains("boom") == true)

        let without = makeStore()
        let manual = try await capture(without)
        #expect(manual.phase == .review && manual.message == nil)
    }

    @Test func offlineRecognitionStaysInLine() async throws {
        let store = makeStore(.failure(URLError(.notConnectedToInternet)))
        try await store.addCaptured(testPhoto())
        store.finishCapture(multiple: false)
        try await wait("message") { store.state.drafts.first?.message != nil }
        #expect(store.state.drafts.first?.phase == .recognizing)
        store.settings.recognizerOverride = FakeRecognizer(result: .success([suggestion("Later")]))
        store.resume()
        try await wait("retry") { store.state.drafts.first?.name == "Later" }
    }

    @Test func waitsToBeAskedWhenRecognitionIsManual() async throws {
        let store = makeStore(.success([suggestion("Drill")]))
        store.settings.autoRecognize = false
        for _ in 0..<2 {
            try await store.addCaptured(testPhoto())
            store.finishCapture(multiple: false)
        }
        store.resume() // coming back to the app must not start it either
        try await Task.sleep(for: .milliseconds(200))
        #expect(store.state.drafts.map(\.phase) == [.review, .review])
        #expect(store.unrecognizedDrafts.count == 2)
        store.recognize(store.unrecognizedDrafts.map(\.id))
        for _ in 0..<300 where store.state.drafts.contains(where: { $0.name.isEmpty }) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(store.state.drafts.map(\.name) == ["Drill", "Drill"])
        #expect(store.unrecognizedDrafts.isEmpty)
    }

    @Test func photosTakenWithoutAKeyCanBeRecognisedLater() async throws {
        let store = makeStore()
        try await store.addCaptured(testPhoto())
        store.finishCapture(multiple: false)
        #expect(store.unrecognizedDrafts.isEmpty) // nothing to ask yet
        store.settings.recognizerOverride = FakeRecognizer(result: .success([suggestion("Drill")]))
        #expect(store.unrecognizedDrafts.count == 1)
    }

    @Test func onePhotoPerItemSkipsDone() async throws {
        let store = makeStore(.success([suggestion("Drill")]))
        try await store.addCaptured(testPhoto()) // still waiting for Done when the option is switched on
        store.settings.onePhotoPerItem = true
        try await store.addCaptured(testPhoto())
        try await store.addCaptured(testPhoto(), multiple: true)
        #expect(store.state.captured.count == 1)
        #expect(store.state.drafts.map(\.photos.count) == [1, 1])
        #expect(store.state.drafts.map(\.multiple) == [false, true])
        for _ in 0..<300 where store.state.drafts.contains(where: { $0.name.isEmpty }) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(store.state.drafts.map(\.name) == ["Drill", "Drill"])
    }

    @Test func worksWithoutAI() async throws {
        let store = makeStore(.failure(URLError(.notConnectedToInternet)))
        await store.sync(); store.selectPlace("p1")
        try await store.addCaptured(testPhoto())
        store.finishCapture(multiple: false)
        for _ in 0..<300 where store.state.drafts[0].message == nil { try await Task.sleep(for: .milliseconds(10)) }
        store.settings.useAI = false
        store.resume()
        #expect(store.state.drafts[0].phase == .review) // no longer waits for the AI
        #expect(store.state.drafts[0].message == nil)
        #expect(store.unrecognizedDrafts.isEmpty)

        let empty = store.addBlankDraft()
        store.discardBlankDrafts()
        #expect(store.draft(empty) == nil)
        #expect(store.state.drafts.count == 1) // the photo stays

        let blank = store.addBlankDraft()
        store.update(blank) { $0.name = "Rope" }
        store.discardBlankDrafts()
        store.update(store.state.drafts[0].id) { $0.name = "Lamp" }
        store.save(store.state.drafts.map(\.id))
        for _ in 0..<300 where !store.state.drafts.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let created = await server.created
        #expect(created.map(\.item.name) == ["Lamp", "Rope"])
        #expect(created.map(\.item.placeID) == ["p1", "p1"])
        #expect(await server.photos["i2"] == nil)
    }

    @Test func answersInThePhonesLanguageUnlessToldOtherwise() async throws {
        #expect(RecognitionContext.phoneLanguage(["pl-PL", "en-US"]) == "Polish (Poland)")
        #expect(RecognitionContext.phoneLanguage([]) == "English")
        let context = RecognitionContext(existingTags: ["Tools"], multiple: false, language: "Polish (Poland)")
        #expect(RecognitionPrompt.text(context).contains("newTag in Polish (Poland)"))

        let store = makeStore()
        let asked = AskedLanguages()
        store.settings.recognizerOverride = asked
        for (index, language) in ["", "Klingon"].enumerated() {
            store.settings.aiLanguage = language
            try await store.addCaptured(testPhoto())
            store.finishCapture(multiple: false)
            for _ in 0..<300 where await asked.languages.count == index { try await Task.sleep(for: .milliseconds(10)) }
        }
        #expect(await asked.languages == [RecognitionContext.phoneLanguage(), "Klingon"])
    }

    /// No server set up, as after installing.
    func makeStandalone() -> AppStore {
        let store = makeStore()
        store.settings.backendOverride = nil
        return store
    }

    func addItem(_ store: AppStore, _ name: String, tags: [String] = [], in place: Place) async throws {
        try await store.addCaptured(testPhoto())
        let id = try #require(store.finishCapture(multiple: false))
        store.update(id) { $0.name = name; $0.tags = tags; $0.placeID = store.resolve(place.id) }
        store.save([id])
        try await wait("saved") { store.draft(id) == nil }
    }

    @Test func worksWithoutAServer() async throws {
        let store = makeStandalone()
        #expect(store.settings.backendKind == .local && store.settings.isConnected)
        let garage = store.createPlace(name: "Garage", parentID: nil)
        let box = store.createPlace(name: "Box", parentID: garage.id)
        try await addItem(store, "Młotek", tags: ["Tools"], in: box)
        try await addItem(store, "Drill", in: garage)
        #expect(store.syncError == nil)

        // Everything is still there after a restart.
        let again = makeStandalone()
        await again.sync()
        let backend = try #require(again.editableBackend)
        #expect(again.children(of: nil).map(\.name) == ["Garage"])
        func names(_ filter: ItemFilter) async throws -> [String] { try await backend.items(filter, page: 1).items.map(\.name) }
        #expect(try await names(ItemFilter(order: .newest)) == ["Drill", "Młotek"])
        #expect(try await names(ItemFilter(query: "TOOL mło")) == ["Młotek"])
        #expect(try await names(ItemFilter(tagID: again.state.tags[0].id)) == ["Młotek"])
        let savedGarage = try #require(again.children(of: nil).first), savedBox = try #require(again.children(of: savedGarage.id).first)
        #expect(try await names(ItemFilter(placeID: savedGarage.id)) == ["Drill"])
        let hammer = try await backend.items(ItemFilter(placeID: savedBox.id), page: 1).items[0]
        #expect(try await !backend.photo(itemID: hammer.id, photoID: #require(hammer.imageID)).isEmpty)
        let label = try #require(again.label(for: savedBox.id))
        #expect(again.place(link: label.url)?.id == savedBox.id)

        // Change and delete.
        var draft = ItemEditor(detail: try await backend.itemDetail(id: hammer.id)).draft
        #expect(draft.placeID == savedBox.id && draft.tags == ["Tools"])
        draft.name = "Hammer"; draft.quantity = 3; draft.tags = ["New"]; draft.placeID = savedGarage.id
        try await again.updateItem(hammer.id, from: draft)
        let changed = try await backend.itemDetail(id: hammer.id)
        #expect(changed.item.name == "Hammer" && changed.item.quantity == 3 && changed.item.tagNames == ["New"] && changed.item.placeName == "Garage")
        #expect(changed.photoIDs.count == 1)
        await #expect(throws: AppError.self) { try await again.deletePlace(savedGarage.id) }
        try await again.deletePlace(savedBox.id)
        #expect(again.place(savedBox.id) == nil)
        try await again.deleteItem(hammer.id)
        #expect(try await names(ItemFilter()) == ["Drill"])
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.appending(path: "library/photos").path)
        #expect(files.count == 1)
    }

    @Test func movesFromThePhoneToAServer() async throws {
        let store = makeStandalone()
        let shed = store.createPlace(name: "Shed", parentID: nil)
        let box = store.createPlace(name: "Box", parentID: shed.id)
        try await addItem(store, "Rake", tags: ["Tools", "Garden"], in: box)
        store.selectPlace(store.resolve(box.id))
        let link = try #require(store.label(for: box.id)).url
        try await store.addCaptured(testPhoto()) // still being worked on during the switch
        let unfinished = try #require(store.finishCapture(multiple: false))

        await server.set(offline: true)
        store.settings.backendOverride = FakeClient(server: server)
        try await store.useHomebox(url: "https://box.example.com", token: "t", movingLibrary: true)
        try await wait("offline") { store.syncError != nil && !store.isSyncing }
        #expect(store.state.drafts.count == 2) // nothing is lost without a connection
        #expect(try await store.settings.library.contents().items.isEmpty)

        await server.set(offline: false)
        await store.sync()
        try await wait("moved") { store.state.drafts.count == 1 }
        let places = await server.placesList, created = await server.created, tags = await server.tagsList
        #expect(places.map(\.name) == ["Garage", "Shed", "Box"])
        #expect(places[2].parentID == places[1].id)
        #expect(created.map(\.item.name) == ["Rake"] && created[0].item.placeID == places[2].id)
        #expect(Set(created[0].item.tagIDs) == Set(tags.map(\.id)) && tags.map(\.name) == ["Tools", "Garden"])
        #expect(await server.photos["i1"]?.count == 1)
        #expect(store.draft(unfinished)?.placeID == places[2].id)
        #expect(store.currentPlace?.id == places[2].id)
        #expect(store.place(link: link)?.id == places[2].id) // the printed label still works
    }

    @Test func neverReplacesAnUnreadableLibrary() async throws {
        let folder = directory.appending(path: "library"), file = folder.appending(path: "library.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("broken".utf8).write(to: file)
        let store = makeStandalone()
        store.createPlace(name: "Garage", parentID: nil)
        try await wait("error") { store.syncError != nil }
        #expect(try String(contentsOf: file, encoding: .utf8) == "broken")
        #expect(store.state.pendingPlaces.count == 1)
    }

    @Test func captureOptionsAreRemembered() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let first = AppSettings(defaults: defaults, usesKeychain: false)
        #expect(first.useAI && first.autoRecognize && !first.onePhotoPerItem)
        first.useAI = false
        first.autoRecognize = false
        first.onePhotoPerItem = true
        let second = AppSettings(defaults: defaults, usesKeychain: false)
        #expect(!second.useAI && !second.autoRecognize && second.onePhotoPerItem)
    }
}
