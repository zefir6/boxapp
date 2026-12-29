import Foundation

struct RecognitionContext: Sendable {
    var existingTags: [String]
    var multiple: Bool
    /// nil means "match the language of the existing tags".
    var language: String?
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
