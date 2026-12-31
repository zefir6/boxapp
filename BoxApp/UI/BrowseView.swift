import SwiftUI

/// What is already on the server: containers, their contents, and search.
struct BrowseView: View {
    @Environment(AppStore.self) private var store
    @Binding var opened: Place?
    let startCapture: () -> Void
    @State private var search = ""
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if search.trimmed.isEmpty { PlaceContents(placeID: nil, startCapture: startCapture) }
                else { List { ItemRows(filter: ItemFilter(query: search.trimmed)) } }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search all items")
            .navigationDestination(for: Place.self) { PlaceContents(placeID: $0.id, startCapture: startCapture) }
            .navigationDestination(for: RemoteItem.self) { ItemDetailView(item: $0) }
        }
        .onChange(of: opened, initial: true) {
            guard let place = opened else { return }
            search = ""
            path = NavigationPath([place])
            opened = nil
        }
    }
}

private struct PlaceContents: View {
    @Environment(AppStore.self) private var store
    let placeID: String?
    let startCapture: () -> Void
    @State private var creating: NewPlace?
    @State private var showLabels = false
    @State private var refresh = 0
    @State private var renaming: Place?
    @State private var moving: Place?
    @State private var newName = ""
    @State private var problem: String?

    var body: some View {
        List {
            if let place = store.place(placeID) {
                Button { moving = place } label: {
                    LabeledContent {
                        Text(place.parentID == nil ? "Top level" : store.path(place.parentID)).foregroundStyle(Color.accentColor)
                    } label: { Text("Inside").foregroundStyle(Color.primary) }
                }
                .accessibilityIdentifier("movePlace").accessibilityHint("Moves this container")
            }
            Section(placeID == nil ? "" : "Containers") {
                ForEach(store.children(of: placeID)) { place in
                    NavigationLink(value: place) { Label(place.name, systemImage: "shippingbox") }
                        .contextMenu {
                            Button("Move", systemImage: "folder") { moving = place }
                            Button("Rename", systemImage: "pencil") { rename(place) }
                            if store.editableBackend != nil {
                                Button("Delete", systemImage: "trash", role: .destructive) { delete(place) }
                            }
                        }
                }
                Button("New container", systemImage: "plus") { creating = NewPlace(name: "", parentID: placeID.map(store.resolve)) }
            }
            if let place = store.place(placeID), !place.isLocal {
                Section("Items") { ItemRows(filter: ItemFilter(placeID: place.id)).id([refresh, store.uploadedCount]) }
            }
        }
        .navigationTitle(store.place(placeID)?.name ?? "Browse")
        .refreshable { await store.sync(); refresh += 1 }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(placeID == nil ? "QR labels" : "QR label", systemImage: "qrcode") { showLabels = true }
            }
            if let place = store.place(placeID) {
                ToolbarItem(placement: .primaryAction) {
                    Button("Rename", systemImage: "pencil") { rename(place) }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Add items here", systemImage: "camera") { store.selectPlace(place.id); startCapture() }
                }
            }
        }
        .alert("Rename container", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }, presenting: renaming) { place in
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { store.renamePlace(place.id, to: newName) }
        } message: { _ in Text("Printed QR labels keep working, but show the old name.") }
        .alert("Could not delete", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) {
            Button("OK", role: .cancel) {}
        } message: { Text(problem ?? "") }
        .sheet(item: $moving) { place in
            PlacePicker(selection: place.parentID, title: "Move “\(place.name)” into", excluding: place.id,
                        onTopLevel: { store.movePlace(place.id, to: nil) }) { store.movePlace(place.id, to: $0) }
        }
        .sheet(item: $creating) { NewPlaceSheet(new: $0) }
        .sheet(isPresented: $showLabels) {
            if let placeID {
                NavigationStack {
                    LabelsView(placeIDs: [placeID])
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showLabels = false } } }
                }
            } else { LabelSelectionView() }
        }
    }

    private func delete(_ place: Place) {
        Task { do { try await store.deletePlace(place.id) } catch { problem = error.localizedDescription } }
    }

    private func rename(_ place: Place) {
        newName = place.name
        renaming = place
    }
}

/// Paged list of server items. Starts over when the filter changes.
struct ItemRows: View {
    let filter: ItemFilter

    var body: some View { LoadedItemRows(filter: filter).id(filter) }
}

private struct LoadedItemRows: View {
    @Environment(AppStore.self) private var store
    let filter: ItemFilter
    @State private var items: [RemoteItem] = []
    @State private var page = 0
    @State private var hasMore = true
    @State private var error: String?

    var body: some View {
        ForEach(items) { item in
            NavigationLink(value: item) {
                HStack(spacing: 12) {
                    RemotePhoto(itemID: item.id, photoID: item.imageID)
                    VStack(alignment: .leading) {
                        Text(item.quantity > 1 ? "\(item.quantity) × \(item.name)" : item.name)
                        if filter.placeID == nil, let place = item.placeName { Text(place).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        if let error {
            Text(error).font(.footnote).foregroundStyle(.orange)
        } else if hasMore {
            ProgressView().frame(maxWidth: .infinity).task(id: page) { await loadNext() }
        } else if items.isEmpty {
            Text("No items").foregroundStyle(.secondary)
        }
    }

    private func loadNext() async {
        guard let backend = store.settings.backend else { return }
        do {
            if !filter.query.isEmpty { try await Task.sleep(for: .milliseconds(300)) } // wait until typing pauses
            let result = try await backend.items(filter, page: page + 1)
            let known = Set(items.map(\.id))
            items += result.items.filter { !known.contains($0.id) }
            hasMore = !result.items.isEmpty && items.count < result.total
            page += 1
        } catch where error.isCancelled {
        } catch { self.error = error.localizedDescription }
    }
}

struct ItemDetailView: View {
    @Environment(AppStore.self) private var store
    let item: RemoteItem
    @Environment(\.dismiss) private var dismiss
    @State private var detail: RemoteItemDetail?
    @State private var error: String?
    @State private var editing = false
    @State private var confirmingDelete = false

    var body: some View {
        List {
            if let detail, !detail.photoIDs.isEmpty {
                ScrollView(.horizontal) {
                    HStack { ForEach(detail.photoIDs, id: \.self) { RemotePhoto(itemID: item.id, photoID: $0, size: 240) } }
                }
                .scrollIndicators(.hidden)
            }
            let shown = detail?.item ?? item
            Section {
                if !shown.description.isEmpty { Text(shown.description) }
                LabeledContent("Quantity", value: "\(shown.quantity)")
                if let place = shown.placeName { LabeledContent("Container", value: place) }
                if !shown.tagNames.isEmpty { LabeledContent("Categories", value: shown.tagNames.joined(separator: ", ")) }
                if let detail, !detail.manufacturer.isEmpty { LabeledContent("Manufacturer", value: detail.manufacturer) }
                if let detail, !detail.modelNumber.isEmpty { LabeledContent("Model", value: detail.modelNumber) }
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
            if let url = store.settings.backend?.webURL(itemID: item.id) {
                Link("Edit in \(store.settings.backendKind.title)", destination: url)
            }
            if store.editableBackend != nil {
                Button("Delete", role: .destructive) { confirmingDelete = true }
                    .confirmationDialog("Delete “\(shown.name)” and its photos?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                        Button("Delete item", role: .destructive) { Task { await delete() } }
                    }
            }
        }
        .navigationTitle(detail?.item.name ?? item.name).navigationBarTitleDisplayMode(.inline)
        .toolbar { if store.editableBackend != nil, detail != nil { Button("Edit") { editing = true } } }
        .sheet(isPresented: $editing) { if let detail { ItemEditor(detail: detail) } }
        .task(id: store.uploadedCount) {
            do { detail = try await store.settings.backend?.itemDetail(id: item.id) }
            catch where error.isCancelled {} catch { self.error = error.localizedDescription }
        }
    }

    private func delete() async {
        do { try await store.deleteItem(item.id); dismiss() } catch { self.error = error.localizedDescription }
    }
}
