import SwiftUI

/// Every item on the server in one list, whatever container it is in.
struct ItemsView: View {
    @Environment(AppStore.self) private var store
    @AppStorage("itemOrder") private var order = ItemOrder.newest
    @State private var search = ""
    @State private var tagID: String?
    @State private var refresh = 0

    /// Nil also when the category was deleted on the server meanwhile.
    private var tag: Tag? { store.state.tags.first { $0.id == tagID } }

    var body: some View {
        NavigationStack {
            List {
                if let tag {
                    HStack {
                        Label(tag.name, systemImage: "tag.fill")
                        Spacer()
                        Button("Show all") { tagID = nil }.buttonStyle(.borderless)
                    }
                }
                ItemRows(filter: ItemFilter(query: search.trimmed, tagID: tag?.id, order: order))
                    .id([refresh, store.uploadedCount])
            }
            .navigationTitle("Items")
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search items")
            .refreshable { await store.sync(); refresh += 1 }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu("Sort and filter", systemImage: "line.3.horizontal.decrease") {
                        Picker("Sort by", selection: $order) { ForEach(ItemOrder.allCases) { Text($0.title).tag($0) } }
                        Picker("Category", selection: $tagID) {
                            Text("All categories").tag(String?.none)
                            ForEach(store.state.tags) { Text($0.name).tag(Optional($0.id)) }
                        }
                        .pickerStyle(.menu)
                    }
                    .accessibilityIdentifier("itemOptions")
                }
            }
            .navigationDestination(for: RemoteItem.self) { ItemDetailView(item: $0) }
        }
    }
}
