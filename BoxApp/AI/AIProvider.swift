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
        case .privatemode: "Photos are sent to Privatemode’s proxyless API and processed in encrypted memory in the EU. Without their proxy, this app cannot verify that itself, so you rely on Privatemode’s zero-retention policy."
        }
    }

    /// Name of the key in .env.
    var environmentKey: String {
        switch self {
        case .claude: "ANTHROPIC_API_KEY"
        case .openAI: "OPENAI_API_KEY"
        case .privatemode: "PRIVATEMODE_API_KEY"
        }
    }

    private var baseURL: URL {
        switch self {
        case .claude: URL(string: "https://api.anthropic.com")!
        case .openAI: URL(string: "https://api.openai.com")!
        case .privatemode: URL(string: "https://proxyless-api.privatemode.ai")!
        }
    }

    func make(apiKey: String, model: String, baseURL override: URL? = nil) -> any ItemRecognizer {
        let url = override ?? baseURL
        switch self {
        case .claude: return ClaudeRecognizer(apiKey: apiKey, model: model, baseURL: url)
        case .openAI, .privatemode: return ChatCompletionsRecognizer(apiKey: apiKey, model: model, baseURL: url)
        }
    }

    /// Lists models, which is free, to find out whether the key is accepted.
    func checkKey(_ key: String, baseURL override: URL? = nil) async throws {
        var request = URLRequest(url: (override ?? baseURL).appending(path: "v1/models"))
        if self == .claude {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue(ClaudeRecognizer.apiVersion, forHTTPHeaderField: "anthropic-version")
        } else {
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        }
        _ = try await HTTP.send(request)
    }
}
