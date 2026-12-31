import SwiftUI

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @AppStorage(AppTab.startKey) private var startTab = AppTab.capture
    @State private var kind = BackendKind.homebox
    @State private var url = ""
    @State private var token = ""
    @State private var checking = false
    @State private var result: String?
    @State private var failed = false
    @State private var checkingAI = false
    @State private var aiResult: String?
    @State private var aiFailed = false

    var body: some View {
        @Bindable var settings = store.settings
        Form {
            Section {
                if BackendKind.allCases.count > 1 {
                    Picker("App", selection: $kind) { ForEach(BackendKind.allCases) { Text($0.title).tag($0) } }
                }
                TextField("Server address", text: $url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("API key", text: $token)
                Button { Task { await connect() } } label: {
                    HStack { Text(settings.isConnected ? "Check and save" : "Connect"); if checking { Spacer(); ProgressView() } }
                }
                .disabled(checking || token.trimmed.isEmpty || AppSettings.normalize(url) == nil)
                if let result { Text(result).font(.footnote).foregroundStyle(failed ? Color.red : Color.green) }
            } header: { Text(kind.title) } footer: {
                if AppSettings.normalize(url)?.scheme == "http" {
                    Text("This address uses http, so the API key is sent unencrypted. Use it only on a network you trust.")
                }
            }
            Section {
                Toggle("Use AI", isOn: $settings.useAI).accessibilityIdentifier("useAI")
                if settings.useAI {
                    Picker("Service", selection: $settings.aiProvider) { ForEach(AIProvider.allCases) { Text($0.title).tag($0) } }
                    SecureField("\(settings.aiProvider.title) API key", text: $settings.aiKey)
                    Picker("Model", selection: $settings.aiModel) { ForEach(settings.aiProvider.models) { Text($0.title).tag($0.id) } }
                    Button { Task { await checkAI() } } label: {
                        HStack { Text("Check key"); if checkingAI { Spacer(); ProgressView() } }
                    }
                    .disabled(checkingAI || settings.aiKey.trimmed.isEmpty)
                    if let aiResult { Text(aiResult).font(.footnote).foregroundStyle(aiFailed ? Color.red : Color.green) }
                    TextField("Language (empty: same as categories)", text: $settings.aiLanguage)
                    Toggle("Recognise automatically", isOn: $settings.autoRecognize).accessibilityIdentifier("autoRecognize")
                    Toggle("Save without review", isOn: $settings.autoSave)
                }
            } header: { Text("AI recognition") } footer: {
                Text(aiNote)
            }
            if settings.isConnected {
                Section {
                    Picker("Open the app with", selection: $startTab) {
                        ForEach([AppTab.capture, .inbox, .items, .browse], id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    .accessibilityIdentifier("startTab")
                    Toggle("One photo per item", isOn: $settings.onePhotoPerItem).accessibilityIdentifier("onePhotoPerItem")
                } footer: {
                    Text("With one photo per item, every photo goes straight to the Inbox and you never tap Done.")
                }
                Section("Sync") {
                    LabeledContent("Last sync") {
                        if let date = store.state.lastSync { Text(date, format: .relative(presentation: .named)) } else { Text("Never") }
                    }
                    if let error = store.syncError { Text(error).font(.footnote).foregroundStyle(.orange) }
                    Button { Task { await store.sync() } } label: {
                        HStack { Text("Sync now"); if store.isSyncing { Spacer(); ProgressView() } }
                    }
                    .disabled(store.isSyncing)
                }
            }
        }
        .navigationTitle(settings.isConnected ? "Settings" : "Welcome")
        .onChange(of: settings.aiProvider) { aiResult = nil }
        .onChange(of: settings.useAI) { store.resume() } // releases items waiting for the AI
        .onChange(of: settings.aiKey) { aiResult = nil }
        .onAppear { kind = settings.backendKind; url = settings.serverURL; token = settings.serverToken }
    }

    private var aiNote: String {
        let settings = store.settings
        guard settings.useAI else { return "No photo is sent to an AI. You fill in the details yourself, right after each item." }
        return settings.aiProvider.privacyNote
            + (settings.autoRecognize ? " This starts as soon as an item is in the Inbox." : " This starts only when you tap Recognise in the Inbox.")
            + " Without a key nothing is sent and you fill in the details yourself."
    }

    private func checkAI() async {
        let provider = store.settings.aiProvider
        checkingAI = true
        defer { checkingAI = false }
        let outcome: (String, Bool)
        do {
            try await store.settings.checkAIKey()
            outcome = (provider.keyAcceptedMessage, false)
        } catch { outcome = (error.localizedDescription, true) }
        if provider == store.settings.aiProvider { (aiResult, aiFailed) = outcome }
    }

    private func connect() async {
        guard let address = AppSettings.normalize(url) else { return }
        checking = true
        defer { checking = false }
        do {
            result = "Connected to " + (try await kind.make(url: address, token: token.trimmed).verify())
            failed = false
            let settings = store.settings
            let sameServer = settings.backendKind == kind && AppSettings.normalize(settings.serverURL) == address
            settings.setConnection(kind: kind, url: url, token: token)
            if sameServer { await store.sync() } else { store.connectionChanged() }
        } catch {
            result = error.localizedDescription
            failed = true
        }
    }
}
