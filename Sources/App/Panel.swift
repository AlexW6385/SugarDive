import AppKit
import Core
import Mac
import SwiftUI

/// Keep the spoken request visible while the lower card follows the execution gate.
struct Control: View {
    static let width: CGFloat = 300
    @ObservedObject var s: Session
    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                Button(action: s.toggle) {
                    Image(systemName: s.listening ? "mic.fill" : "mic.slash.fill").font(.title3)
                        .foregroundStyle(.white).frame(width: 34, height: 34)
                        .background(s.listening ? Color.red : .gray, in: Circle())
                        .background { Circle().fill(Color.red.opacity(0.35)).scaleEffect(1 + s.level * 0.55) }
                }.buttonStyle(.plain).disabled(s.downloading).opacity(s.downloading ? 0.4 : 1).accessibilityLabel(s.listening ? "Stop listening" : "Start listening")
                bounded(s.inputLine, height: 78, weight: .medium)
                if s.debugLog != nil {
                    Button(action: s.openLog) {
                        Image(systemName: "doc.text.magnifyingglass").frame(width: 26, height: 30)
                    }.buttonStyle(.plain).help("Open local HTML log").accessibilityLabel("Open local log")
                }
            }
            .cardSurface()

            if !s.detail.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    bounded(s.detail, height: 165)
                    if let part = s.download { ProgressView(value: part).allowsHitTesting(false) }
                }
                    .id(s.download == nil ? s.detail : "download")
                    .cardSurface {
                        if s.flow.phase != .idle { s.stopTask() }
                    }
            }
        }
        .frame(width: Self.width).fixedSize(horizontal: false, vertical: true)
        .contextMenu {
            Button(s.listening ? "Pause listening" : "Listening started", action: s.toggle).disabled(s.downloading)
            if s.flow.needsConfirmation { Button("Confirm") { s.flow.confirm() } }
            if s.flow.phase != .idle { Button("Stop current task", action: s.stopTask) }
            Button("Quit SugarDive") { NSApp.terminate(nil) }
        }
    }

    private func bounded(_ value: String, height: CGFloat, weight: Font.Weight = .regular) -> some View {
        let content = Text(value).font(.body.weight(weight)).lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        return ViewThatFits(in: .vertical) {
            content.allowsHitTesting(false)
            ScrollView { content }.frame(height: height)
        }.frame(maxHeight: height, alignment: .topLeading)
    }
}

private extension View {
    func cardSurface(action: @escaping () -> Void = {}) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return padding(10)
            .background(Handle(action: action))
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color(nsColor: .separatorColor)).allowsHitTesting(false))
    }
}

/// A drag moves the panel without triggering either card's click action.
private struct Handle: NSViewRepresentable {
    let action: () -> Void
    final class Grip: NSView {
        var action: (() -> Void)?
        private var down = NSPoint.zero, origin = NSPoint.zero
        private var dragged = false
        override func mouseDown(with event: NSEvent) {
            down = NSEvent.mouseLocation
            origin = window?.frame.origin ?? .zero
            dragged = false
        }
        override func mouseDragged(with event: NSEvent) {
            let point = NSEvent.mouseLocation
            let dx = point.x - down.x, dy = point.y - down.y
            guard dragged || hypot(dx, dy) > 3 else { return }
            dragged = true
            window?.setFrameOrigin(NSPoint(x: origin.x + dx, y: origin.y + dy))
        }
        override func mouseUp(with event: NSEvent) {
            if !dragged && bounds.contains(convert(event.locationInWindow, from: nil)) { action?() }
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    func makeNSView(context: Context) -> Grip { Grip() }
    func updateNSView(_ view: Grip, context: Context) { view.action = action }
}

/// Outlines on the real screen: what will be used, or which number belongs to what.
@MainActor enum Marks {
    private static var panels = [NSPanel](), shown = [String]()
    static func show(_ flow: Flow) {
        var items = [(CGRect, String?)]()
        if !flow.choices.isEmpty {
            items = flow.choices.prefix(99).enumerated().compactMap { i, p in
                (p.to ?? p.target).map { ($0.rect, "\(i + 1)") }
            }
        } else if let p = flow.ticket?.plan ?? flow.draft {
            items = [p.target, p.to].compactMap { $0 }.filter { $0.place == .window && $0.kind != .area }.map
            { ($0.rect, nil) }
        }
        let key = items.map { "\($0.0)\($0.1 ?? "")" }
        guard key != shown else { return }
        clear()
        shown = key
        // Accessibility counts from the top of the main display, windows from its bottom.
        let height = CGDisplayBounds(CGMainDisplayID()).height
        for (rect, label) in items where !rect.isEmpty {
            var r = rect.insetBy(dx: -2, dy: -2)
            r.origin.y = height - r.maxY
            let panel = NSPanel(
                contentRect: r, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
                defer: false)
            panel.level = .floating
            panel.isOpaque = false
            panel.hasShadow = false
            panel.backgroundColor = .clear
            panel.ignoresMouseEvents = true
            panel.contentView = NSHostingView(
                rootView: RoundedRectangle(cornerRadius: 5).stroke(
                    Color.indigo, lineWidth: label == nil ? 4 : 1.5
                ).background(
                    Color.indigo.opacity(label == nil ? 0.12 : 0.05)
                ).overlay(alignment: .topLeading) {
                    if let label {
                        Text(label).font(.system(size: 11, weight: .bold)).foregroundStyle(.white).padding(
                            .horizontal, 3
                        ).background(Color.indigo)
                    }
                })
            panel.orderFrontRegardless()
            panels.append(panel)
        }
    }
    static func clear() {
        for p in panels { p.orderOut(nil) }
        panels = []
        shown = []
    }
}
