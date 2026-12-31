import Foundation

struct RecognitionContext: Sendable {
    var existingTags: [String]
    var multiple: Bool
    /// English name of the language to answer in.
    var language = phoneLanguage()

    /// The first language in the phone's settings. `Locale.current` would give the app's own language instead.
    static func phoneLanguage(_ preferred: [String] = Locale.preferredLanguages) -> String {
        preferred.first.flatMap { Locale(identifier: "en").localizedString(forIdentifier: $0) } ?? "English"
    }
}

struct Suggestion: Codable, Sendable, Equatable {
    var name: String
    var description: String
    var quantity: Int
    var tags: [String]
    var newTag: String?
    var manufacturer: String
    var modelNumber: String
}

/// Turns photos into item suggestions. Implement this to plug in another AI service.
protocol ItemRecognizer: Sendable {
    func recognize(jpegs: [Data], context: RecognitionContext) async throws -> [Suggestion]
}
