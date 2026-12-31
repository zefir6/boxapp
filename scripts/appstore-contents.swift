// Writes an invented inventory for the App Store screenshots. Argument: the app's data folder on a simulator.
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let library = root.appending(path: "library")
for folder in [library.appending(path: "photos"), root.appending(path: "photos")] {
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
}

/// A simple drawing in place of a photo.
func draw(_ symbol: String, hue: CGFloat, to file: URL) {
    let side = 1200, size = NSSize(width: side, height: side)
    let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    NSGradient(starting: NSColor(hue: hue, saturation: 0.18, brightness: 0.98, alpha: 1),
               ending: NSColor(hue: hue, saturation: 0.38, brightness: 0.9, alpha: 1))!.draw(in: NSRect(origin: .zero, size: size), angle: -90)
    let style = NSImage.SymbolConfiguration(pointSize: 560, weight: .medium)
        .applying(.init(paletteColors: [NSColor(hue: hue, saturation: 0.75, brightness: 0.38, alpha: 1)]))
    let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!.withSymbolConfiguration(style)!
    let scale = min(760 / image.size.width, 760 / image.size.height)
    let w = image.size.width * scale, h = image.size.height * scale
    image.draw(in: NSRect(x: (1200 - w) / 2, y: (1200 - h) / 2, width: w, height: h))
    try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.9])!.write(to: file)
}

typealias JSON = [String: Any]
let places: [JSON] = [["id": "garage", "name": "Garage"], ["id": "blue", "name": "Blue shelf", "parentID": "garage"],
                      ["id": "box1", "name": "Box 1", "parentID": "blue"], ["id": "box2", "name": "Box 2", "parentID": "blue"],
                      ["id": "attic", "name": "Attic"], ["id": "winter", "name": "Winter box", "parentID": "attic"], ["id": "office", "name": "Office"]]
let tags: [JSON] = ["Tools", "Electronics", "Sport", "Home"].map { ["id": $0, "name": $0] }
let things: [(name: String, symbol: String, text: String, count: Int, place: String, tag: String, maker: String)] = [
    ("Desk lamp", "lamp.desk.fill", "Black metal lamp with a bendable arm.", 1, "office", "Home", ""),
    ("Cordless drill", "wrench.and.screwdriver.fill", "18 V drill with two batteries and a charger, in its case.", 1, "blue", "Tools", ""),
    ("Paint roller set", "paintbrush.fill", "Two rollers, a tray and a flat brush. Clean.", 1, "blue", "Tools", ""),
    ("Claw hammer", "hammer.fill", "Steel head, wooden handle.", 2, "blue", "Tools", ""),
    ("Tennis rackets", "figure.tennis", "Pair of adult rackets with covers.", 2, "attic", "Sport", ""),
    ("Old headphones", "headphones", "Over-ear, cable included, left pad worn.", 1, "office", "Electronics", ""),
    ("Game controllers", "gamecontroller.fill", "Wireless, need charging.", 2, "office", "Electronics", ""),
    ("Camping tent", "tent.fill", "For three people, with pegs and a repair kit.", 1, "winter", "Sport", ""),
]
let now = Date().timeIntervalSinceReferenceDate
let items: [JSON] = things.enumerated().map { index, thing in
    let photo = "item\(index).jpg"
    draw(thing.symbol, hue: CGFloat((index * 5) % 8) / 8, to: library.appending(path: "photos/" + photo))
    return ["id": "i\(index)", "createdAt": now - Double(index) * 3600, "name": thing.name, "description": thing.text, "quantity": thing.count,
            "placeID": thing.place, "tagIDs": [thing.tag], "manufacturer": thing.maker, "modelNumber": "", "photos": [photo]]
}
try! JSONSerialization.data(withJSONObject: ["places": places, "tags": tags, "items": items] as JSON).write(to: library.appending(path: "library.json"))

let waiting = [("Bicycle pump", "bicycle", "Sport", "box1"), ("Extension cable", "powerplug.fill", "Electronics", "box2"), ("Picnic basket", "basket.fill", "Home", "winter")]
let drafts: [JSON] = waiting.enumerated().map { index, thing in
    let photo = "draft\(index).jpg"
    draw(thing.1, hue: CGFloat(index * 3 + 1) / 8, to: root.appending(path: "photos/" + photo))
    return ["id": UUID().uuidString, "createdAt": now, "photos": [photo], "placeID": thing.3, "multiple": false, "name": thing.0, "details": "",
            "quantity": 1, "manufacturer": "", "modelNumber": "", "tags": [thing.2], "phase": "review"]
}
let state: JSON = ["places": places, "pendingPlaces": [JSON](), "tags": tags, "drafts": drafts, "captured": [String](), "currentPlaceID": "blue",
                   "recentPlaceIDs": ["blue"], "createdItemIDs": [String]()]
try! JSONSerialization.data(withJSONObject: state).write(to: root.appending(path: "state.json"))
