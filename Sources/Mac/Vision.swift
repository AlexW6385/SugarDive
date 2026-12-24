import AppKit
import Core
import ScreenCaptureKit
import Vision

/// Reads text that an app draws itself, for windows whose controls have no names.
public enum TextReader {
    /// The size limit is in points, so it does not depend on the window height or the display scale.
    public static func read(_ image: CGImage, in region: CGRect, minimumPoints: Double = 8) throws
        -> [Element]
    {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let known = try request.supportedRecognitionLanguages()
        request.recognitionLanguages = ["zh-Hans", "en-US"].filter { known.contains($0) }
        guard !request.recognitionLanguages.isEmpty else { throw Problem.unavailable }
        request.minimumTextHeight = Float(min(1, minimumPoints / region.height))
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).enumerated().compactMap { i, box in
            // Vision reports 0.3, 0.5 or 1. A name still has to match exactly.
            guard let text = box.topCandidates(1).first, text.confidence >= 0.3 else { return nil }
            return Element(
                7000 + i, "OCR", [text.string], visionRect(box.boundingBox, in: region), active: false)
        }
    }
    /// How the last capture went, for the check log.
    nonisolated(unsafe) public private(set) static var trace = ""
    /// Captures only the front window, reads it and lets the image go.
    public static func window(_ pid: pid_t, _ bounds: CGRect) async throws -> [Element] {
        guard let (image, frame) = try await capture(pid, bounds) else { return [] }
        let found = try read(image, in: frame).filter { bounds.contains($0.center) }
        trace += " image=\(image.width)x\(image.height) texts=\(found.count)"
        return found
    }
    /// For tests: whether nearly nothing in the window changes within a second.
    public static func still(_ pid: pid_t, _ bounds: CGRect) async -> Bool {
        func small() async -> [UInt8]? {
            guard let (image, _) = try? await capture(pid, bounds) else { return nil }
            var cells = [UInt8](repeating: 0, count: 64 * 64)
            CGContext(
                data: &cells, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 64,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
            return cells
        }
        guard let a = await small() else { return false }
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        guard let b = await small() else { return false }
        return zip(a, b).filter { abs(Int($0) - Int($1)) > 6 }.count < a.count / 25
    }
    private static func capture(_ pid: pid_t, _ bounds: CGRect) async throws -> (CGImage, CGRect)? {
        guard CGPreflightScreenCaptureAccess() else { return nil }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let mine = content.windows.filter { $0.owningApplication?.processID == pid && $0.windowLayer == 0 }
        func overlap(_ w: SCWindow) -> Double {
            let r = w.frame.intersection(bounds)
            return r.isNull ? 0 : r.width * r.height / max(1, w.frame.width * w.frame.height)
        }
        trace = "windows=\(content.windows.count) mine=\(mine.count)"
        guard let w = mine.max(by: { overlap($0) < overlap($1) }), overlap(w) > 0.5 else { return nil }
        let config = SCStreamConfiguration()
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        config.width = Int(w.frame.width * scale)
        config.height = Int(w.frame.height * scale)
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: config)
        return (image, w.frame)
    }
}
