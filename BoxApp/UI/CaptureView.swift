import PhotosUI
import SwiftUI

/// The home screen: pick a container once, then keep shooting. Everything else happens in the background.
struct CaptureView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var phase
    let isActive: Bool
    let openInbox: () -> Void

    @State private var camera = Camera()
    @State private var pickingPlace = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var busy = false
    @State private var error: String?
    @State private var addedCount = 0
    @State private var editing: EditedDraft?
    @AppStorage("captureMultiple") private var severalItems = false

    /// Only the AI can split a photo into several items.
    private var hasAI: Bool { store.settings.recognizer != nil }
    private var multiple: Bool { severalItems && hasAI }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            preview
            VStack(spacing: 12) {
                topBar
                Spacer()
                if let error {
                    Text(error).font(.footnote).padding(8).background(.red.opacity(0.85), in: .capsule).foregroundStyle(.white)
                }
                if !store.state.captured.isEmpty { strip }
                controls
            }
            .padding()
        }
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $pickingPlace) {
            PlacePicker(selection: store.state.currentPlaceID) { store.selectPlace($0) }
        }
        .sheet(item: $editing) { DraftEditor(id: $0.id) }
        .task(id: isActive && phase == .active) {
            if isActive && phase == .active { await camera.start() } else { camera.stop() }
        }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { await importPhotos(items) }
        }
        .sensoryFeedback(.impact, trigger: store.state.captured.count) { $1 > $0 }
        .sensoryFeedback(.success, trigger: addedCount)
    }

    @ViewBuilder private var preview: some View {
        switch camera.status {
        case .running: CameraPreview(session: camera.session).ignoresSafeArea(edges: .top)
        case .idle: Color.clear
        case .denied:
            ContentUnavailableView {
                Label("Camera access is off", systemImage: "camera")
            } description: {
                Text("Allow it in Settings, or add photos from your library.")
            } actions: {
                Button("Open Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
            }
        case .unavailable:
            ContentUnavailableView("No camera", systemImage: "camera", description: Text("Add photos from your library."))
        }
    }

    private var topBar: some View {
        HStack {
            Button { pickingPlace = true } label: {
                HStack {
                    Image(systemName: "shippingbox.fill")
                    Text(store.currentPlace == nil ? "Choose container" : store.path(store.state.currentPlaceID))
                        .lineLimit(1).truncationMode(.head)
                    Image(systemName: "chevron.down").font(.caption)
                }
                .fontWeight(.semibold)
                .padding(.horizontal, 16).frame(minHeight: 44)
                .background(.ultraThinMaterial, in: .capsule)
            }
            .accessibilityIdentifier("placeButton")
            Spacer()
            if camera.hasTorch {
                Button { camera.torch.toggle() } label: {
                    Image(systemName: camera.torch ? "bolt.fill" : "bolt.slash")
                        .frame(width: 44, height: 44).background(.ultraThinMaterial, in: .circle)
                }
                .accessibilityLabel(camera.torch ? "Turn light off" : "Turn light on")
            }
        }
        .tint(.white)
    }

    private var strip: some View {
        ScrollView(.horizontal) {
            HStack {
                ForEach(store.state.captured, id: \.self) { name in
                    LocalPhoto(name: name, size: 64).overlay(alignment: .topTrailing) {
                        Button { store.removeCaptured(name) } label: {
                            Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.7)).font(.title3)
                                .frame(width: 36, height: 36, alignment: .topTrailing).contentShape(.rect)
                        }
                        .accessibilityLabel("Remove photo")
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private var controls: some View {
        VStack(spacing: 16) {
            if hasAI {
                Picker("Photo contents", selection: $severalItems) {
                    Text("One item").tag(false)
                    Text("Several items").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(4).background(.ultraThinMaterial, in: .rect(cornerRadius: 12))
            }

            HStack {
                PhotosPicker(selection: $picked, maxSelectionCount: 10, matching: .images) {
                    Image(systemName: "photo.on.rectangle").font(.title2)
                        .frame(width: 64, height: 56).background(.ultraThinMaterial, in: .rect(cornerRadius: 16))
                }
                .accessibilityLabel("Add from library")
                Spacer()
                Button { Task { await shoot() } } label: {
                    Circle().fill(.white).frame(width: 68, height: 68)
                        .padding(5).overlay(Circle().stroke(.white, lineWidth: 3))
                        .opacity(busy ? 0.5 : 1)
                }
                .disabled(busy)
                .accessibilityLabel("Take photo").accessibilityIdentifier("shutter")
                Spacer()
                trailingButton
            }
            .tint(.white)
        }
    }

    @ViewBuilder private var trailingButton: some View {
        if store.state.captured.isEmpty {
            Button(action: openInbox) {
                VStack(spacing: 2) {
                    Text("\(store.state.drafts.count)").font(.headline)
                    Text("Inbox").font(.caption2)
                }
                .frame(width: 64, height: 56).background(.ultraThinMaterial, in: .rect(cornerRadius: 16))
            }
        } else {
            Button {
                let id = store.finishCapture(multiple: multiple)
                addedCount += 1
                if !hasAI { editing = id.map(EditedDraft.init) } // nobody else will fill it in
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "checkmark").font(.headline)
                    Text("Done").font(.caption2)
                }
                .frame(width: 64, height: 56).background(.green, in: .rect(cornerRadius: 16))
            }
            .disabled(busy)
            .accessibilityIdentifier("finishItem")
        }
    }

    private func shoot() async {
        busy = true
        defer { busy = false }
        error = nil
        do {
            #if targetEnvironment(simulator)
            try await add(SamplePhoto.make())
            #else
            try await add(await camera.capture())
            #endif
        } catch { self.error = error.localizedDescription }
    }

    private func add(_ photo: Data) async throws {
        try await store.addCaptured(photo, multiple: multiple)
        if store.settings.onePhotoPerItem { addedCount += 1 }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        busy = true
        defer { busy = false }
        error = nil
        for item in items {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw AppError("Could not load a photo") }
                try await add(data)
            } catch { self.error = error.localizedDescription }
        }
    }
}

#if targetEnvironment(simulator)
/// The simulator has no camera, so its shutter produces a drawing.
enum SamplePhoto {
    @MainActor static func make() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 1600)).jpegData(withCompressionQuality: 0.9) { context in
            UIColor(hue: .random(in: 0...1), saturation: 0.4, brightness: 0.9, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: 1600))
            UIImage(systemName: "hammer.fill")?.withTintColor(.darkGray).draw(in: CGRect(x: 250, y: 450, width: 700, height: 700))
        }
    }
}
#endif
