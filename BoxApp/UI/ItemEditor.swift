import SwiftUI

/// Changes an item that is already stored. Only for backends that allow it; Homebox has its own web page for that.
struct ItemEditor: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State var draft: Draft
    @State private var saving = false
    @State private var error: String?

    init(detail: RemoteItemDetail) {
        id = detail.item.id
        var draft = Draft(photos: [], placeID: detail.placeID, phase: .review)
        draft.name = detail.item.name
        draft.details = detail.item.description
        draft.quantity = detail.item.quantity
        draft.tags = detail.item.tagNames
        draft.manufacturer = detail.manufacturer
        draft.modelNumber = detail.modelNumber
        _draft = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
                DraftFields(draft: $draft)
            }
            .disabled(saving)
            .navigationTitle("Edit item").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { Task { await save() } }.disabled(!draft.canSave || saving) }
            }
        }
        .interactiveDismissDisabled()
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do { try await store.updateItem(id, from: draft); dismiss() } catch { self.error = error.localizedDescription }
    }
}
