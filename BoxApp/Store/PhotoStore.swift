import Foundation

/// JPEG files belonging to drafts that are not uploaded yet.
struct PhotoStore: Sendable {
    let directory: URL
    /// Enough for reading labels in Homebox while keeping uploads quick.
    static let maxPixels = 2560

    init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func url(_ name: String) -> URL { directory.appending(path: name) }

    /// Normalizes and stores a photo; returns its file name.
    @concurrent func add(_ data: Data) async throws -> String {
        guard let jpeg = ImageTools.jpeg(from: data, maxPixels: Self.maxPixels) else { throw AppError("Could not read the photo") }
        let name = UUID().uuidString + ".jpg"
        try jpeg.write(to: url(name), options: .atomic)
        return name
    }

    @concurrent func load(_ name: String) async throws -> Data { try Data(contentsOf: url(name)) }

    /// Smaller versions for the AI: cheaper and faster, still sharp enough for labels.
    @concurrent func loadForAI(_ names: [String]) async -> [Data] {
        names.compactMap { name in
            (try? Data(contentsOf: url(name))).flatMap { ImageTools.jpeg(from: $0, maxPixels: 1568, quality: 0.8) }
        }
    }

    func delete(_ name: String) { try? FileManager.default.removeItem(at: url(name)) }

    func deleteAll(except used: Set<String>) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] where !used.contains(name) {
            delete(name)
        }
    }
}
