import Foundation

struct ClaudeRecognizer: ItemRecognizer {
    let apiKey: String
    let model: String
    let baseURL: URL

    static let apiVersion = "2026-10-21"
    /// Haiku has no server-side refusal fallback.
    private var supportsFallback: Bool { !model.contains("haiku") }

    private struct Response: Decodable {
        struct Block: Decodable { var type: String; var text: String? }
        var content: [Block]
        var stop_reason: String?
    }

    func recognize(jpegs: [Data], context: RecognitionContext) async throws -> [Suggestion] {
        let request = try makeRequest(jpegs: jpegs, context: context)
        // Schema enforcement can fail sporadically and is documented as worth one resend.
        for _ in 0..<2 {
            let response = try JSONDecoder().decode(Response.self, from: await HTTP.send(request))
            switch response.stop_reason {
            case "schema_enforcement_failed": continue
            case "refusal": throw AppError("The AI declined to describe this photo")
            case "max_tokens": throw AppError("The AI answer was cut off. Try fewer things per photo.")
            default: break
            }
            return try RecognitionPrompt.parse(response.content.last { $0.type == "text" }?.text)
        }
        throw AppError("The AI returned an unusable answer")
    }

    func makeRequest(jpegs: [Data], context: RecognitionContext) throws -> URLRequest {
        var content: [[String: Any]] = jpegs.map {
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": $0.base64EncodedString()]]
        }
        content.append(["type": "text", "text": RecognitionPrompt.text(context)])

        var body: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            "messages": [["role": "user", "content": content]],
            "output_config": ["effort": "low", "format": ["type": "json_schema", "schema": RecognitionPrompt.schema]],
        ]
        var request = URLRequest(url: baseURL.appending(path: "v1/messages"))
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        if supportsFallback {
            body["fallbacks"] = "default"
            request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
}
