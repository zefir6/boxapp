import Foundation
import Observation

/// Connection and AI settings. Secrets live in the Keychain, the rest in UserDefaults.
@MainActor @Observable
final class AppSettings {
    private let defaults: UserDefaults
    private let usesKeychain: Bool

    private(set) var backendKind: BackendKind
    private(set) var serverURL: String
    private(set) var serverToken: String
    /// The inventory kept on this phone, used when there is no server.
    let library: LocalBackend

    var aiProvider: AIProvider { didSet { defaults.set(aiProvider.rawValue, forKey: "aiProvider") } }
    private var aiKeys: [AIProvider: String] = [:]
    private var aiModels: [AIProvider: String] = [:]

    /// Key and model of the selected provider; each provider remembers its own.
    var aiKey: String {
        get { aiKeys[aiProvider] ?? "" }
        set { setKey(newValue, for: aiProvider) }
    }
    var aiModel: String {
        get { aiModels[aiProvider] ?? aiProvider.models[0].id }
        set { aiModels[aiProvider] = newValue; defaults.set(newValue, forKey: Self.modelKey(aiProvider)) }
    }

    private static func modelKey(_ provider: AIProvider) -> String { "aiModel." + provider.rawValue }

    private func setKey(_ key: String, for provider: AIProvider) {
        aiKeys[provider] = key
        if usesKeychain { Keychain.set(key.trimmed, for: "aiKey." + provider.rawValue) }
    }

    /// Empty means the phone's language.
    var aiLanguage: String { didSet { defaults.set(aiLanguage, forKey: "aiLanguage") } }
    /// Upload as soon as the AI has answered, without a review step.
    var autoSave: Bool { didSet { defaults.set(autoSave, forKey: "autoSave") } }

    /// Off: nothing is ever sent to an AI and the user types everything.
    var useAI: Bool { didSet { defaults.set(useAI, forKey: "useAI") } }
    /// Providers the user allowed to receive photos. Asked once for each.
    private var allowedProviders: Set<String> { didSet { defaults.set(allowedProviders.sorted(), forKey: "allowedAIProviders") } }
    /// The AI is set up, but the user has not been asked yet.
    var needsAIConsent: Bool { useAI && !aiKey.trimmed.isEmpty && !allowedProviders.contains(aiProvider.rawValue) }
    func allowAI() { allowedProviders.insert(aiProvider.rawValue) }

    /// Start the AI by itself when something reaches the inbox; otherwise it waits to be asked.
    var autoRecognize: Bool { didSet { defaults.set(autoRecognize, forKey: "autoRecognize") } }
    /// Every photo goes to the inbox as an item of its own right away, without tapping Done.
    var onePhotoPerItem: Bool { didSet { defaults.set(onePhotoPerItem, forKey: "onePhotoPerItem") } }

    private var aiBaseURL: URL?
    // Test seams.
    var backendOverride: (any InventoryBackend)?
    var recognizerOverride: (any ItemRecognizer)?

    init(defaults: UserDefaults = .standard, usesKeychain: Bool = true,
         library: URL = .applicationSupportDirectory.appending(path: "BoxApp/library")) {
        self.library = LocalBackend(directory: library)
        self.defaults = defaults
        self.usesKeychain = usesKeychain
        backendKind = defaults.string(forKey: "backendKind").flatMap(BackendKind.init) ?? .local
        serverURL = defaults.string(forKey: "serverURL") ?? ""
        serverToken = usesKeychain ? Keychain.get("serverToken") : ""
        aiProvider = defaults.string(forKey: "aiProvider").flatMap(AIProvider.init) ?? .claude
        aiLanguage = defaults.string(forKey: "aiLanguage") ?? ""
        autoSave = defaults.bool(forKey: "autoSave")
        allowedProviders = Set(defaults.stringArray(forKey: "allowedAIProviders") ?? [])
        useAI = defaults.object(forKey: "useAI") as? Bool ?? true
        autoRecognize = defaults.object(forKey: "autoRecognize") as? Bool ?? true
        onePhotoPerItem = defaults.bool(forKey: "onePhotoPerItem")
        for provider in AIProvider.allCases {
            if usesKeychain { aiKeys[provider] = Keychain.get("aiKey." + provider.rawValue) }
            // Forget a stored model that is no longer offered.
            aiModels[provider] = defaults.string(forKey: Self.modelKey(provider)).flatMap { id in
                provider.models.contains { $0.id == id } ? id : nil
            }
        }
        #if DEBUG
        if usesKeychain { applyDeveloperEnvironment() }
        #endif
    }

    var isConnected: Bool { backend != nil }

    var backend: (any InventoryBackend)? {
        if let backendOverride { return backendOverride }
        switch backendKind {
        case .local: return library
        case .homebox:
            guard !serverToken.isEmpty, let url = Self.normalize(serverURL) else { return nil }
            return HomeboxBackend(baseURL: url, token: serverToken)
        }
    }

    var recognizer: (any ItemRecognizer)? {
        guard useAI else { return nil }
        if let recognizerOverride { return recognizerOverride }
        guard !aiKey.trimmed.isEmpty, !needsAIConsent else { return nil }
        return aiProvider.make(apiKey: aiKey.trimmed, model: aiModel, baseURL: aiBaseURL)
    }

    func checkAIKey() async throws { try await aiProvider.checkKey(aiKey.trimmed, baseURL: aiBaseURL) }

    /// Works without a server from now on. The address and key stay, for switching back.
    func setLocal() {
        backendKind = .local
        defaults.set(BackendKind.local.rawValue, forKey: "backendKind")
    }

    func setConnection(url: String, token: String) {
        backendKind = .homebox
        serverURL = Self.normalize(url)?.absoluteString ?? url.trimmed
        serverToken = token.trimmed
        defaults.set(BackendKind.homebox.rawValue, forKey: "backendKind")
        defaults.set(serverURL, forKey: "serverURL")
        if usesKeychain { Keychain.set(serverToken, for: "serverToken") }
    }

    /// Accepts what people paste: missing scheme, trailing slash, or the API path.
    nonisolated static func normalize(_ text: String) -> URL? {
        var text = text.trimmed
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        for suffix in ["/api/v1", "/api"] where text.hasSuffix(suffix) { text.removeLast(suffix.count) }
        guard let url = URL(string: text), url.host() != nil, ["http", "https"].contains(url.scheme) else { return nil }
        return url
    }

    #if DEBUG
    /// Fills empty settings from the bundled .env. Process environment variables win outright, so tests
    /// can point at a throwaway server.
    private func applyDeveloperEnvironment() {
        let process = ProcessInfo.processInfo.environment
        if let url = process["HOMEBOX_URL"], let token = process["HOMEBOX_API"] {
            setConnection(url: url, token: token)
            adoptAIKeys(process, replacing: true)
            aiBaseURL = process["AI_BASE_URL"].flatMap(URL.init)
            return
        }
        if process["BOXAPP_STANDALONE"] != nil {
            setLocal()
            adoptAIKeys(process, replacing: true)
            return
        }
        guard let file = Bundle.main.url(forResource: "dev", withExtension: "env"),
              let text = try? String(contentsOf: file, encoding: .utf8) else { return }
        let env = Self.parseEnv(text)
        if serverURL.isEmpty, serverToken.isEmpty, let url = env["HOMEBOX_URL"], let token = env["HOMEBOX_API"] {
            setConnection(url: url, token: token)
        }
        adoptAIKeys(env, replacing: false)
    }

    private func adoptAIKeys(_ env: [String: String], replacing: Bool) {
        for provider in AIProvider.allCases {
            let key = env[provider.environmentKey] ?? ""
            if replacing || (aiKeys[provider] ?? "").isEmpty { setKey(key, for: provider) }
        }
        // Without an explicit choice, use whichever service has a key.
        if replacing || defaults.string(forKey: "aiProvider") == nil,
           let first = AIProvider.allCases.first(where: { !(aiKeys[$0] ?? "").isEmpty }) { aiProvider = first }
    }
    #endif

    nonisolated static func parseEnv(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) where !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eq]).trimmed.replacing("export ", with: "")
            let value = String(line[line.index(after: eq)...]).trimmed
            result[key] = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        return result
    }
}
