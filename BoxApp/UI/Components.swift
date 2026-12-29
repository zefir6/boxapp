import SwiftUI

/// Thumbnail of a photo stored on this device.
struct LocalPhoto: View {
    @Environment(AppStore.self) private var store
    let name: String
    var size: CGFloat = 60
    @State private var image: UIImage?

    var body: some View {
        PhotoFrame(image: image, size: size)
            .task(id: name) {
                let pixels = Int(size * 3)
                guard let data = try? await store.photos.load(name) else { return }
                image = await Task.detached { ImageTools.thumbnail(from: data, maxPixels: pixels) }.value
            }
    }
}

/// Photo stored on the server.
struct RemotePhoto: View {
    @Environment(AppStore.self) private var store
    let itemID: String
    let photoID: String?
    var size: CGFloat = 52
    @State private var image: UIImage?

    var body: some View {
        PhotoFrame(image: image, size: size)
            .task(id: photoID) {
                guard let photoID, let backend = store.settings.backend else { return }
                let pixels = Int(size * 3)
                guard let data = try? await backend.photo(itemID: itemID, photoID: photoID) else { return }
                image = await Task.detached { ImageTools.thumbnail(from: data, maxPixels: pixels) }.value
            }
    }
}

private struct PhotoFrame: View {
    let image: UIImage?
    let size: CGFloat

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Image(systemName: "photo").foregroundStyle(.secondary) }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: min(12, size / 6)))
        .accessibilityHidden(true)
    }
}

/// Wraps children onto as many lines as needed.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, arrange(subviews, width: bounds.width).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + row))
    }
}
