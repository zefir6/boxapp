import CoreImage
import PDFKit
import Testing
@testable import BoxApp

struct LabelTests {
    private func labels(_ count: Int) -> [PlaceLabel] {
        (0..<count).map {
            PlaceLabel(name: "Pudło \($0)", location: "Garaż › Regał",
                       url: URL(string: "https://homebox.example.com/location/ff60f269-5681-4f96-ae32-7bacdfa2\(1000 + $0)")!)
        }
    }

    /// Reads the codes back from the finished page, as a camera would.
    private func scan(_ page: PDFPage) throws -> Set<String> {
        let size = page.bounds(for: .mediaBox).size
        let image = page.thumbnail(of: CGSize(width: size.width * 4, height: size.height * 4), for: .mediaBox)
        let detector = try #require(CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        let input = CIImage(cgImage: try #require(image.cgImage))
        return Set(detector.features(in: input).compactMap { ($0 as? CIQRCodeFeature)?.messageString })
    }

    /// Names may wrap, so line breaks count as spaces.
    private func text(_ page: PDFPage?) -> String {
        (page?.string ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    @Test(arguments: LabelFormat.allCases) func codesAndNamesAreReadable(format: LabelFormat) throws {
        let label = labels(1)[0]
        let document = try #require(PDFDocument(data: LabelPDF.make([label], format: format)))
        let page = try #require(document.page(at: 0))
        #expect(try scan(page) == [label.url.absoluteString])
        #expect(text(page).contains("Pudło 0"))
        let size = page.bounds(for: .mediaBox).size
        #expect(abs(size.width - format.pageSize.width) < 1 && abs(size.height - format.pageSize.height) < 1)
    }

    @Test func startsNewPageWhenFull() throws {
        let document = try #require(PDFDocument(data: LabelPDF.make(labels(25), format: .small)))
        #expect(document.pageCount == 2)
        #expect(text(document.page(at: 0)).contains("Pudło 23"))
        #expect(text(document.page(at: 1)).contains("Pudło 24"))
    }

    @Test(arguments: LabelFormat.allCases) func labelsStayOnThePage(format: LabelFormat) {
        let page = CGRect(origin: .zero, size: format.pageSize).insetBy(dx: -0.01, dy: -0.01)
        for index in 0..<format.perPage { #expect(page.contains(format.frame(index))) }
    }

    @Test func longNamesKeepTheCodeReadable() throws {
        var label = labels(1)[0]
        label.name = String(repeating: "Bardzo długa nazwa pudełka ", count: 9)
        let document = try #require(PDFDocument(data: LabelPDF.make([label], format: .roll)))
        #expect(try scan(try #require(document.page(at: 0))) == [label.url.absoluteString])
    }
}
