import SwiftUI

/// Preview, print or share the QR labels of the given containers.
struct LabelsView: View {
    @Environment(AppStore.self) private var store
    let placeIDs: [String]
    @AppStorage("labelFormat") private var format = LabelFormat.small
    @State private var copies = 1

    var body: some View {
        let labels = placeIDs.compactMap { store.label(for: $0) }
        let printed = labels.flatMap { Array(repeating: $0, count: copies) }
        List {
            if let first = labels.first {
                Section {
                    Image(uiImage: LabelPDF.preview(first, format: format)).resizable().scaledToFit()
                        .clipShape(.rect(cornerRadius: 8))
                        .accessibilityLabel("Label for \(first.name)").accessibilityIdentifier("labelPreview")
                } footer: {
                    Text((labels.count > 1 ? "First of \(labels.count) labels. " : "")
                         + "Scan it with the iPhone camera to open the container in \(store.settings.backendKind.title).")
                }
                Section {
                    Picker("Size", selection: $format) { ForEach(LabelFormat.allCases) { Text($0.title).tag($0) } }
                        .pickerStyle(.navigationLink)
                    Stepper("Copies of each: \(copies)", value: $copies, in: 1...10)
                }
                Section {
                    Button("Print", systemImage: "printer") { LabelPrinter.shared.print(printed, format: format) }
                    ShareLink(item: LabelFile(labels: printed, format: format), preview: SharePreview("QR labels")) {
                        Label("Share PDF", systemImage: "square.and.arrow.up")
                    }
                }
            }
            if labels.count < placeIDs.count {
                Section {
                    if store.isSyncing { ProgressView().frame(maxWidth: .infinity) } else {
                        Text(store.syncError ?? "Not on the server yet.").font(.footnote).foregroundStyle(.orange)
                        Button("Sync now") { Task { await store.sync() } }
                    }
                } footer: {
                    if store.settings.backendKind != .local { Text("A label needs the container to be on the server first. If you are offline, make it later under Browse.") }
                }
            }
        }
        .navigationTitle(placeIDs.count == 1 ? "QR label" : "QR labels").navigationBarTitleDisplayMode(.inline)
    }
}

/// Choose several containers to print on one sheet.
struct LabelSelectionView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []

    var body: some View {
        let places = store.placeTree.filter { !$0.place.isLocal }
        let chosen = places.map(\.place.id).filter(selected.contains)
        NavigationStack {
            List(places, id: \.place.id) { place, depth in
                Button { if selected.remove(place.id) == nil { selected.insert(place.id) } } label: {
                    HStack {
                        Text(place.name).foregroundStyle(Color.primary).padding(.leading, CGFloat(depth) * 18)
                        Spacer()
                        Image(systemName: selected.contains(place.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(.tint)
                    }
                    .contentShape(.rect)
                }
                .accessibilityAddTraits(selected.contains(place.id) ? .isSelected : [])
            }
            .navigationTitle("QR labels").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    NavigationLink("Next") { LabelsView(placeIDs: chosen) }.disabled(chosen.isEmpty)
                }
                ToolbarItem(placement: .bottomBar) {
                    Button(chosen.count == places.count ? "Select none" : "Select all") {
                        selected = chosen.count == places.count ? [] : Set(places.map(\.place.id))
                    }
                }
            }
        }
    }
}

private struct LabelFile: Transferable {
    let labels: [PlaceLabel]
    let format: LabelFormat

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { LabelPDF.make($0.labels, format: $0.format) }
            .suggestedFileName("QR labels.pdf")
    }
}

@MainActor
private final class LabelPrinter: NSObject, UIPrintInteractionControllerDelegate {
    static let shared = LabelPrinter()
    private var pageSize = CGSize.zero

    func print(_ labels: [PlaceLabel], format: LabelFormat) {
        pageSize = format.pageSize
        let info = UIPrintInfo.printInfo()
        info.jobName = "QR labels"
        info.outputType = .grayscale
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.delegate = self
        controller.printingItem = LabelPDF.make(labels, format: format)
        controller.present(animated: true)
    }

    func printInteractionController(_ controller: UIPrintInteractionController, choosePaper papers: [UIPrintPaper]) -> UIPrintPaper {
        UIPrintPaper.bestPaper(forPageSize: pageSize, withPapersFrom: papers)
    }
}
