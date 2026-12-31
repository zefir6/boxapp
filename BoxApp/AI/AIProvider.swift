import Foundation

struct AIModel: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
}

/// AI services the user can choose from. All listed models accept photos.
enum AIProvider: String, CaseIterable, Identifiable, Sendable {
    case claude, openAI, privatemode

    var id: String { rawValue }

    var title: String {
        switch self {
        case .claude: "Claude"
        case .openAI: "OpenAI"
        case .privatemode: "Privatemode"
        }
    }

    /// First entry is the default.
    var models: [AIModel] {
        switch self {
        case .claude: [
            AIModel(id: "claude-opus-5-6", title: "Opus 5.6 (best)"),
            AIModel(id: "claude-sonnet-5-6", title: "Sonnet 5.6 (cheaper)"),
            AIModel(id: "claude-haiku-5-5", title: "Haiku 5.5 (cheapest)"),
        ]
        case .openAI: [
            AIModel(id: "gpt-6.2-sol", title: "GPT-6.2 Sol (balanced)"),
            AIModel(id: "gpt-6.3-astra", title: "GPT-6.3 Astra (best)"),
            AIModel(id: "gpt-6.1-terra", title: "GPT-6.1 Terra (cheaper)"),
            AIModel(id: "gpt-6-luna", title: "GPT-6 Luna (cheapest)"),
        ]
        // The "latest" aliases keep working when Privatemode replaces a model.
        case .privatemode: [
            AIModel(id: "glm-flash-latest", title: "GLM Flash"),
            AIModel(id: "deepseek-flash-latest", title: "DeepSeek Flash (preview)"),
        ]
        }
    }

    var privacyNote: String {
        switch self {
        case .claude: "Photos you capture are sent to Anthropic."
        case .openAI: "Photos you capture are sent to OpenAI."
        case .privatemode: "Photos are encrypted on this phone and sent to Privatemode only after the app has verified their servers by remote attestation. If that check fails, nothing is sent."
        }
    }

    /// Who receives the photos.
    var company: String {
        switch self {
        case .claude: "Anthropic"
        case .openAI: "OpenAI"
        case .privatemode: "Privatemode (Edgeless Systems)"
        }
    }

    var consentText: String {
        "To name and describe your things, BoxApp sends the photos you take and the names of your categories to \(company), "
            + "using your own API key. Their privacy policy applies. You can turn this off in Settings at any time."
    }

    /// Name of the key in .env.
    var environmentKey: String {
        switch self {
        case .claude: "ANTHROPIC_API_KEY"
        case .openAI: "OPENAI_API_KEY"
        case .privatemode: "PRIVATEMODE_API_KEY"
        }
    }

    func make(apiKey: String, model: String, baseURL override: URL? = nil) -> any ItemRecognizer {
        switch self {
        case .claude: ClaudeRecognizer(apiKey: apiKey, model: model, baseURL: override ?? Self.anthropicURL)
        case .openAI: ChatCompletionsRecognizer(apiKey: apiKey, model: model, transport: .https(override ?? Self.openAIURL))
        case .privatemode: ChatCompletionsRecognizer(apiKey: apiKey, model: model, transport: .privatemode)
        }
    }

    private static let anthropicURL = URL(string: "https://api.anthropic.com")!
    private static let openAIURL = URL(string: "https://api.openai.com")!

    /// Finds out for free whether the key is accepted. For Privatemode this includes verifying their servers.
    func checkKey(_ key: String, baseURL override: URL? = nil) async throws {
        var request: URLRequest
        switch self {
        case .privatemode:
            return try await PrivatemodeEngine.shared.verify(apiKey: key)
        case .claude:
            request = URLRequest(url: (override ?? Self.anthropicURL).appending(path: "v1/models"))
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue(ClaudeRecognizer.apiVersion, forHTTPHeaderField: "anthropic-version")
        case .openAI:
            request = URLRequest(url: (override ?? Self.openAIURL).appending(path: "v1/models"))
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        }
        _ = try await HTTP.send(request)
    }

    var keyAcceptedMessage: String {
        self == .privatemode ? "Servers verified and key accepted" : "\(title) accepted the key"
    }
}
