import Foundation

/// OpenAI's Chat Completions API, also spoken by Privatemode and many others.
struct ChatCompletionsRecognizer: ItemRecognizer {
    let apiKey: String
    let model: String
    let transport: Transport

    enum Transport: Sendable {
        case https(URL)
        /// Attested and end-to-end encrypted by the embedded Privatemode SDK.
        case privatemode
    }

    private struct Response: Decodable {
        struct Choice: Decodable { var message: Message; var finish_reason: String? }
        struct Message: Decodable { var content: String?; var refusal: String? }
        var choices: [Choice]
    }

    func recognize(jpegs: [Data], context: RecognitionContext) async throws -> [Suggestion] {
        let body = try Self.makeBody(model: model, jpegs: jpegs, context: context)
        let data = switch transport {
        case .https(let url): try await HTTP.send(request(url, body))
        case .privatemode: try await PrivatemodeEngine.shared.chatCompletion(apiKey: apiKey, body: body)
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard let choice = response.choices.first else { throw AppError("The AI returned an unusable answer") }
        if choice.message.refusal != nil || choice.finish_reason == "content_filter" {
            throw AppError("The AI declined to describe this photo")
        }
        if choice.finish_reason == "length" { throw AppError("The AI answer was cut off. Try fewer things per photo.") }
        return try RecognitionPrompt.parse(choice.message.content)
    }

    static func makeBody(model: String, jpegs: [Data], context: RecognitionContext) throws -> Data {
        var content: [[String: Any]] = jpegs.map {
            ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + $0.base64EncodedString()]]
        }
        // Privatemode asks for JSON to be mentioned in the prompt as well as in the schema.
        content.append(["type": "text", "text": RecognitionPrompt.text(context)
            + "\n\nAnswer with JSON only: an object whose \"items\" array holds the entries."])
        let body: [String: Any] = [
            "model": model,
            "max_completion_tokens": 16000,
            "reasoning_effort": "low",
            "messages": [["role": "user", "content": content]],
            "response_format": ["type": "json_schema", "json_schema": [
                "name": "inventory_items", "strict": true, "schema": RecognitionPrompt.schema,
            ] as [String: Any]],
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }

    private func request(_ baseURL: URL, _ body: Data) -> URLRequest {
        var request = URLRequest(url: baseURL.appending(path: "v1/chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + apiKey, forHTTPHeaderField: "Authorization")
        request.httpBody = body
        return request
    }
}
