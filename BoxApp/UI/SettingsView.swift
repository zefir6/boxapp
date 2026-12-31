import SwiftUI

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @AppStorage(AppTab.startKey) private var startTab = AppTab.capture
    @State private var kind = BackendKind.local
    @State private var url = ""
    @State private var token = ""
    @State private var checking = false
    @State private var offeringMove = false
    @State private var result: String?
    @State private var failed = false
    @State private var checkingAI = false
    @State private var aiResult: String?
    @State private var aiFailed = false

    var body: some View {
        @Bindable var settings = store.settings
        Form {
            Section {
                Picker("Items are kept", selection: $kind) { ForEach(BackendKind.allCases) { Text($0.whereItemsAre).tag($0) } }
                    .accessibilityIdentifier("backendKind")
                if kind == .homebox {
                    TextField("Server address", text: $url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("API key", text: $token)
                    Button { Task { await connect() } } label: {
                        HStack { Text(settings.backendKind == .homebox ? "Check and save" : "Connect"); if checking { Spacer(); ProgressView() } }
                    }
                    .disabled(checking || token.trimmed.isEmpty || AppSettings.normalize(url) == nil)
                    .confirmationDialog("Move what is on this phone to Homebox?", isPresented: $offeringMove, titleVisibility: .visible) {
                        Button("Move to Homebox") { Task { await switchToHomebox(moving: true) } }
                        Button("Leave it on this phone") { Task { await switchToHomebox(moving: false) } }
                    } message: { Text("Containers, items and photos go through your Inbox and leave this phone once Homebox has them.") }
                } else if settings.backendKind != .local {
                    Button("Use this phone") { store.useThisPhone(); result = nil }
                }
                if let result { Text(result).font(.footnote).foregroundStyle(failed ? Color.red : Color.green) }
            } header: { Text("Storage") } footer: { Text(storageNote) }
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
                    TextField("Language (empty: \(RecognitionContext.phoneLanguage()))", text: $settings.aiLanguage)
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
                if settings.backendKind != .local {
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
            Section { Link("Privacy policy", destination: URL(string: "https://github.com/zefir6/boxapp/blob/main/PRIVACY.md")!) }
        }
        .navigationTitle(settings.isConnected ? "Settings" : "Welcome")
        .onChange(of: settings.aiProvider) { aiResult = nil }
        .onChange(of: settings.useAI) { store.resume() } // releases items waiting for the AI
        .onChange(of: settings.aiKey) { aiResult = nil }
        .onAppear { kind = settings.backendKind; url = settings.serverURL; token = settings.serverToken }
    }

    private var storageNote: String {
        let settings = store.settings
        if kind == .local {
            return settings.backendKind == .local
                ? "No server or account needed. Everything is stored only on this phone and is part of its backup. You can move it to Homebox later."
                : "Your items stay in Homebox, and you start with what is on this phone."
        }
        return AppSettings.normalize(url)?.scheme == "http"
            ? "This address uses http, so the API key is sent unencrypted. Use it only on a network you trust." : ""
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
            result = "Connected to " + (try await HomeboxBackend(baseURL: address, token: token.trimmed).verify())
            failed = false
            let settings = store.settings
            if settings.backendKind == .local {
                let library = try await settings.library.contents()
                if library.items.isEmpty && library.places.isEmpty { await switchToHomebox(moving: false) } else {
                    result = nil
                    offeringMove = true
                }
            } else {
                let sameServer = AppSettings.normalize(settings.serverURL) == address
                settings.setConnection(url: url, token: token)
                if sameServer { await store.sync() } else { store.connectionChanged() }
            }
        } catch { show(error) }
    }

    private func switchToHomebox(moving: Bool) async {
        checking = true
        defer { checking = false }
        do {
            try await store.useHomebox(url: url, token: token, movingLibrary: moving)
            result = moving ? "Moving to Homebox. See the Inbox." : "Connected to Homebox"
            failed = false
        } catch { show(error) }
    }

    private func show(_ error: any Error) {
        result = error.localizedDescription
        failed = true
    }
}
