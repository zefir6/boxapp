import Foundation
import Network
import Observation
import UIKit

/// App state: the place tree, drafts and their journey photo -> AI -> review -> server.
/// Everything is persisted, so capturing works offline and survives restarts.
@MainActor @Observable
final class AppStore {
    struct State: Codable {
        var places: [Place] = []
        var pendingPlaces: [Place] = []
        /// New names by server id, not yet sent. Optional so that files saved by earlier versions still load.
        var renames: [String: String]?
        /// New parents by server id, not yet sent; empty for the top level.
        var moves: [String: String]?
        /// Current ids of containers that were moved from this phone to a server, by their old id.
        var links: [String: String]?
        var tags: [Tag] = []
        var drafts: [Draft] = []
        var captured: [String] = []
        var currentPlaceID: String?
        var recentPlaceIDs: [String] = []
        var createdItemIDs: [String] = []
        var lastSync: Date?
    }

    let settings: AppSettings
    let photos: PhotoStore
    private(set) var state = State() { didSet { persist() } }
    private(set) var isSyncing = false
    private(set) var uploadingID: UUID?
    private(set) var syncError: String?
    /// Grows with every finished upload or rename, so lists of server items know when to reload.
    private(set) var uploadedCount = 0

    private let stateURL: URL
    private var syncRequested = false
    private var recognizing: Set<UUID> = []
    /// Local container ids replaced by server ids in this session, for views still holding the old one.
    private var resolvedIDs: [String: String] = [:]
    private var monitor: NWPathMonitor?

    init(settings: AppSettings, directory: URL = .applicationSupportDirectory.appending(path: "BoxApp")) {
        self.settings = settings
        photos = PhotoStore(directory: directory.appending(path: "photos"))
        stateURL = directory.appending(path: "state.json")
        if let data = try? Data(contentsOf: stateURL) {
            if let saved = try? JSONDecoder().decode(State.self, from: data) {
                state = saved
            } else {
                // Keep an unreadable file (and its photos) instead of overwriting unsaved items.
                try? FileManager.default.moveItem(at: stateURL, to: directory.appending(path: "state-\(Int(Date().timeIntervalSince1970)).json"))
                return
            }
        }
        photos.deleteAll(except: usedPhotos)
    }

    private func persist() {
        do { try JSONEncoder().encode(state).write(to: stateURL, options: .atomic) } catch {
            syncError = "Could not save on this device: \(error.localizedDescription)"
        }
    }

    /// Call when the app comes to the foreground.
    func resume() {
        if monitor == nil {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] path in
                guard path.status == .satisfied else { return }
                Task { @MainActor in self?.kick() }
            }
            monitor.start(queue: .global(qos: .utility))
            self.monitor = monitor
        }
        kick()
    }

    private func kick() {
        recognizeWaiting()
        Task { await sync() }
    }

    // MARK: Places

    var places: [Place] { state.places + state.pendingPlaces }

    func resolve(_ id: String) -> String { resolvedIDs[id] ?? id }

    func place(_ id: String?) -> Place? {
        guard let id = id.map(resolve) else { return nil }
        return places.first { $0.id == id }
    }

    var currentPlace: Place? { place(state.currentPlaceID) }

    func children(of id: String?) -> [Place] {
        let id = id.map(resolve)
        return places.filter { $0.parentID == id }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// "Garage › Shelf › Box 3"
    func path(_ id: String?) -> String {
        var names: [String] = [], seen: Set<String> = [], next = place(id)
        while let place = next, seen.insert(place.id).inserted {
            names.insert(place.name, at: 0)
            next = self.place(place.parentID)
        }
        return names.joined(separator: " › ")
    }

    /// All places depth first, for an indented list.
    var placeTree: [(place: Place, depth: Int)] {
        var result: [(Place, Int)] = []
        func walk(_ parent: String?, _ depth: Int) {
            for place in children(of: parent) {
                result.append((place, depth))
                if depth < 20 { walk(place.id, depth + 1) }
            }
        }
        walk(nil, 0)
        return result
    }

    var recentPlaces: [Place] { state.recentPlaceIDs.compactMap(place) }

    func selectPlace(_ id: String?) {
        state.currentPlaceID = id
        if let id { noteRecent(id) }
    }

    private func noteRecent(_ id: String) {
        state.recentPlaceIDs = Array(([id] + state.recentPlaceIDs.filter { $0 != id }).prefix(4))
    }

    /// Available immediately, even offline; the server learns about it on the next sync.
    @discardableResult
    func createPlace(name: String, parentID: String?) -> Place {
        let place = Place(id: Place.localPrefix + UUID().uuidString, name: name.trimmed.clipped(255), parentID: parentID.map(resolve))
        state.pendingPlaces.append(place)
        Task { await sync() }
        return place
    }

    /// Visible immediately, even offline; the server learns about it on the next sync.
    func renamePlace(_ id: String, to name: String) {
        let name = name.trimmed.clipped(255)
        guard let place = place(id), !name.isEmpty, name != place.name else { return }
        var next = state
        if let index = next.pendingPlaces.firstIndex(where: { $0.id == place.id }) {
            next.pendingPlaces[index].name = name
        } else {
            next.renames = (next.renames ?? [:]).merging([place.id: name]) { $1 }
            next.applyEdits()
        }
        state = next
        Task { await sync() }
    }

    /// True for the container itself and everything it is in, directly or not.
    func isInside(_ id: String?, _ container: String?) -> Bool {
        guard let container = container.map(resolve) else { return false }
        return state.chain(id.map(resolve)).contains(container)
    }

    /// Moves a container with its contents, like `renamePlace`. Nil means the top level.
    func movePlace(_ id: String, to parentID: String?) {
        let parent = parentID.map(resolve)
        guard let place = place(id), place.parentID != parent, parent == nil || self.place(parent) != nil,
              !isInside(parent, place.id) else { return }
        var next = state
        if let index = next.pendingPlaces.firstIndex(where: { $0.id == place.id }) {
            next.pendingPlaces[index].parentID = parent
        } else {
            next.moves = (next.moves ?? [:]).merging([place.id: parent ?? ""]) { $1 }
            next.applyEdits()
        }
        state = next
        Task { await sync() }
    }

    /// Nil until the container is on the server, because its QR code points there.
    func label(for id: String) -> PlaceLabel? {
        guard let place = place(id), !place.isLocal, let url = settings.backend?.webURL(placeID: place.id) else { return nil }
        return PlaceLabel(name: place.name, location: path(place.parentID), url: url)
    }

    // MARK: Capturing

    /// Keeps a photo for the current item, or makes it an item right away if the user chose one photo per item.
    func addCaptured(_ data: Data, multiple: Bool = false) async throws {
        let name = try await photos.add(data)
        if settings.onePhotoPerItem { addDraft([name], multiple: multiple) } else { state.captured.append(name) }
    }

    func removeCaptured(_ name: String) {
        state.captured.removeAll { $0 == name }
        photos.delete(name)
    }

    /// Turns the captured photos into a draft. The camera is free again right away.
    @discardableResult func finishCapture(multiple: Bool) -> UUID? {
        state.captured.isEmpty ? nil : addDraft(state.captured, multiple: multiple)
    }

    /// An item without a photo, for the user to fill in.
    func addBlankDraft() -> UUID { addDraft([], multiple: false) }

    /// Drops blank items the user opened but did not fill in.
    func discardBlankDrafts() {
        for draft in state.drafts where draft.phase == .review && draft.isBlank { delete(draft.id) }
    }

    /// Puts a new item into the inbox and hands it to the AI, unless the user wants to start that themselves.
    @discardableResult private func addDraft(_ photos: [String], multiple: Bool) -> UUID {
        var draft = Draft(photos: photos, placeID: state.currentPlaceID, multiple: multiple)
        if photos.isEmpty || settings.recognizer == nil || !settings.autoRecognize { draft.phase = .review }
        var next = state
        next.captured.removeAll(where: photos.contains)
        next.drafts.append(draft)
        state = next
        recognizeWaiting()
        return draft.id
    }

    // MARK: Drafts

    func draft(_ id: UUID) -> Draft? { state.drafts.first { $0.id == id } }

    func update(_ id: UUID, _ change: (inout Draft) -> Void) {
        guard let index = state.drafts.firstIndex(where: { $0.id == id }) else { return }
        var draft = state.drafts[index]
        change(&draft)
        if draft != state.drafts[index] { state.drafts[index] = draft }
    }

    var readyDrafts: [Draft] { state.drafts.filter { $0.phase == .review && $0.canSave } }

    func save(_ ids: [UUID]) {
        for id in ids {
            guard let draft = draft(id), draft.canSave, id != uploadingID else { continue }
            if let place = draft.placeID { noteRecent(place) }
            update(id) { $0.phase = .queued; $0.message = nil }
        }
        Task { await sync() }
    }

    func delete(_ id: UUID) {
        guard id != uploadingID, let draft = draft(id) else { return }
        state.drafts.removeAll { $0.id == id }
        releasePhotos(draft.photos)
    }

    private var usedPhotos: Set<String> { Set(state.drafts.flatMap(\.photos) + state.captured) }

    /// Drafts split from one photo share files, so delete only what nobody uses any more.
    private func releasePhotos(_ names: [String]) {
        let used = usedPhotos
        for name in names where !used.contains(name) { photos.delete(name) }
    }

    // MARK: AI

    /// Items the AI could still name: never sent, or it failed.
    var unrecognizedDrafts: [Draft] {
        settings.recognizer == nil ? [] : state.drafts.filter { $0.phase == .review && $0.name.trimmed.isEmpty && !$0.photos.isEmpty }
    }

    func recognize(_ ids: [UUID]) {
        for id in ids { update(id) { $0.phase = .recognizing; $0.message = nil } }
        recognizeWaiting()
    }

    /// Starts recognition for waiting drafts, a few at a time.
    private func recognizeWaiting() {
        guard let recognizer = settings.recognizer else {
            for draft in state.drafts where draft.phase == .recognizing {
                update(draft.id) { $0.phase = .review; $0.message = nil }
            }
            return
        }
        for draft in state.drafts where draft.phase == .recognizing && !recognizing.contains(draft.id) {
            guard recognizing.count < 3 else { return }
            recognizing.insert(draft.id)
            Task { await recognize(draft, with: recognizer) }
        }
    }

    private func recognize(_ draft: Draft, with recognizer: any ItemRecognizer) async {
        let background = BackgroundTime()
        defer { background.end() }
        do {
            let language = settings.aiLanguage.trimmed
            let context = RecognitionContext(existingTags: state.tags.map(\.name), multiple: draft.multiple,
                                             language: language.isEmpty ? RecognitionContext.phoneLanguage() : language)
            let suggestions = try await recognizer.recognize(jpegs: await photos.loadForAI(draft.photos), context: context)
            apply(suggestions, to: draft.id)
        } catch {
            recognizing.remove(draft.id)
            guard self.draft(draft.id)?.phase == .recognizing else { return }
            // Stay in line while offline or suspended; resume() tries again.
            if error.isConnectivity || error.isCancelled {
                update(draft.id) { $0.message = "Waiting for connection" }
                return
            }
            update(draft.id) { $0.phase = .review; $0.message = "AI: \(error.localizedDescription)" }
        }
        recognizing.remove(draft.id)
        recognizeWaiting()
    }

    private func apply(_ suggestions: [Suggestion], to id: UUID) {
        // The user may have deleted or saved the draft in the meantime; their version wins.
        guard let index = state.drafts.firstIndex(where: { $0.id == id }), state.drafts[index].phase == .recognizing else { return }
        let original = state.drafts[index]
        guard !suggestions.isEmpty else {
            update(id) { $0.phase = .review; $0.message = "The AI did not recognise anything" }
            return
        }
        let used = original.multiple ? suggestions : Array(suggestions.prefix(1))
        let filled = used.enumerated().map { offset, suggestion in
            var draft = original
            if offset > 0 { draft.id = UUID() }
            fill(&draft, from: suggestion)
            return draft
        }
        var next = state
        next.drafts.replaceSubrange(index...index, with: filled)
        state = next
        if settings.autoSave { save(filled.map(\.id)) }
    }

    /// Fills only what the user has not typed already.
    private func fill(_ draft: inout Draft, from suggestion: Suggestion) {
        if draft.name.trimmed.isEmpty { draft.name = suggestion.name.trimmed.clipped(255) }
        if draft.details.isEmpty { draft.details = suggestion.description.trimmed.clipped(1000) }
        if draft.manufacturer.isEmpty { draft.manufacturer = suggestion.manufacturer.trimmed }
        if draft.modelNumber.isEmpty { draft.modelNumber = suggestion.modelNumber.trimmed }
        if draft.quantity == 1 { draft.quantity = max(1, suggestion.quantity) }
        if draft.tags.isEmpty {
            draft.tags = state.tags.map(\.name).filter { tag in suggestion.tags.contains { $0.matches(tag) } }
        }
        if let new = suggestion.newTag?.trimmed, !new.isEmpty {
            if let known = state.tags.first(where: { $0.name.matches(new) }) {
                if !draft.tags.contains(known.name) { draft.tags.append(known.name) }
            } else {
                draft.suggestedTag = new
            }
        }
        draft.phase = .review
        draft.message = nil
    }

    // MARK: Sync

    /// Stores everything on this phone from now on. What is on the server stays there.
    func useThisPhone() {
        settings.setLocal()
        connectionChanged()
    }

    /// Switches to a Homebox server. With `movingLibrary`, everything kept on this phone goes there through the inbox, so
    /// it survives a lost connection like any other upload.
    func useHomebox(url: String, token: String, movingLibrary: Bool) async throws {
        var moved: LocalBackend.Contents?
        if movingLibrary {
            let contents = try await settings.library.contents()
            try await settings.library.copyPhotos(of: contents, to: photos.directory)
            moved = contents
        }
        while isSyncing { try await Task.sleep(for: .milliseconds(50)) }
        settings.setConnection(url: url, token: token)
        connectionChanged(adding: moved)
        if let moved { try await settings.library.remove(moved) }
    }

    /// Forgets cached server data after switching servers. Drafts and containers that were not sent yet stay.
    func connectionChanged(adding library: LocalBackend.Contents? = nil) {
        func pendingID(_ id: String) -> String { Place.localPrefix + id }
        let moved = Set((library?.places ?? []).map(\.id))
        func moving(_ id: String?) -> String? { id.map { moved.contains($0) ? pendingID($0) : $0 } }

        var next = state
        next.pendingPlaces += (library?.places ?? []).map { Place(id: pendingID($0.id), name: next.renames?[$0.id] ?? $0.name, parentID: $0.parentID) }
        let kept = Set(next.pendingPlaces.map(\.id))
        func keep(_ id: String?) -> String? { moving(id).flatMap { kept.contains($0) ? $0 : nil } }
        for i in next.pendingPlaces.indices { next.pendingPlaces[i].parentID = keep(next.pendingPlaces[i].parentID) }
        // Printed labels keep pointing at the ids the containers had on this phone.
        next.links = Dictionary(uniqueKeysWithValues: moved.map { ($0, pendingID($0)) })
        next.currentPlaceID = keep(next.currentPlaceID)
        next.recentPlaceIDs = next.recentPlaceIDs.compactMap(keep)
        next.places = []; next.renames = nil; next.moves = nil; next.createdItemIDs = []; next.lastSync = nil
        for i in next.drafts.indices {
            next.drafts[i].placeID = keep(next.drafts[i].placeID)
            next.drafts[i].remoteID = nil
            next.drafts[i].createAttemptedAt = nil
            if [.queued, .failed].contains(next.drafts[i].phase) { next.drafts[i].phase = .review }
        }
        next.tags = []
        for item in library?.items ?? [] {
            var draft = Draft(photos: item.photos.filter { FileManager.default.fileExists(atPath: photos.url($0).path) },
                              placeID: pendingID(item.placeID), phase: .queued)
            draft.createdAt = item.createdAt
            draft.name = item.name
            draft.details = item.description
            draft.quantity = item.quantity
            draft.manufacturer = item.manufacturer
            draft.modelNumber = item.modelNumber
            draft.tags = library!.tags.filter { item.tagIDs.contains($0.id) }.map(\.name)
            next.drafts.append(draft)
        }
        state = next
        syncError = nil
        kick()
    }

    // MARK: Changing stored items

    /// Nil when items are changed elsewhere, such as on Homebox's web page.
    var editableBackend: (any EditableBackend)? { settings.backend as? any EditableBackend }

    func updateItem(_ id: String, from draft: Draft) async throws {
        guard let backend = editableBackend, let place = place(draft.placeID) else { throw AppError("Choose a container") }
        try await backend.updateItem(id: id, NewItem(
            name: draft.name.trimmed, description: draft.details.trimmed, quantity: draft.quantity, placeID: place.id,
            tagIDs: try await tagIDs(for: draft.tags, backend), manufacturer: draft.manufacturer.trimmed, modelNumber: draft.modelNumber.trimmed))
        uploadedCount += 1
    }

    func deleteItem(_ id: String) async throws {
        try await editableBackend?.deleteItem(id: id)
        uploadedCount += 1
    }

    /// Refused if anything is in it.
    func deletePlace(_ id: String) async throws {
        guard let place = place(id) else { return }
        try await editableBackend?.deletePlace(id: place.id)
        await sync()
    }

    /// The container a label made on this phone belongs to, also after it was moved to a server.
    func place(link: URL) -> Place? {
        guard link.scheme == "boxapp", link.host() == "container" else { return nil }
        let id = link.lastPathComponent
        return place(state.links?[id] ?? id)
    }

    /// Two-way sync: fetch places and tags, create new containers, upload saved drafts, move and rename containers.
    /// Only one runs at a time; requests made meanwhile trigger another round.
    func sync() async {
        syncRequested = true
        guard !isSyncing else { return }
        isSyncing = true
        let background = BackgroundTime()
        defer { isSyncing = false; background.end() }
        while syncRequested {
            syncRequested = false
            guard let backend = settings.backend else { return }
            do {
                try await pull(backend)
                try await pushPlaces(backend)
                try await pushDrafts(backend)
                try await pushEdits(backend)
                state.lastSync = Date()
                syncError = nil
            } catch where error.isCancelled {
                return
            } catch {
                syncError = error.isConnectivity ? "Server not reachable. Items are kept here and sent later." : error.localizedDescription
                // A round requested by a user action during this one would fail the same way.
                if error.isConnectivity || error.isAccessDenied { return }
            }
        }
    }

    private func pull(_ backend: any InventoryBackend) async throws {
        async let places = backend.places()
        async let tags = backend.tags()
        let (newPlaces, newTags) = try await (places, tags)
        var next = state
        next.places = newPlaces
        next.applyEdits()
        next.tags = newTags.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let known = Set((newPlaces + next.pendingPlaces).map(\.id))
        if let current = next.currentPlaceID, !known.contains(current) { next.currentPlaceID = nil }
        next.recentPlaceIDs.removeAll { !known.contains($0) }
        state = next
    }

    private func pushPlaces(_ backend: any InventoryBackend) async throws {
        // Outer containers first; the order can change when they are moved before being sent.
        while let pending = state.pendingPlaces.first(where: { place in !state.pendingPlaces.contains { $0.id == place.parentID } })
            ?? state.pendingPlaces.first {
            let parent = pending.parentID.map(resolve)
            // Same name in the same spot: an earlier attempt got through, or it already existed.
            let existing = state.places.first { $0.parentID == parent && $0.name == pending.name }
            let created: Place
            if let existing { created = existing } else {
                do {
                    // Its own parent could not be created earlier.
                    if parent?.hasPrefix(Place.localPrefix) == true { throw HTTPError(status: 404, message: "Parent container is missing") }
                    created = try await backend.createPlace(name: pending.name, parentID: parent)
                } catch let error as HTTPError where error.status == 404 || error.status == 422 || error.status == 400 {
                    // The parent vanished or the name was refused; don't block everything behind it.
                    state.pendingPlaces.removeAll { $0.id == pending.id }
                    state.moves = state.moves?.filter { $0.value != pending.id }
                    try await pull(backend) // containers that were to go inside return to where they are
                    throw AppError("Could not create container “\(pending.name)”: \(error.localizedDescription)")
                }
            }
            resolvedIDs[pending.id] = created.id
            var next = state
            // Renamed or moved while the server was creating it.
            if let latest = next.pendingPlaces.first(where: { $0.id == pending.id }) {
                if latest.name != pending.name { next.renames = (next.renames ?? [:]).merging([created.id: latest.name]) { $1 } }
                if latest.parentID != pending.parentID {
                    next.moves = (next.moves ?? [:]).merging([created.id: latest.parentID ?? ""]) { $1 }
                }
            }
            next.links = next.links?.mapValues { $0 == pending.id ? created.id : $0 }
            next.moves = next.moves?.mapValues { $0 == pending.id ? created.id : $0 }
            next.pendingPlaces.removeAll { $0.id == pending.id }
            if existing == nil { next.places.append(created) }
            next.applyEdits()
            func fix(_ id: inout String?) { if id == pending.id { id = created.id } }
            for i in next.pendingPlaces.indices { fix(&next.pendingPlaces[i].parentID) }
            for i in next.drafts.indices { fix(&next.drafts[i].placeID) }
            fix(&next.currentPlaceID)
            next.recentPlaceIDs = next.recentPlaceIDs.map { $0 == pending.id ? created.id : $0 }
            state = next
        }
    }

    /// Sends moves and renames. One that is refused does not hold up the others.
    private func pushEdits(_ backend: any InventoryBackend) async throws {
        var refusal: AppError?
        // Outermost first: then everything above the destination is already in its final place, so no step can form a loop.
        while let (id, parent) = state.moves?.min(by: { state.chain($0.key).count < state.chain($1.key).count }) {
            do {
                if parent.hasPrefix(Place.localPrefix) { throw AppError("The other container could not be created") }
                try await backend.movePlace(id: id, parentID: parent.isEmpty ? nil : parent)
            } catch where !(error.isConnectivity || error.isAccessDenied || error.isCancelled) {
                refusal = AppError("Could not move container “\(place(id)?.name ?? "")”: \(error.localizedDescription)")
            }
            // Keep a newer choice made meanwhile; it is sent next.
            if state.moves?[id] == parent { state.moves?[id] = nil }
            if refusal != nil { try await pull(backend) } // back to where the server has it
        }
        while let (id, name) = state.renames?.first {
            do {
                try await backend.renamePlace(id: id, name: name)
                uploadedCount += 1
            } catch where !(error.isConnectivity || error.isAccessDenied || error.isCancelled) {
                refusal = AppError("Could not rename container to “\(name)”: \(error.localizedDescription)")
            }
            if state.renames?[id] == name { state.renames?[id] = nil }
            if refusal != nil { try await pull(backend) }
        }
        if let refusal { throw refusal }
    }

    private func pushDrafts(_ backend: any InventoryBackend) async throws {
        for id in state.drafts.filter({ $0.phase == .queued }).map(\.id) {
            guard draft(id)?.phase == .queued else { continue }
            uploadingID = id
            defer { uploadingID = nil }
            do {
                try await upload(id, backend)
                guard let done = draft(id) else { continue }
                state.drafts.removeAll { $0.id == id }
                releasePhotos(done.photos)
                uploadedCount += 1
            } catch where error.isConnectivity || error.isAccessDenied || error.isCancelled {
                throw error
            } catch {
                update(id) {
                    $0.phase = .failed
                    $0.message = error.localizedDescription
                    if (error as? HTTPError)?.status == 404 { $0.remoteID = nil }
                }
            }
        }
    }

    private func upload(_ id: UUID, _ backend: any InventoryBackend) async throws {
        guard let draft = draft(id) else { return }
        guard let placeID = draft.placeID, state.places.contains(where: { $0.id == placeID }) else {
            throw AppError("The container no longer exists. Pick another one.")
        }

        var stored: Set<String> = []
        let itemID: String
        if let remoteID = draft.remoteID {
            itemID = remoteID
            stored = try await backend.photoNames(itemID: remoteID)
        } else {
            itemID = try await createItem(draft, placeID: placeID, backend)
        }

        for (index, photo) in draft.photos.enumerated() where !stored.contains(photo) {
            let data = try await photos.load(photo)
            try await backend.uploadPhoto(data, name: photo, itemID: itemID, primary: index == 0)
        }
    }

    private func createItem(_ draft: Draft, placeID: String, _ backend: any InventoryBackend) async throws -> String {
        let name = draft.name.trimmed
        if let attempt = draft.createAttemptedAt,
           // The slack tolerates clocks that disagree; items this app knows it created are never adopted.
           let found = try await backend.findItem(name: name, placeID: placeID, createdAfter: attempt.addingTimeInterval(-600),
                                                  excluding: Set(state.createdItemIDs)) {
            noteCreated(found, for: draft.id)
            return found
        }
        let item = NewItem(name: name, description: draft.details.trimmed, quantity: draft.quantity, placeID: placeID,
                           tagIDs: try await tagIDs(for: draft.tags, backend),
                           manufacturer: draft.manufacturer.trimmed, modelNumber: draft.modelNumber.trimmed)
        update(draft.id) { $0.createAttemptedAt = Date() }
        do {
            let itemID = try await backend.createItem(item)
            noteCreated(itemID, for: draft.id)
            return itemID
        } catch let error as HTTPError where error.status < 500 {
            update(draft.id) { $0.createAttemptedAt = nil } // definitely not created
            throw error
        }
    }

    private func noteCreated(_ itemID: String, for id: UUID) {
        update(id) { $0.remoteID = itemID; $0.createAttemptedAt = nil }
        state.createdItemIDs = Array((state.createdItemIDs + [itemID]).suffix(200))
    }

    private func tagIDs(for names: [String], _ backend: any InventoryBackend) async throws -> [String] {
        var ids: [String] = []
        for name in names {
            if let tag = state.tags.first(where: { $0.name.matches(name) }) {
                ids.append(tag.id)
            } else {
                let tag = try await backend.createTag(name: name.trimmed)
                state.tags.append(tag)
                ids.append(tag.id)
            }
        }
        return ids
    }
}

private extension AppStore.State {
    /// Shows names and places the server does not know yet.
    mutating func applyEdits() {
        for i in places.indices {
            if let name = renames?[places[i].id] { places[i].name = name }
            if let parent = moves?[places[i].id] { places[i].parentID = parent.isEmpty ? nil : parent }
        }
    }

    /// The container and everything it is in, from the inside out.
    func chain(_ id: String?) -> [String] {
        let all = places + pendingPlaces
        var result: [String] = [], next = id
        while let current = next, !result.contains(current) {
            result.append(current)
            next = all.first { $0.id == current }?.parentID
        }
        return result
    }
}

/// Asks iOS for a little more time so work in flight can finish after the app is left.
@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
