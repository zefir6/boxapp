import Foundation

/// Everything the app needs from an inventory server. To support another app, implement this
/// protocol and add a case to `BackendKind`; no other code knows about Homebox.
protocol InventoryBackend: Sendable {
    /// Checks URL and credentials. Returns a short description such as "Homebox v0.27.1".
    func verify() async throws -> String

    func places() async throws -> [Place]
    func createPlace(name: String, parentID: String?) async throws -> Place
    /// Changes only the name; everything else stored about the container stays.
    func renamePlace(id: String, name: String) async throws
    /// Puts a container with all its contents into another one, or at the top level. Must refuse to put it inside itself.
    func movePlace(id: String, parentID: String?) async throws

    func tags() async throws -> [Tag]
    func createTag(name: String) async throws -> Tag

    func createItem(_ item: NewItem) async throws -> String
    /// Finds an item whose creation may have succeeded although the response was lost.
    func findItem(name: String, placeID: String, createdAfter: Date, excluding: Set<String>) async throws -> String?

    /// Names of photos already stored for an item, used to resume uploads.
    func photoNames(itemID: String) async throws -> Set<String>
    func uploadPhoto(_ jpeg: Data, name: String, itemID: String, primary: Bool) async throws

    /// `page` starts at 1.
    func items(_ filter: ItemFilter, page: Int) async throws -> ItemPage
    func itemDetail(id: String) async throws -> RemoteItemDetail
    func photo(itemID: String, photoID: String) async throws -> Data
    func webURL(itemID: String) -> URL?
    /// The container's web page; printed as a QR code on its label.
    func webURL(placeID: String) -> URL?
}

/// A backend whose items are changed and deleted in this app, because it has no web page for that.
protocol EditableBackend: InventoryBackend {
    func updateItem(id: String, _ item: NewItem) async throws
    func deleteItem(id: String) async throws
    /// Must refuse if anything is in it.
    func deletePlace(id: String) async throws
}

enum BackendKind: String, CaseIterable, Identifiable, Codable, Sendable {
    /// No server at all; everything stays on this phone.
    case local
    case homebox

    var id: String { rawValue }
    var title: String {
        switch self {
        case .local: "BoxApp"
        case .homebox: "Homebox"
        }
    }
    var whereItemsAre: String {
        switch self {
        case .local: "On this phone"
        case .homebox: "In Homebox"
        }
    }
}
