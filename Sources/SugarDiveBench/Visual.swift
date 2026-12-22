import AppKit
import Core
import Inference
import Vision

enum Visual {
    static func render(_ bounds: CGRect, _ target: CGRect) -> CGImage {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(bounds.width), pixelsHigh: Int(bounds.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: bounds.size).fill()
        for (x, color, text) in [
            (120, NSColor.systemRed, "●   返回"), (460, NSColor.systemBlue, "★   收藏 Star"),
        ] {
            let rect = CGRect(
                x: CGFloat(x) - bounds.minX, y: bounds.maxY - target.maxY, width: 220, height: 64)
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14).fill()
            (text as NSString).draw(
                at: CGPoint(x: rect.minX + 12, y: rect.minY + 13),
                withAttributes: [.font: NSFont.systemFont(ofSize: 28), .foregroundColor: NSColor.white])
        }
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.cgImage!
    }
    static func run(_ config: Config, rounds: Int, withModel: Bool) async throws {
        let engine = Engine(config)
        if withModel { guard try await engine.installed() else { throw Problem.unavailable } }
        for round in 0..<max(1, rounds) {
            let target = CGRect(x: 460, y: 90 + round % 3 * 30, width: 220, height: 64)
            for local in [false, true] {
                let b =
                    local
                    ? CGRect(x: 80, y: 60, width: 640, height: 190)
                    : CGRect(x: 0, y: 0, width: 900, height: 480)
                let image = render(b, target)
                let start = now()
                if withModel {
                    let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
                    do {
                        let point = try await engine.locate(
                            png: data, goal: "the blue star",
                            candidates: local ? "Candidate 1 left, 2 right." : "")
                        let actual = try Mapping(source: b, content: CGRect(x: 0, y: 0, width: 1, height: 1))
                            .quartz(point)
                        print(local ? "P6" : "P5", round, target.contains(actual), (now() - start) * 1000)
                    } catch { print("image failed", error) }
                } else {
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = .accurate
                    request.recognitionLanguages = ["zh-Hans", "en-US"]
                    try VNImageRequestHandler(cgImage: image).perform([request])
                    let found =
                        request.results?.contains { result in
                            let r = visionRect(result.boundingBox, in: b)
                            return target.contains(CGPoint(x: r.midX, y: r.midY))
                                && result.topCandidates(1).first?.string.contains("收藏") == true
                        } ?? false
                    print(local ? "ROI" : "full", round, found, (now() - start) * 1000)
                }
            }
        }
    }
}
