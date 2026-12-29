import Foundation

/// Instructions and answer format shared by all AI services.
enum RecognitionPrompt {
    static func text(_ context: RecognitionContext) -> String {
        let scope = context.multiple
            ? "The photos show several different things. Return one entry per distinct kind of object the owner would want to find later; group identical objects using quantity. Ignore the background, furniture and the box or shelf holding them."
            : "All photos show the same single item, possibly from different angles or with its label. Return exactly one entry, for the main subject. Ignore the background."
        let language = context.language.map { "Write name, description and newTag in \($0)." }
            ?? "Write name, description and newTag in the language the existing tags are written in."
        let tags = context.existingTags.isEmpty ? "(none)" : context.existingTags.joined(separator: "\n")
        return """
        These photos are for a home inventory. The entries are used to search for things later.
        \(scope)

        - name: short and specific, as the owner would search for it. Include brand or model if legible.
        - description: one or two factual sentences with details that help identify it: colour, material, size, type, condition, contents. No filler.
        - quantity: how many identical pieces are visible.
        - tags: the existing tags that fit, copied exactly. Usually one or two; empty if none fit.
        - newTag: a short general category, only if no existing tag fits; otherwise null.
        - manufacturer, modelNumber: only if legible or unmistakable in the photo; otherwise an empty string.

        \(language)

        Existing tags:
        \(tags)
        """
    }

    static var schema: [String: Any] {
        let string = ["type": "string"]
        let properties: [String: Any] = [
            "name": string, "description": string, "quantity": ["type": "integer"],
            "tags": ["type": "array", "items": string], "newTag": ["type": ["string", "null"]],
            "manufacturer": string, "modelNumber": string,
        ]
        return [
            "type": "object", "additionalProperties": false, "required": ["items"],
            "properties": ["items": ["type": "array", "items": [
                "type": "object", "additionalProperties": false,
                "required": properties.keys.sorted(), "properties": properties,
            ] as [String: Any]]],
        ]
    }

    private struct Payload: Decodable { var items: [Suggestion] }

    static func parse(_ text: String?) throws -> [Suggestion] {
        guard let text, let payload = try? JSONDecoder().decode(Payload.self, from: Data(text.utf8)) else {
            throw AppError("The AI returned an unusable answer")
        }
        return payload.items
    }
}
