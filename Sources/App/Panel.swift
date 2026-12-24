import AppKit
import Core
import Mac
import SwiftUI

/// A nonactivating card with an optional keyboard editor.
struct Control: View {
    @ObservedObject var s: Session
    let edit: (Bool) -> Void
    @State private var writing = false
    @State private var input = ""
    @FocusState private var focused: Bool
    private func closeEditor() {
        writing = false
        focused = false
        input = ""
        edit(false)
    }
    private static let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
    var body: some View {
        HStack(spacing: 10) {
            Button(action: { if writing { closeEditor() }; s.toggle() }) {
                Image(systemName: s.listening ? "mic.fill" : "mic.slash.fill").font(.title3)
                    .foregroundStyle(.white).frame(width: 34, height: 34)
                    .background(s.listening ? Color.red : .gray, in: Circle())
                    .background { Circle().fill(Color.red.opacity(0.35)).scaleEffect(1 + s.level * 0.55) }
            }.buttonStyle(.plain).accessibilityLabel(s.listening ? "停止听" : "开始听")
            if writing {
                TextField("输入指令，回车执行", text: $input)
                    .focused($focused).textFieldStyle(.roundedBorder)
                    .onSubmit {
                        let request = input.trimmingCharacters(in: .whitespacesAndNewlines)
                        closeEditor()
                        if !request.isEmpty { s.flow.submit(request) }
                    }
                    .onExitCommand { closeEditor() }
                Button { closeEditor() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).accessibilityLabel("取消输入")
            } else {
                Text(s.line).font(s.flow.heard.isEmpty ? .callout : .callout.weight(.semibold)).lineLimit(s.flow.phase == .preview ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).allowsHitTesting(false)
                if s.flow.phase == .preview {
                    Button("确定") { s.flow.confirm() }.controlSize(.small)
                }
                if s.flow.phase != .idle {
                    Button { s.flow.cancel() } label: { Image(systemName: "stop.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("停止任务")
                }
                Button {
                    if s.listening { s.sleep() }
                    if [.planning, .executing, .verifying].contains(s.flow.phase) { s.flow.cancel() }
                    writing = true
                    edit(true)
                    DispatchQueue.main.async { focused = true }
                } label: { Image(systemName: "keyboard") }
                    .buttonStyle(.plain).accessibilityLabel("输入指令")
            }
        }.padding(10).frame(width: 300).fixedSize(horizontal: false, vertical: true)
            .background(Handle()).background(Color(nsColor: .windowBackgroundColor))
            .clipShape(Control.shape).overlay {
                Control.shape.strokeBorder(.separator).allowsHitTesting(false)
            }
            .contextMenu { Button("退出 SugarDive") { NSApp.terminate(nil) } }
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
