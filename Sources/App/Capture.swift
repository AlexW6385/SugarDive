import AppKit
import Core
import ScreenCaptureKit

// Measure only the Lab window. Keep one frame number and time, never retain pixels.
final class SampleMeter: NSObject, SCStreamOutput, SCStreamDelegate {
    private let lock = NSLock()
    var count = 0, used = 0, idle = 0, skipped = 0, pending = false, invalid = 0
    var latest = 0.0, peak = 0.0
    func stream(_ stream: SCStream, didStopWithError error: Error) { lock.withLock { invalid += 1 } }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType)
    {
        guard type == .screen, sample.isValid,
            let info =
                (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]])?.first, let raw = info[.status] as? Int,
            let status = SCFrameStatus(rawValue: raw)
        else { return }
        lock.withLock {
            if status == .idle {
                idle += 1
                return
            }
            guard status == .complete, sample.imageBuffer != nil else {
                invalid += 1
                return
            }
            count += 1
            if pending { skipped += 1 }
            pending = true
            latest = sample.presentationTimeStamp.seconds
        }
    }
    func consume() {
        lock.withLock {
            if pending {
                used += 1
                pending = false
                peak = max(peak, CMClockGetTime(CMClockGetHostTimeClock()).seconds - latest)
            }
        }
    }
    func report() -> String {
        lock.withLock {
            "complete=\(count) idle=\(idle) consumed=\(used) skipped=\(skipped) other=\(invalid) peakMS=\(Int(peak*1000))"
        }
    }
}
final class Motion: NSView {
    var elapsed = 0.0
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        let shift = elapsed < 20 ? 0 : min(20, elapsed - 20) * 180
        for i in 0...12 {
            let n = i + Int(shift / 32)
            let y = CGFloat(i * 32) - shift.truncatingRemainder(dividingBy: 32)
            ("SugarDive  •  Sample \(n)" as NSString).draw(
                at: NSPoint(x: 16, y: y),
                withAttributes: [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.labelColor])
        }
        NSColor.systemIndigo.setFill()
        NSBezierPath(
            ovalIn: CGRect(
                x: bounds.width - 70, y: bounds.height / 2 + 60 * sin(max(0, elapsed - 40) * 3), width: 26,
                height: 26)
        ).fill()
    }
}
@MainActor func captureTrial(_ window: NSWindow, seconds: Int) async throws {
    let view = Motion(frame: window.contentView!.bounds)
    window.contentView = view
    try await Task.sleep(nanoseconds: 500_000_000)
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    guard
        let w = content.windows.first(where: {
            $0.windowID == CGWindowID(window.windowNumber) && $0.owningApplication?.processID == getpid()
        })
    else { throw Problem.denied }
    let filter = SCContentFilter(desktopIndependentWindow: w)
    let native = Int(w.frame.width * window.backingScaleFactor)
    for (edge, fps) in [(1280, 5), (1280, 10), (1280, 15), (1280, 30), (960, 10), (native, 10)] {
        let config = SCStreamConfiguration()
        config.width = edge
        config.height = Int(w.frame.height / w.frame.width * Double(edge))
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        config.queueDepth = 3
        config.showsCursor = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        let meter = SampleMeter()
        let stream = SCStream(filter: filter, configuration: config, delegate: meter)
        try stream.addStreamOutput(
            meter, type: .screen, sampleHandlerQueue: DispatchQueue(label: "Lab.capture"))
        view.elapsed = 0
        view.needsDisplay = true
        try await stream.startCapture()
        let start = now()
        let cpu = clock()
        var last = 0.0
        while now() - start < Double(seconds) {
            guard window.isVisible, CGPreflightScreenCaptureAccess() else {
                try? await stream.stopCapture()
                throw Problem.denied
            }
            let elapsed = (now() - start) * 60 / Double(seconds)
            if elapsed >= 20 {
                view.elapsed = elapsed
                view.needsDisplay = true
            }
            if now() - last >= 0.5 {
                meter.consume()
                last = now()
            }
            try await Task.sleep(nanoseconds: 32_000_000)
        }
        try await stream.stopCapture()
        meter.consume()
        var resource = rusage()
        getrusage(RUSAGE_SELF, &resource)
        print(
            "edge=\(edge) cap=\(fps) duration=\(now()-start) cpuSeconds=\(Double(clock()-cpu)/Double(CLOCKS_PER_SEC)) maxRSS=\(resource.ru_maxrss) \(meter.report())"
        )
        fflush(stdout)
    }
}
