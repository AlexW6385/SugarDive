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
        guard CGPreflightScreenCaptureAccess() else { return [] }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let mine = content.windows.filter { $0.owningApplication?.processID == pid && $0.windowLayer == 0 }
        func overlap(_ w: SCWindow) -> Double {
            let r = w.frame.intersection(bounds)
            return r.isNull ? 0 : r.width * r.height / max(1, w.frame.width * w.frame.height)
        }
        trace = "windows=\(content.windows.count) mine=\(mine.count)"
        guard let w = mine.max(by: { overlap($0) < overlap($1) }), overlap(w) > 0.5 else { return [] }
        let config = SCStreamConfiguration()
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        config.width = Int(w.frame.width * scale)
        config.height = Int(w.frame.height * scale)
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: config)
        let found = try read(image, in: w.frame).filter { bounds.contains($0.center) }
        trace += " image=\(image.width)x\(image.height) texts=\(found.count)"
        return found
    }
}
