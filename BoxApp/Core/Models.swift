import Foundation

/// A place things live in: a room, shelf, box... Backends map this to their own concept.
struct Place: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var parentID: String?

    /// Containers created offline carry a local id until the server assigns a real one.
    static let localPrefix = "local-"
    var isLocal: Bool { id.hasPrefix(Self.localPrefix) }
}

struct Tag: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
}

struct NewItem: Sendable, Equatable {
    var name: String
    var description: String
    var quantity: Int
    var placeID: String
    var tagIDs: [String]
    var manufacturer: String
    var modelNumber: String
}

struct RemoteItem: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var description: String
    var quantity: Int
    var placeName: String?
    var tagNames: [String]
    var imageID: String?
}

struct RemoteItemDetail: Sendable {
    var item: RemoteItem
    var manufacturer: String
    var modelNumber: String
    var photoIDs: [String]
    /// Only needed by backends whose items are edited in this app.
    var placeID: String?
}

enum ItemOrder: String, CaseIterable, Identifiable, Sendable {
    case newest, name

    var id: String { rawValue }
    var title: String {
        switch self {
        case .newest: "Newest first"
        case .name: "Name"
        }
    }
}

/// Which items to list. Empty fields do not restrict anything.
struct ItemFilter: Hashable, Sendable {
    var query = ""
    var placeID: String?
    var tagID: String?
    var order = ItemOrder.name
}

struct ItemPage: Sendable {
    var items: [RemoteItem]
    var total: Int
}

/// Something photographed but not yet stored on the server.
struct Draft: Codable, Identifiable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable {
        case recognizing   // waiting for AI
        case review        // waiting for the user
        case queued        // waiting for upload
        case failed        // server rejected it; needs the user
    }

    var id = UUID()
    var createdAt = Date()
    var photos: [String]
    var placeID: String?
    /// The photos show several different things that should become separate items.
    var multiple = false

    var name = ""
    var details = ""
    var quantity = 1
    var manufacturer = ""
    var modelNumber = ""
    var tags: [String] = []
    /// Tag the AI proposed that does not exist yet. Only created if the user accepts it.
    var suggestedTag: String?

    var phase: Phase = .recognizing
    var message: String?

    // Upload progress, persisted so an interrupted upload resumes instead of duplicating.
    var remoteID: String?
    var createAttemptedAt: Date?

    var isBlank: Bool {
        photos.isEmpty && tags.isEmpty && quantity == 1 && [name, details, manufacturer, modelNumber].allSatisfy(\.trimmed.isEmpty)
    }
    var canSave: Bool { !name.trimmed.isEmpty && placeID != nil }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    func clipped(_ max: Int) -> String {
        unicodeScalars.count <= max ? self : String(String.UnicodeScalarView(unicodeScalars.prefix(max)))
    }

    func matches(_ other: String) -> Bool {
        trimmed.compare(other.trimmed, options: .caseInsensitive) == .orderedSame
    }
}
