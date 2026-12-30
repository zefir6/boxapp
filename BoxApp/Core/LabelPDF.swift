import CoreImage.CIFilterBuiltins
import UIKit

/// What is printed for one container.
struct PlaceLabel: Equatable, Sendable {
    var name: String
    /// Where the container is, e.g. "Garage › Shelf". May be empty.
    var location: String
    var url: URL
}

enum LabelFormat: String, CaseIterable, Identifiable, Sendable {
    case small, large, roll

    var id: String { rawValue }
    var title: String {
        switch self {
        case .small: "A4, 24 per page (70 × 37 mm)"
        case .large: "A4, 8 per page (105 × 74 mm)"
        case .roll: "Label printer (62 × 29 mm)"
        }
    }

    /// Millimetres.
    private var label: (width: Double, height: Double) {
        switch self {
        case .small: (70, 37)
        case .large: (105, 74)
        case .roll: (62, 29)
        }
    }
    private var grid: (columns: Int, rows: Int) {
        switch self {
        case .small: (3, 8)
        case .large: (2, 4)
        case .roll: (1, 1)
        }
    }

    private static let pointsPerMillimetre = 72 / 25.4
    var labelSize: CGSize { CGSize(width: label.width * Self.pointsPerMillimetre, height: label.height * Self.pointsPerMillimetre) }
    var pageSize: CGSize {
        self == .roll ? labelSize : CGSize(width: 210 * Self.pointsPerMillimetre, height: 297 * Self.pointsPerMillimetre)
    }
    var perPage: Int { grid.columns * grid.rows }

    func frame(_ index: Int) -> CGRect {
        let size = labelSize
        let left = (pageSize.width - size.width * Double(grid.columns)) / 2
        let top = (pageSize.height - size.height * Double(grid.rows)) / 2
        return CGRect(x: left + size.width * Double(index % grid.columns), y: top + size.height * Double(index / grid.columns),
                      width: size.width, height: size.height)
    }
}

/// Draws container labels: QR code on the left, name and location on the right.
enum LabelPDF {
    static func make(_ labels: [PlaceLabel], format: LabelFormat) -> Data {
        let page = CGRect(origin: .zero, size: format.pageSize)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            for (index, label) in labels.enumerated() {
                if index % format.perPage == 0 { context.beginPage() }
                let frame = format.frame(index % format.perPage)
                if format.perPage > 1 { // cutting guide
                    UIColor(white: 0.85, alpha: 1).setStroke()
                    let border = UIBezierPath(rect: frame)
                    border.lineWidth = 0.25
                    border.stroke()
                }
                draw(label, in: frame)
            }
        }
    }

    static func preview(_ label: PlaceLabel, format: LabelFormat) -> UIImage {
        let bounds = CGRect(origin: .zero, size: format.labelSize)
        let options = UIGraphicsImageRendererFormat()
        options.scale = 4
        return UIGraphicsImageRenderer(bounds: bounds, format: options).image { context in
            UIColor.white.setFill()
            context.fill(bounds)
            draw(label, in: bounds)
        }
    }

    private static func draw(_ label: PlaceLabel, in frame: CGRect) {
        // Generous, because many printers cannot print close to the paper edge.
        let area = frame.insetBy(dx: frame.height * 0.13, dy: frame.height * 0.13)
        let side = min(area.height, area.width * 0.55)
        if let code = qrCode(label.url.absoluteString), let context = UIGraphicsGetCurrentContext() {
            context.saveGState()
            context.interpolationQuality = .none
            UIImage(cgImage: code).draw(in: CGRect(x: area.minX, y: area.midY - side / 2, width: side, height: side))
            context.restoreGState()
        }

        let gap = frame.height * 0.1
        let width = area.width - side - gap
        let location = label.location.isEmpty ? nil
            : fitted(label.location, bold: false, from: frame.height * 0.09, in: CGSize(width: width, height: area.height * 0.35))
        let locationHeight = location.map { $0.size.height + gap * 0.4 } ?? 0
        let name = fitted(label.name, bold: true, from: frame.height * 0.22, in: CGSize(width: width, height: area.height - locationHeight))
        let x = area.minX + side + gap
        let y = area.midY - (name.size.height + locationHeight) / 2
        name.text.draw(with: CGRect(x: x, y: y, width: width, height: name.size.height), options: textOptions, context: nil)
        location?.text.draw(with: CGRect(x: x, y: y + name.size.height + gap * 0.4, width: width, height: location!.size.height),
                            options: textOptions, context: nil)
    }

    private static let textOptions: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine]

    /// Shrinks the text until it fits without breaking words; very long text ends in "…".
    private static func fitted(_ text: String, bold: Bool, from start: CGFloat, in space: CGSize) -> (text: NSAttributedString, size: CGSize) {
        let smallest: CGFloat = 5
        var size = max(start, smallest)
        while true {
            let font = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
            let result = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.black])
            let height = result.boundingRect(with: CGSize(width: space.width, height: .infinity), options: textOptions, context: nil).height
            let widestWord = text.split(separator: " ").map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
            if (height <= space.height && widestWord <= space.width) || size <= smallest {
                return (result, CGSize(width: space.width, height: min(ceil(height), space.height)))
            }
            size = max(size - 0.5, smallest)
        }
    }

    private static func qrCode(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        // Many pixels per module, so that printers which smooth images keep the edges sharp.
        guard let image = filter.outputImage?.samplingNearest().transformed(by: .init(scaleX: 12, y: 12)) else { return nil }
        return CIContext().createCGImage(image, from: image.extent)
    }
}
