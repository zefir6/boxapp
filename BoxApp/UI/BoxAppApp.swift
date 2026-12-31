import SwiftUI

@main
struct BoxAppApp: App {
    @State private var store = AppStore(settings: AppSettings())
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .onChange(of: phase, initial: true) { _, phase in
                    if phase == .active { store.resume() }
                }
        }
    }
}

enum AppTab: String {
    case capture, inbox, items, browse, settings

    /// Where the user chose to begin.
    static let startKey = "startTab"
    static var start: AppTab { UserDefaults.standard.string(forKey: startKey).flatMap(AppTab.init) ?? .capture }
}

struct RootView: View {
    @Environment(AppStore.self) private var store
    @State private var tab = AppTab.start
    /// Container to show in Browse, after its label was scanned.
    @State private var opened: Place?

    var body: some View {
        if store.settings.isConnected {
            TabView(selection: $tab) {
                SwiftUI.Tab("Capture", systemImage: "camera.fill", value: AppTab.capture) {
                    CaptureView(isActive: tab == .capture) { tab = .inbox }
                }
                SwiftUI.Tab("Inbox", systemImage: "tray.full.fill", value: AppTab.inbox) { InboxView() }
                    .badge(store.state.drafts.count)
                SwiftUI.Tab("Items", systemImage: "list.bullet", value: AppTab.items) { ItemsView() }
                SwiftUI.Tab("Browse", systemImage: "shippingbox.fill", value: AppTab.browse) {
                    BrowseView(opened: $opened) { tab = .capture }
                }
                SwiftUI.Tab("Settings", systemImage: "gearshape.fill", value: AppTab.settings) {
                    NavigationStack { SettingsView() }
                }
            }
            // Not while the key is still being typed in Settings.
            .alert("Send photos to \(store.settings.aiProvider.company)?",
                   isPresented: .constant(store.settings.needsAIConsent && tab != .settings)) {
                Button("Allow") { store.settings.allowAI(); store.resume() }
                Button("Don't use AI", role: .cancel) { store.settings.useAI = false }
            } message: { Text(store.settings.aiProvider.consentText) }
            .onOpenURL { link in
                guard let place = store.place(link: link) else { return }
                opened = place
                tab = .browse
            }
        } else {
            NavigationStack { SettingsView() }
        }
    }
}
