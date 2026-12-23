import AppKit
import Core
import Inference
import Mac
import SwiftUI

#if canImport(Translation)
    import Translation
#endif

struct Control: View {
    @ObservedObject var s: Session
    @FocusState private var typing: Bool
    @State private var translation = Translator.State.ready
    private var flow: Flow { s.flow }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    s.toggle()
                } label: {
                    Image(systemName: s.listening ? "mic.fill" : "mic").font(.title3).foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(s.listening ? Color.red : .indigo, in: Circle())
                        .background { Circle().fill(Color.red.opacity(0.35)).scaleEffect(1 + s.level * 0.55) }
                }.buttonStyle(.plain).help(s.listening ? "停止听" : "开始听")
                Text(flow.heard.isEmpty ? flow.message.isEmpty ? "说或输入一句指令" : flow.message : flow.heard)
                    .font(flow.heard.isEmpty ? .callout : .callout.weight(.semibold)).lineLimit(3).fixedSize(
                        horizontal: false, vertical: true
                    )
                    .frame(maxWidth: .infinity, alignment: .leading).allowsHitTesting(false)
                Button {
                    s.settings.toggle()
                } label: {
                    Image(systemName: s.settings ? "xmark" : "slider.horizontal.3").frame(
                        width: 28, height: 28
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("设置")
            }
            if s.settings { options } else { request }
        }.padding(14).frame(width: 340).fixedSize(horizontal: false, vertical: true).tint(.indigo)
            .background(Handle()).background(Color(nsColor: .windowBackgroundColor))
            .clipShape(Control.shape).overlay {
                Control.shape.strokeBorder(.separator).allowsHitTesting(false)
            }
    }
    private static let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    @ViewBuilder private var request: some View {
        TextField("例如：点右边的收藏", text: $s.typed).textFieldStyle(.plain).focused($typing).onSubmit { s.submit() }
            .task(id: s.wantsText) { if s.wantsText > 0 { typing = true } }
            .padding(10)
            .background(.background, in: RoundedRectangle(cornerRadius: 9))
        if let t = flow.ticket, flow.phase == .preview {
            HStack {
                Button {
                    flow.confirm()
                } label: {
                    Text("确定").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent)
                Button {
                    flow.cancel()
                } label: {
                    Text("取消").frame(maxWidth: .infinity)
                }
            }.controlSize(.large).id(t.nonce)
        }
        if !flow.choices.isEmpty {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 5) {
                    ForEach(Array(flow.choices.enumerated()), id: \.offset) { i, p in
                        Button {
                            flow.choose(i)
                        } label: {
                            Text("\(i + 1)  " + ((p.to ?? p.target)?.called ?? "")).lineLimit(1).frame(
                                maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }.frame(height: min(120, Double((flow.choices.count + 1) / 2) * 27))
        }
        switch s.engine.state {
        case .loading:
            Label("模型在启动，先只懂简单的指令", systemImage: "hourglass").font(.caption).foregroundStyle(.secondary)
        case .missing: Text("还没有装模型，只懂简单的指令。装法见 README").font(.caption).foregroundStyle(.secondary)
        case .failed(let why): Text(why + "，只懂简单的指令").font(.caption).foregroundStyle(.secondary)
        case .off, .ready: EmptyView()
        }
        if !AXIsProcessTrusted() {
            Button("需要辅助功能权限，点这里打开") { Permission.accessibility() }.font(.caption)
        }
    }
    private var options: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("听的方式", selection: $s.mode) {
                ForEach(Session.Listening.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            Toggle("听懂了就直接点，不用再确认", isOn: $s.direct)
            Text("滚动、切换应用、移动鼠标一直不用确认。删除、发送、付款这类一直要用手确认。").font(.caption).foregroundStyle(.secondary)
            Toggle("控件没有名字时，识别屏幕上的字", isOn: $s.readsScreen)
            if translation == .missing {
                LanguagePack { translation = await Translator.state() }
            }
            Divider()
            HStack {
                Text("权限").foregroundStyle(.secondary)
                Button("辅助功能") { Permission.accessibility() }
                Button("录屏") { CGRequestScreenCaptureAccess() }
                Button("输入监听") { CGRequestListenEventAccess() }
            }.font(.caption)
            Button("退出 SugarDive") { NSApp.terminate(nil) }.font(.caption)
        }.task { translation = await Translator.state() }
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

/// The offline English to Chinese translation is part of macOS but has to be downloaded once.
private struct LanguagePack: View {
    let done: () async -> Void
    @State private var asking = false
    var body: some View {
        HStack {
            Text("下载系统的英译中，就能用中文点网页上的英文按钮").font(.caption).foregroundStyle(.secondary)
            Button("下载") { asking = true }.font(.caption)
        }.modifier(Download(asking: $asking, done: done))
    }
    private struct Download: ViewModifier {
        @Binding var asking: Bool
        let done: () async -> Void
        func body(content: Content) -> some View {
            #if canImport(Translation)
                if #available(macOS 15, *) {
                    let pair = TranslationSession.Configuration(
                        source: .init(identifier: "en"), target: .init(identifier: "zh-Hans"))
                    content.translationTask(asking ? pair : nil) { session in
                        try? await session.prepareTranslation()
                        asking = false
                        await done()
                    }
                } else {
                    content
                }
            #else
                content
            #endif
        }
    }
}

enum Permission {
    static func accessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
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
