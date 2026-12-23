import AppKit
import Core
import Testing

@testable import Mac

/// A window as the capture sees it: two buttons that are drawn, and a small title.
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
            at: point,
            withAttributes: [.font: NSFont.systemFont(ofSize: points), .foregroundColor: NSColor.white])
    }
    write("SugarDive Lab", CGPoint(x: 480, y: size.height - 24), 13)
    for r in buttons {
        NSColor.systemIndigo.setFill()
        let y = size.height - r.maxY
        NSBezierPath(
            roundedRect: CGRect(x: r.minX, y: y, width: r.width, height: r.height), xRadius: 9, yRadius: 9
        ).fill()
        write("收藏", CGPoint(x: r.minX + 16, y: y + 4), 25)
    }
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.cgImage!
}

@Test func readsEveryDrawnLabelInPlace() throws {
    let size = CGSize(width: 1120, height: 692)
    let buttons = [
        CGRect(x: 90, y: 110, width: 120, height: 38), CGRect(x: 820, y: 190, width: 120, height: 38),
    ]
    let region = CGRect(origin: CGPoint(x: 100, y: 80), size: size)
    for scale in [0.87, 1.74, 2] {
        let hits = try TextReader.read(window(size, scale: scale, buttons), in: region).filter {
            $0.label == "收藏"
        }
        #expect(hits.count == 2, "scale \(scale)")
        for b in buttons {
            let target = b.offsetBy(dx: region.minX, dy: region.minY)
            #expect(hits.contains { target.contains($0.center) }, "scale \(scale)")
        }
    }
}
