import AppKit
import Core
import Mac
import SwiftUI

/// Keep the spoken request visible while the lower card follows the execution gate.
struct Control: View {
    @ObservedObject var s: Session
    @State private var expanded = false
    private var flow: Flow { s.flow }
    private var working: Bool {
        flow.phase != .idle && flow.phase != .asking && !flow.needsConfirmation
    }
    private var inputLabel: String {
        if s.listeningNow { return "正在听…" }
        if !flow.heard.isEmpty { return "识别中" }
        return s.listening ? "你说" : "麦克风已关"
    }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 12) {
                Button(action: s.toggle) {
                    Image(systemName: s.listening ? "mic.fill" : "mic.slash.fill").font(.title3)
                        .foregroundStyle(.white).frame(width: 34, height: 34)
                        .background(s.listening ? Color.red : .gray, in: Circle())
                        .background { Circle().fill(Color.red.opacity(0.25)).scaleEffect(1 + s.level * 0.45) }
                }.buttonStyle(.plain).accessibilityLabel(s.listening ? "停止听" : "开始听")
                VStack(alignment: .leading, spacing: 3) {
                    Text(inputLabel).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    bounded(s.inputLine, height: 78, weight: .medium)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.cardSurface()
            if flow.phase != .idle || !s.detail.isEmpty || !flow.recentActions.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        if working {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: flow.phase == .idle ? "text.bubble" : "questionmark.circle")
                                .foregroundStyle(Color.accentColor)
                        }
                        Text(flow.activity).font(.callout.weight(.semibold))
                        if working {
                            TimelineView(.periodic(from: .now, by: 1)) { _ in
                                Text("\(Int(flow.age)) 秒").monospacedDigit().font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                        if flow.needsConfirmation {
                            Button("确定") { flow.confirm() }.controlSize(.small)
                        }
                        if flow.phase != .idle {
                            Button("停止", action: s.stopTask).controlSize(.small).help("停止任务，保留麦克风")
                        }
                    }
                    if !s.detail.isEmpty { bounded(s.detail, height: 145) }
                    if !flow.recentActions.isEmpty {
                        Divider()
                        Button { expanded.toggle() } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "clock.arrow.circlepath")
                                Text("最近操作")
                                Text("\(flow.recentActions.count)").monospacedDigit()
                                Spacer()
                                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            }.font(.caption).foregroundStyle(.secondary).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        let actions = Array(flow.recentActions.reversed())
                        if expanded {
                            bounded(actions.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"), height: 145)
                        } else {
                            Text(actions[0]).font(.callout).lineLimit(2).help(actions[0])
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }.cardSurface()
            }
        }
        .frame(width: 324).fixedSize(horizontal: false, vertical: true)
        .contextMenu { Button("退出 SugarDive") { NSApp.terminate(nil) } }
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
    func cardSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return padding(12).background(Handle()).background(Color(nsColor: .windowBackgroundColor))
            .clipShape(shape).overlay(shape.strokeBorder(.separator).allowsHitTesting(false))
    }
}

/// Whatever is not a control moves the panel.
private struct Handle: NSViewRepresentable {
    final class Grip: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    func makeNSView(context: Context) -> Grip { Grip() }
    func updateNSView(_ view: Grip, context: Context) {}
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
