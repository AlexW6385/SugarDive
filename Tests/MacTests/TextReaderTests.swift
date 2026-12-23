import AppKit
import Core
import Testing

@testable import Mac

// The Lab canvas as the capture sees it: two buttons in a window with a small title.
private func window(_ size: CGSize, scale: Double, _ buttons: [CGRect]) -> CGImage {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current!.cgContext.scaleBy(x: scale, y: scale)
    NSColor(white: 0.15, alpha: 1).setFill()
    NSRect(origin: .zero, size: size).fill()
    func write(_ text: String, _ point: CGPoint, _ points: Double) {
        (text as NSString).draw(
            at: point, withAttributes: [.font: NSFont.systemFont(ofSize: points), .foregroundColor: NSColor.white])
    }
    write("SugarDive Lab · Canvas", CGPoint(x: 480, y: size.height - 24), 13)
    for r in buttons {
        NSColor.systemIndigo.setFill()
        let y = size.height - r.maxY
        NSBezierPath(roundedRect: CGRect(x: r.minX, y: y, width: r.width, height: r.height), xRadius: 9, yRadius: 9)
            .fill()
        write("收藏", CGPoint(x: r.minX + 16, y: y + 4), 25)
    }
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.cgImage!
}

@Test func readsEveryLabelInAWindow() throws {
    let size = CGSize(width: 1120, height: 692)
    let buttons = Scene(10, seed: 42).snapshot.elements.map { $0.rect.offsetBy(dx: 0, dy: 32) }
    let region = CGRect(origin: CGPoint(x: 100, y: 80), size: size)
    for scale in [0.87, 1.74, 2] {
        let image = window(size, scale: scale, buttons)
        for minimum in [nil, 8.0] {
            let found = try TextReader.read(image, in: region, minimumPoints: minimum)
            print("scale \(scale) minimum \(minimum ?? -1):", found.map { "\($0.label) \($0.rect.integral)" })
            guard minimum != nil else { continue }
            let hits = found.filter { $0.label == "收藏" }
            #expect(hits.count == 2, "scale \(scale)")
            for b in buttons {
                let target = b.offsetBy(dx: region.minX, dy: region.minY)
                #expect(hits.contains { target.contains($0.center) }, "scale \(scale)")
            }
        }
    }
}
