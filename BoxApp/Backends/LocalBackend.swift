import Foundation

/// Keeps the whole inventory on this phone, so the app works without any server.
actor LocalBackend: EditableBackend {
    struct Item: Codable, Sendable {
        var id = UUID().uuidString
        var createdAt = Date()
        var name: String
        var description: String
        var quantity: Int
        var placeID: String
        var tagIDs: [String]
        var manufacturer: String
        var modelNumber: String
        /// File names; the first one is the main photo.
        var photos: [String] = []
    }

    struct Contents: Codable, Sendable {
        var places: [Place] = []
        var tags: [Tag] = []
        var items: [Item] = []
    }

    private let directory: URL
    private var file: URL { directory.appending(path: "library.json") }
    private var photoDirectory: URL { directory.appending(path: "photos") }
    private var loaded: Contents?
    private static let pageSize = 50

    init(directory: URL) { self.directory = directory }

    // MARK: Storage

    func contents() throws -> Contents {
        if let loaded { return loaded }
        var contents = Contents()
        if FileManager.default.fileExists(atPath: file.path) {
            // Never start over with an empty file: that would replace everything the user has.
            guard let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Contents.self, from: data) else {
                throw AppError("The inventory on this phone could not be read")
            }
            contents = saved
        }
        loaded = contents
        return contents
    }

    private func change<T>(_ edit: (inout Contents) throws -> T) throws -> T {
        var next = try contents()
        let result = try edit(&next)
        do {
            try FileManager.default.createDirectory(at: photoDirectory, withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: file, options: .atomic)
        } catch { throw AppError("Could not save on this phone: \(error.localizedDescription)") }
        loaded = next
        return result
    }

    private func index(of id: String, in items: [Item]) throws -> Int {
        guard let index = items.firstIndex(where: { $0.id == id }) else { throw HTTPError(status: 404, message: "The item no longer exists") }
        return index
    }

    private func index(of id: String, in places: [Place]) throws -> Int {
        guard let index = places.firstIndex(where: { $0.id == id }) else { throw HTTPError(status: 404, message: "The container no longer exists") }
        return index
    }

    private func deletePhotos(_ names: [String]) {
        for name in names { try? FileManager.default.removeItem(at: photoDirectory.appending(path: name)) }
    }

    // MARK: Moving out

    func copyPhotos(of contents: Contents, to destination: URL) throws {
        for name in contents.items.flatMap(\.photos) {
            let source = photoDirectory.appending(path: name), target = destination.appending(path: name)
            guard FileManager.default.fileExists(atPath: source.path), !FileManager.default.fileExists(atPath: target.path) else { continue }
            try FileManager.default.copyItem(at: source, to: target)
        }
    }

    /// Removes what has been moved elsewhere, but nothing added since.
    func remove(_ moved: Contents) throws {
        let items = Set(moved.items.map(\.id)), places = Set(moved.places.map(\.id))
        try change { contents in
            contents.items.removeAll { items.contains($0.id) }
            let used = Set(contents.items.map(\.placeID))
            contents.places.removeAll { places.contains($0.id) && !used.contains($0.id) }
        }
        deletePhotos(moved.items.flatMap(\.photos))
    }

    // MARK: InventoryBackend

    func verify() -> String { "this phone" }

    func places() throws -> [Place] { try contents().places }

    func createPlace(name: String, parentID: String?) throws -> Place {
        try change { contents in
            if let parentID { _ = try index(of: parentID, in: contents.places) }
            let place = Place(id: UUID().uuidString, name: name, parentID: parentID)
            contents.places.append(place)
            return place
        }
    }

    func renamePlace(id: String, name: String) throws {
        try change { $0.places[try index(of: id, in: $0.places)].name = name }
    }

    func movePlace(id: String, parentID: String?) throws {
        try change { contents in
            var next = parentID
            while let current = next {
                if current == id { throw AppError("A container cannot be put inside itself") }
                next = contents.places[try index(of: current, in: contents.places)].parentID
            }
            contents.places[try index(of: id, in: contents.places)].parentID = parentID
        }
    }

    func deletePlace(id: String) throws {
        try change { contents in
            let place = contents.places[try index(of: id, in: contents.places)]
            if contents.places.contains(where: { $0.parentID == id }) || contents.items.contains(where: { $0.placeID == id }) {
                throw AppError("“\(place.name)” is not empty. Move or delete what is in it first.")
            }
            contents.places.removeAll { $0.id == id }
        }
    }

    func tags() throws -> [Tag] { try contents().tags }

    func createTag(name: String) throws -> Tag {
        try change { contents in
            let tag = Tag(id: UUID().uuidString, name: name)
            contents.tags.append(tag)
            return tag
        }
    }

    func createItem(_ new: NewItem) throws -> String {
        let item = Item(name: new.name, description: new.description, quantity: new.quantity, placeID: new.placeID, tagIDs: new.tagIDs,
                        manufacturer: new.manufacturer, modelNumber: new.modelNumber)
        try change { contents in
            _ = try index(of: new.placeID, in: contents.places)
            contents.items.append(item)
        }
        return item.id
    }

    func updateItem(id: String, _ new: NewItem) throws {
        try change { contents in
            _ = try index(of: new.placeID, in: contents.places)
            let i = try index(of: id, in: contents.items)
            contents.items[i].name = new.name
            contents.items[i].description = new.description
            contents.items[i].quantity = new.quantity
            contents.items[i].placeID = new.placeID
            contents.items[i].tagIDs = new.tagIDs
            contents.items[i].manufacturer = new.manufacturer
            contents.items[i].modelNumber = new.modelNumber
        }
    }

    func deleteItem(id: String) throws {
        let photos = try change { $0.items.remove(at: try index(of: id, in: $0.items)).photos }
        deletePhotos(photos)
    }

    func findItem(name: String, placeID: String, createdAfter: Date, excluding: Set<String>) throws -> String? {
        try contents().items.first {
            $0.name == name && $0.placeID == placeID && $0.createdAt > createdAfter && !excluding.contains($0.id)
        }?.id
    }

    func photoNames(itemID: String) throws -> Set<String> {
        let items = try contents().items
        return Set(items[try index(of: itemID, in: items)].photos)
    }

    func uploadPhoto(_ jpeg: Data, name: String, itemID: String, primary: Bool) throws {
        try change { contents in
            let i = try index(of: itemID, in: contents.items)
            try FileManager.default.createDirectory(at: photoDirectory, withIntermediateDirectories: true)
            try jpeg.write(to: photoDirectory.appending(path: name), options: .atomic)
            contents.items[i].photos.insert(name, at: primary ? 0 : contents.items[i].photos.count)
        }
    }

    func items(_ filter: ItemFilter, page: Int) throws -> ItemPage {
        let contents = try contents()
        let words = filter.query.split(separator: " ")
        let found = contents.items.filter { item in
            guard filter.placeID == nil || filter.placeID == item.placeID, filter.tagID == nil || item.tagIDs.contains(filter.tagID!) else { return false }
            if words.isEmpty { return true }
            let text = ([item.name, item.description, item.manufacturer, item.modelNumber] + tagNames(item, contents)).joined(separator: "\n")
            return words.allSatisfy { text.localizedStandardContains($0) }
        }.sorted {
            filter.order == .newest ? $0.createdAt > $1.createdAt : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return ItemPage(items: found.dropFirst((page - 1) * Self.pageSize).prefix(Self.pageSize).map { remote($0, contents) }, total: found.count)
    }

    func itemDetail(id: String) throws -> RemoteItemDetail {
        let contents = try contents()
        let item = contents.items[try index(of: id, in: contents.items)]
        return RemoteItemDetail(item: remote(item, contents), manufacturer: item.manufacturer, modelNumber: item.modelNumber,
                                photoIDs: item.photos, placeID: item.placeID)
    }

    private func tagNames(_ item: Item, _ contents: Contents) -> [String] {
        contents.tags.filter { item.tagIDs.contains($0.id) }.map(\.name)
    }

    private func remote(_ item: Item, _ contents: Contents) -> RemoteItem {
        RemoteItem(id: item.id, name: item.name, description: item.description, quantity: item.quantity,
                   placeName: contents.places.first { $0.id == item.placeID }?.name, tagNames: tagNames(item, contents), imageID: item.photos.first)
    }

    func photo(itemID: String, photoID: String) throws -> Data { try Data(contentsOf: photoDirectory.appending(path: photoID)) }

    nonisolated func webURL(itemID: String) -> URL? { nil }
    /// Opens this app, see `AppStore.place(link:)`.
    nonisolated func webURL(placeID: String) -> URL? { URL(string: "boxapp://container/" + placeID) }
}
