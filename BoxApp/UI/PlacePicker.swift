import SwiftUI

/// Pick a container or create one without leaving the flow.
struct PlacePicker: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let selection: String?
    var title = "Container"
    /// Not offered, and neither is anything in it.
    var excluding: String?
    /// Offers the top level too, when set.
    var onTopLevel: (() -> Void)?
    let onSelect: (String) -> Void

    @State private var search = ""
    @State private var creating: NewPlace?

    private func offered(_ place: Place) -> Bool { !store.isInside(place.id, excluding) }

    var body: some View {
        let recent = store.recentPlaces.filter(offered)
        let tree = store.placeTree.filter { offered($0.place) }
        NavigationStack {
            List {
                if search.trimmed.isEmpty {
                    if let onTopLevel {
                        Button { onTopLevel(); dismiss() } label: {
                            HStack {
                                Text("Top level").foregroundStyle(Color.primary)
                                Spacer()
                                if selection == nil { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                        }
                    }
                    if !recent.isEmpty {
                        Section("Recent") { ForEach(recent) { row($0, title: store.path($0.id)) } }
                    }
                    Section("All containers") {
                        ForEach(tree, id: \.place.id) { row($0.place, title: $0.place.name, depth: $0.depth) }
                    }
                } else {
                    ForEach(tree.map(\.place).filter { $0.name.localizedStandardContains(search.trimmed) }) {
                        row($0, title: store.path($0.id))
                    }
                    Button { creating = NewPlace(name: search.trimmed, parentID: store.place(selection)?.id) } label: {
                        Label("Create “\(search.trimmed)”", systemImage: "plus.circle.fill")
                    }
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find or create")
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("New container", systemImage: "plus") { creating = NewPlace(name: "", parentID: store.place(selection)?.id) }
                }
            }
            .sheet(item: $creating) { new in
                NewPlaceSheet(new: new) { choose($0) }
            }
        }
    }

    private func row(_ place: Place, title: String, depth: Int = 0) -> some View {
        Button { choose(place) } label: {
            HStack {
                Text(title).foregroundStyle(Color.primary).padding(.leading, CGFloat(depth) * 18)
                Spacer()
                if place.isLocal { Image(systemName: "icloud.slash").foregroundStyle(.secondary).accessibilityLabel("Not synced yet") }
                if place.id == selection { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .contentShape(.rect)
        }
    }

    private func choose(_ place: Place) {
        onSelect(place.id)
        dismiss()
    }
}

struct NewPlace: Identifiable {
    let id = UUID()
    var name: String
    var parentID: String?
}

struct NewPlaceSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var new: NewPlace
    var onCreate: (Place) -> Void = { _ in }
    @FocusState private var nameFocused: Bool
    @AppStorage("labelAfterCreate") private var makeLabel = false
    /// Set while the label of the new container is shown.
    @State private var created: Place?
    @State private var detent = PresentationDetent.medium

    var body: some View {
        NavigationStack {
            if let created {
                LabelsView(placeIDs: [created.id])
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { finish(created) } } }
            } else { form }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .interactiveDismissDisabled(created != nil) // swiping away would skip selecting the container
    }

    private var form: some View {
        Form {
            TextField("Name, e.g. Box 12", text: $new.name).focused($nameFocused).submitLabel(.done).onSubmit(create)
                .accessibilityIdentifier("newPlaceName")
            Picker("Inside", selection: $new.parentID) {
                Text("Top level").tag(String?.none)
                ForEach(store.placeTree, id: \.place.id) { Text(store.path($0.place.id)).tag(String?.some($0.place.id)) }
            }
            .pickerStyle(.navigationLink)
            Toggle("Make a QR label", isOn: $makeLabel).accessibilityIdentifier("makeLabel")
        }
        .navigationTitle("New container").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Create", action: create).disabled(new.name.trimmed.isEmpty) }
        }
        .onAppear { nameFocused = true }
    }

    private func create() {
        guard !new.name.trimmed.isEmpty else { return }
        let place = store.createPlace(name: new.name, parentID: new.parentID)
        if makeLabel { created = place; detent = .large } else { finish(place) }
    }

    private func finish(_ place: Place) {
        dismiss()
        onCreate(store.place(place.id) ?? place) // it may have got its server id meanwhile
    }
}
