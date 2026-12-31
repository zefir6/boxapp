import SwiftUI

/// For presenting the editor as a sheet.
struct EditedDraft: Identifiable { let id: UUID }

struct DraftEditor: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: UUID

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
            DraftFields(draft: Binding { store.draft(id) ?? draft } set: { new in store.update(id) { $0 = new } }, startsNaming: startsNaming(draft))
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
        .onAppear {
            // Editing takes an item back out of the upload queue so half-typed changes are not sent.
            if draft.phase == .queued, store.uploadingID != id { store.update(id) { $0.phase = .review } }
        }
    }

    /// Without help from the AI the name is what has to be typed.
    private func startsNaming(_ draft: Draft) -> Bool {
        draft.name.isEmpty && (draft.photos.isEmpty || store.settings.recognizer == nil)
    }
}

/// What can be filled in about an item, as sections of a form.
struct DraftFields: View {
    @Environment(AppStore.self) private var store
    @Binding var draft: Draft
    var startsNaming = false

    @State private var pickingPlace = false
    @State private var newTag = ""
    @FocusState private var naming: Bool
    @State private var hasNamed = false

    var body: some View {
        Section {
            TextField("Name", text: $draft.name, axis: .vertical).font(.headline).focused($naming).accessibilityIdentifier("draftName")
                .onAppear {
                    if startsNaming, !hasNamed { naming = true }
                    hasNamed = true // not again when it scrolls back into view
                }
            TextField("Description", text: $draft.details, axis: .vertical).lineLimit(2...8)
            Stepper("Quantity: \(draft.quantity)", value: $draft.quantity, in: 1...9999)
            Button { pickingPlace = true } label: {
                LabeledContent("Container") {
                    Text(draft.placeID == nil ? "Choose" : store.path(draft.placeID))
                        .foregroundStyle(draft.placeID == nil ? Color.orange : Color.secondary)
                }
            }
            .foregroundStyle(Color.primary)
            .sheet(isPresented: $pickingPlace) { PlacePicker(selection: draft.placeID) { draft.placeID = $0 } }
        }
        Section("Categories") {
            tags
            HStack {
                TextField("New category", text: $newTag).onSubmit(addTag)
                Button("Add", action: addTag).disabled(newTag.trimmed.isEmpty)
            }
        }
        Section("Details") {
            TextField("Manufacturer", text: $draft.manufacturer)
            TextField("Model", text: $draft.modelNumber).autocorrectionDisabled()
        }
    }

    private var tags: some View {
        let known = store.state.tags.map(\.name)
        let all = known + draft.tags.filter { tag in !known.contains { $0.matches(tag) } }
        return FlowLayout {
            ForEach(all, id: \.self) { tag in
                let selected = draft.tags.contains { $0.matches(tag) }
                chip(tag, selected: selected) {
                    if selected { draft.tags.removeAll { $0.matches(tag) } } else { draft.tags.append(tag) }
                }
            }
            if let suggestion = draft.suggestedTag {
                chip("+ \(suggestion)", selected: false, highlighted: true) {
                    draft.tags.append(suggestion)
                    draft.suggestedTag = nil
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
        if !draft.tags.contains(where: { $0.matches(tag) }) { draft.tags.append(tag) }
        newTag = ""
    }
}
