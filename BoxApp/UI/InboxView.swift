import SwiftUI

/// Everything photographed but not yet on the server.
struct InboxView: View {
    @Environment(AppStore.self) private var store
    @State private var editing: EditedDraft?

    var body: some View {
        NavigationStack {
            List {
                if let error = store.syncError {
                    Label(error, systemImage: "exclamationmark.icloud").font(.footnote).foregroundStyle(.orange)
                }
                if !store.unrecognizedDrafts.isEmpty {
                    Button("Recognise all (\(store.unrecognizedDrafts.count))", systemImage: "sparkles") {
                        store.recognize(store.unrecognizedDrafts.map(\.id))
                    }
                    .accessibilityIdentifier("recognizeAll")
                }
                ForEach(store.state.drafts.reversed()) { draft in
                    Button { editing = EditedDraft(id: draft.id) } label: { DraftRow(draft: draft) }
                        .disabled(draft.id == store.uploadingID)
                        .swipeActions(edge: .trailing) {
                            if draft.id != store.uploadingID {
                                Button("Delete", role: .destructive) { store.delete(draft.id) }
                            }
                        }
                        .swipeActions(edge: .leading) {
                            if draft.canSave, draft.phase != .queued {
                                Button("Save") { store.save([draft.id]) }.tint(.green)
                            }
                        }
                }
            }
            .overlay {
                if store.state.drafts.isEmpty {
                    ContentUnavailableView("All done", systemImage: "checkmark.circle",
                                           description: Text("Things you photograph appear here until they are saved to \(store.settings.backendKind.title)."))
                }
            }
            .refreshable { store.resume(); await store.sync() }
            .navigationTitle("Inbox")
            .toolbar {
                Button("Add without photo", systemImage: "plus") { editing = EditedDraft(id: store.addBlankDraft()) }
            }
            .safeAreaInset(edge: .bottom) {
                if !store.readyDrafts.isEmpty {
                    Button { store.save(store.readyDrafts.map(\.id)) } label: {
                        Text("Save all (\(store.readyDrafts.count))").frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent).padding()
                    .accessibilityIdentifier("saveAll")
                }
            }
            .sheet(item: $editing, onDismiss: store.discardBlankDrafts) { DraftEditor(id: $0.id) }
        }
    }
}

private struct DraftRow: View {
    @Environment(AppStore.self) private var store
    let draft: Draft

    var body: some View {
        HStack(spacing: 12) {
            LocalPhoto(name: draft.photos.first ?? "")
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(draft.name.isEmpty ? Color.secondary : Color.primary).lineLimit(2)
                if draft.placeID == nil {
                    Label("Choose container", systemImage: "shippingbox").font(.subheadline).foregroundStyle(Color.orange)
                } else {
                    Text(store.path(draft.placeID)).font(.subheadline).foregroundStyle(Color.secondary).lineLimit(1).truncationMode(.head)
                }
                if !draft.tags.isEmpty { Text(draft.tags.joined(separator: ", ")).font(.caption).foregroundStyle(Color.secondary) }
                if let message = draft.message {
                    Text(message).font(.caption).foregroundStyle(draft.phase == .failed ? Color.red : Color.orange).lineLimit(3)
                }
            }
            Spacer(minLength: 0)
            status
        }
        .contentShape(.rect)
    }

    private var title: String {
        if !draft.name.isEmpty { return draft.quantity > 1 ? "\(draft.quantity) × \(draft.name)" : draft.name }
        return draft.phase == .recognizing ? "Recognising…" : "Needs a name"
    }

    @ViewBuilder private var status: some View {
        if draft.id == store.uploadingID { ProgressView().accessibilityLabel("Uploading") } else {
            switch draft.phase {
            case .recognizing:
                Image(systemName: "sparkles").symbolEffect(.pulse).foregroundStyle(.tint).accessibilityLabel("Recognising")
            case .review: EmptyView()
            case .queued: Image(systemName: "icloud.and.arrow.up").foregroundStyle(Color.secondary).accessibilityLabel("Waiting to upload")
            case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).accessibilityLabel("Failed")
            }
        }
    }
}
