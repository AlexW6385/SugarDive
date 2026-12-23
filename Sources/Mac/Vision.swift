import AppKit
import Core
import CoreImage
import ScreenCaptureKit
import Vision

private final class Latest: NSObject, SCStreamOutput, SCStreamDelegate {
    let lock = NSLock()
    var buffer: CVPixelBuffer?, sequence = 0, dirty = CGRect.null, failed = false, consumed = 0, dropped = 0
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        lock.withLock {
            failed = true
            buffer = nil
        }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType)
    {
        guard type == .screen, sample.isValid,
            let info =
                (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]])?.first, let raw = info[.status] as? Int,
            let status = SCFrameStatus(rawValue: raw)
        else {
            lock.withLock { buffer = nil }
            return
        }
        lock.withLock {
            if status == .idle { return }
            guard status == .complete, let pixels = sample.imageBuffer else {
                buffer = nil
                return
            }
            if sequence > consumed { dropped += 1 }
            sequence += 1
            buffer = pixels
            if let changes = info[.dirtyRects] as? [CGRect], !changes.isEmpty {
                for change in changes { dirty = dirty.union(change) }
            } else {
                dirty = .infinite
            }
        }
    }
    func take() -> (CVPixelBuffer, CGRect)? {
        lock.withLock {
            guard let buffer, !failed else { return nil }
            consumed = sequence
            defer { dirty = .null }
            return (buffer, dirty)
        }
    }
}
public enum TextReader {
    // Vision skips text below a share of the image height, by default 1/32. In a full window that
    // drops ordinary labels, so the limit is set in points instead.
    public static func read(_ image: CGImage, in region: CGRect, minimumPoints: Double? = 8) throws -> [Element]
    {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let langs = try request.supportedRecognitionLanguages()
        request.recognitionLanguages = ["zh-Hans", "en-US"].filter { langs.contains($0) }
        guard !request.recognitionLanguages.isEmpty else { throw Problem.unavailable }
        if let minimumPoints { request.minimumTextHeight = Float(min(1, minimumPoints / region.height)) }
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { box in
            // Vision reports 0.3, 0.5 or 1. Labels must still match the goal exactly.
            guard let text = box.topCandidates(1).first, text.confidence >= 0.3 else { return nil }
            return Element(
                0, "OCR", text.string, visionRect(box.boundingBox, in: region),
                [.click, .move, .rightClick, .doubleClick, .drag])
        }
    }
}
public actor Pixels {
    private var stream: SCStream?, slot = Latest(), window = 0, display: UInt32 = 0
    private var previous = [Element](), area = CGRect.null
    public init() {}
    public func stop() async {
        let old = stream
        stream = nil
        slot = Latest()
        previous = []
        area = .null
        try? await old?.stopCapture()
    }
    public func read(_ s: Snapshot, mode: String, fps: Int = 10, edge: Int = 2560) async throws -> [Element] {
        guard CGPreflightScreenCaptureAccess(), s.display == CGMainDisplayID(), [5, 10, 15, 30].contains(fps)
        else { throw Problem.denied }
        if mode == "P2" || s.window != window || s.display != display { await stop() }
        if stream == nil {
            let content = try await SCShareableContent.excludingDesktopWindows(
                false, onScreenWindowsOnly: true)
            try Task.checkCancellation()
            guard let d = content.displays.first(where: { $0.displayID == s.display }) else {
                throw Problem.unavailable
            }
            let filter = SCContentFilter(
                display: d, excludingApplications: content.applications.filter { $0.processID == getpid() },
                exceptingWindows: [])
            let c = SCStreamConfiguration()
            // Never upscale past the native pixels of the display.
            let native = CGDisplayCopyDisplayMode(s.display).map { max($0.pixelWidth, $0.pixelHeight) }
            let scale = Double(min(edge, native ?? edge)) / Double(max(d.width, d.height))
            c.width = Int(Double(d.width) * scale)
            c.height = Int(Double(d.height) * scale)
            c.queueDepth = 3
            c.showsCursor = false
            c.pixelFormat = kCVPixelFormatType_32BGRA
            c.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
            let st = SCStream(filter: filter, configuration: c, delegate: slot)
            try st.addStreamOutput(
                slot, type: .screen, sampleHandlerQueue: DispatchQueue(label: "SugarDive.frames"))
            stream = st
            window = s.window
            display = s.display
            try await st.startCapture()
        }
        try await Task.sleep(nanoseconds: 140_000_000)
        for _ in 0..<20 {
            if let (buffer, dirty) = slot.take() {
                let screen = CGDisplayBounds(s.display)
                let sx = Double(CVPixelBufferGetWidth(buffer)) / screen.width
                let sy = Double(CVPixelBufferGetHeight(buffer)) / screen.height
                let win = s.bounds
                var region = win
                if mode == "P4", area == win, !previous.isEmpty, !dirty.isInfinite {
                    if dirty.isNull { return previous }
                    region = CGRect(
                        x: dirty.minX / sx, y: dirty.minY / sy, width: dirty.width / sx,
                        height: dirty.height / sy
                    ).insetBy(dx: -35, dy: -35).intersection(win)
                    if region.isNull { return previous }
                }
                let crop = CGRect(
                    x: region.minX * sx, y: (screen.height - region.maxY) * sy, width: region.width * sx,
                    height: region.height * sy
                ).integral
                guard let image = CIContext().createCGImage(CIImage(cvPixelBuffer: buffer), from: crop) else {
                    throw Problem.unavailable
                }
                var items = previous.filter { mode == "P4" && area == win && !$0.rect.intersects(region) }
                items += try TextReader.read(image, in: region)
                for i in items.indices { items[i].id = 1000 + i }
                previous = items
                area = win
                if mode == "P2" { await stop() }
                return items
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        await stop()
        throw Problem.unavailable
    }
}
