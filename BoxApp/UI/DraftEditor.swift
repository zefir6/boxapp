import SwiftUI

/// For presenting the editor as a sheet.
struct EditedDraft: Identifiable { let id: UUID }

struct DraftEditor: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: UUID

    @State private var pickingPlace = false
    @State private var newTag = ""
    @FocusState private var naming: Bool

    var body: some View {
        NavigationStack {
            if let draft = store.draft(id) {
                form(draft)
            } else {
                ContentUnavailableView("Saved", systemImage: "checkmark.circle")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            }
        }
    }

    private func form(_ draft: Draft) -> some View {
        Form {
            Section {
                if !draft.photos.isEmpty {
                    ScrollView(.horizontal) {
                        HStack { ForEach(draft.photos, id: \.self) { LocalPhoto(name: $0, size: 150) } }
                    }
                    .scrollIndicators(.hidden)
                }
                if draft.phase == .recognizing {
                    Label("Recognising… you can already type.", systemImage: "sparkles").font(.footnote).foregroundStyle(.secondary)
                }
                if let message = draft.message { Text(message).font(.footnote).foregroundStyle(.orange) }
                if store.unrecognizedDrafts.contains(where: { $0.id == id }) {
                    Button("Recognise", systemImage: "sparkles") { store.recognize([id]) }
                }
            }
            Section {
                TextField("Name", text: binding(\.name, ""), axis: .vertical).font(.headline).focused($naming).accessibilityIdentifier("draftName")
                TextField("Description", text: binding(\.details, ""), axis: .vertical).lineLimit(2...8)
                Stepper("Quantity: \(draft.quantity)", value: binding(\.quantity, 1), in: 1...9999)
                Button { pickingPlace = true } label: {
                    LabeledContent("Container") {
                        Text(draft.placeID == nil ? "Choose" : store.path(draft.placeID))
                            .foregroundStyle(draft.placeID == nil ? Color.orange : Color.secondary)
                    }
                }
                .foregroundStyle(Color.primary)
            }
            Section("Categories") {
                tags(draft)
                HStack {
                    TextField("New category", text: $newTag).onSubmit(addTag)
                    Button("Add", action: addTag).disabled(newTag.trimmed.isEmpty)
                }
            }
            Section("Details") {
                TextField("Manufacturer", text: binding(\.manufacturer, ""))
                TextField("Model", text: binding(\.modelNumber, "")).autocorrectionDisabled()
            }
            Section {
                Button("Delete", role: .destructive) { store.delete(id); dismiss() }
            }
        }
        .disabled(store.uploadingID == id)
        .navigationTitle("Item").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { store.save([id]); dismiss() }.disabled(!draft.canSave || store.uploadingID == id)
            }
        }
        .sheet(isPresented: $pickingPlace) {
            PlacePicker(selection: draft.placeID) { place in store.update(id) { $0.placeID = place } }
        }
        .onAppear {
            // Without help from the AI the name is what has to be typed.
            if draft.name.isEmpty, draft.photos.isEmpty || store.settings.recognizer == nil { naming = true }
            // Editing takes an item back out of the upload queue so half-typed changes are not sent.
            if draft.phase == .queued, store.uploadingID != id { store.update(id) { $0.phase = .review } }
        }
    }

    private func tags(_ draft: Draft) -> some View {
        let known = store.state.tags.map(\.name)
        let all = known + draft.tags.filter { tag in !known.contains { $0.matches(tag) } }
        return FlowLayout {
            ForEach(all, id: \.self) { tag in
                let selected = draft.tags.contains { $0.matches(tag) }
                chip(tag, selected: selected) {
                    store.update(id) { draft in
                        if selected { draft.tags.removeAll { $0.matches(tag) } } else { draft.tags.append(tag) }
                    }
                }
            }
            if let suggestion = draft.suggestedTag {
                chip("+ \(suggestion)", selected: false, highlighted: true) {
                    store.update(id) { $0.tags.append(suggestion); $0.suggestedTag = nil }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func chip(_ text: String, selected: Bool, highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.subheadline)
                .padding(.horizontal, 14).frame(minHeight: 36)
                .foregroundStyle(selected ? Color.white : highlighted ? Color.accentColor : Color.primary)
                .background(selected ? Color.accentColor : Color(.tertiarySystemFill), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func addTag() {
        let tag = newTag.trimmed.clipped(255)
        guard !tag.isEmpty else { return }
        store.update(id) { draft in if !draft.tags.contains(where: { $0.matches(tag) }) { draft.tags.append(tag) } }
        newTag = ""
    }

    private func binding<T>(_ key: WritableKeyPath<Draft, T> & Sendable, _ fallback: T) -> Binding<T> {
        Binding { store.draft(id)?[keyPath: key] ?? fallback } set: { value in store.update(id) { $0[keyPath: key] = value } }
    }
}
