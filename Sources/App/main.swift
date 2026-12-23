import AVFoundation
import AppKit
import Core
import Inference
import Mac
import Speech
import SwiftUI

struct Control: View {
    @ObservedObject var s: Session
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "waveform").font(.title2.bold()).foregroundStyle(.white).frame(
                    width: 36, height: 36
                ).background(.indigo, in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 2) {
                    Text("SugarDive").font(.headline)
                    Text(s.phase).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    s.stop("已暂停")
                    s.settings.toggle()
                } label: {
                    Image(systemName: s.settings ? "chevron.left" : "slider.horizontal.3")
                }
                .buttonStyle(.plain).help("设置")
                Button("停止") { s.stop() }.tint(.red).buttonStyle(.borderedProminent).keyboardShortcut(
                    .escape, modifiers: [])
            }
            if s.settings {
                options
            } else {
                Picker("目标", selection: $s.demo) {
                    Text("体验模式").tag(true)
                    Text("前台窗口").tag(false)
                }.labelsHidden().pickerStyle(.segmented).onChange(of: s.demo) { _, demo in
                    s.stop(demo ? "试试「点右边的收藏」" : "保持目标窗口在前台，输入指令")
                }
                if s.demo {
                    HStack {
                        ForEach(["左", "右"], id: \.self) { side in
                            let selected =
                                s.preview.map {
                                    (($0.snapshot.get($0.action.target)?.rect.midX ?? 0) < 500)
                                        == (side == "左")
                                } ?? false
                            Button {
                                s.submit("点" + side + "边的收藏")
                            } label: {
                                Label("收藏", systemImage: selected ? "star.fill" : "star").frame(
                                    maxWidth: .infinity
                                ).padding(10)
                                    .background(
                                        selected ? Color.indigo : Color.secondary.opacity(0.1),
                                        in: RoundedRectangle(cornerRadius: 9)
                                    ).foregroundStyle(selected ? Color.white : Color.primary)
                            }.buttonStyle(.plain)
                        }
                    }.padding(12).background(.background, in: RoundedRectangle(cornerRadius: 13))
                }
                HStack {
                    TextField("输入指令，按回车预览", text: Binding(get: { s.text }, set: { s.editing($0) }))
                        .textFieldStyle(.plain).onSubmit { s.submit(s.text) }
                    if s.hold {
                        Text(s.pressed ? "松开结束" : "按住说话").font(.caption).foregroundStyle(.indigo)
                            .gesture(
                                DragGesture(minimumDistance: 0).onChanged { _ in s.holdDown() }.onEnded { _ in
                                    s.holdUp()
                                })
                    } else {
                        Button {
                            s.toggleVoice()
                        } label: {
                            Image(systemName: s.listening ? "mic.fill" : "mic").foregroundStyle(
                                s.listening ? Color.red : .primary)
                        }.buttonStyle(.plain).help("持续聆听")
                    }
                    Button {
                        s.submit(s.text)
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.title2)
                    }.buttonStyle(.plain).foregroundStyle(.indigo)
                }.padding(12).background(.background, in: RoundedRectangle(cornerRadius: 12))
                Text(s.message).font(.callout).lineLimit(2).foregroundStyle(.secondary)
                if let t = s.preview {
                    let item = t.snapshot.get(t.action.target)
                    VStack(alignment: .leading, spacing: 6) {
                        Text((item?.label.isEmpty == false ? item?.label : nil) ?? item?.role ?? "目标").bold()
                            .lineLimit(1)
                        Text(t.action.json).font(.system(.caption, design: .monospaced)).textSelection(
                            .disabled)
                        Button {
                            s.confirm(t)
                        } label: {
                            Text(s.demo ? "确认模拟" : "确认本次操作").frame(maxWidth: .infinity)
                        }.buttonStyle(.borderedProminent).controlSize(.large)
                    }.padding(10).background(.indigo.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                }
                if let snapshot = s.context, !s.choices.isEmpty {
                    ScrollView {
                        LazyVGrid(columns: [
                            GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()),
                        ]) {
                            ForEach(Array(s.choices.enumerated()), id: \.offset) { index, e in
                                Button("\(index+1)  " + (e.label.isEmpty ? e.role : e.label)) {
                                    s.choose(index, snapshot)
                                }.lineLimit(1)
                            }
                        }
                    }.frame(height: 110)
                }
                if !s.monitorAvailable { Text("全局接管检测不可用，请使用停止按钮。").font(.caption).foregroundStyle(.orange) }
            }
            Divider()
            HStack {
                Label(s.model && !s.demo ? "本机模型" : "本地规则", systemImage: "lock.shield")
                Spacer()
                Text(s.auto && s.monitorAvailable ? "低风险自动执行" : "逐次确认")
                Button("隐藏") {
                    NSApp.keyWindow?.orderOut(nil)
                    s.stop()
                }
            }.font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width: 370).fixedSize(horizontal: false, vertical: true).tint(.indigo)
    }
    var options: some View {
        VStack(alignment: .leading, spacing: 10) {
            GroupBox("系统权限") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("辅助功能用于读取和操作控件。视觉模式另需录屏。语音仅使用设备端识别。").font(.caption)
                    HStack {
                        Button("辅助功能") {
                            _ = AXIsProcessTrustedWithOptions(
                                ["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                        }
                        Button("录屏") { CGRequestScreenCaptureAccess() }
                        Button("输入监听") { CGRequestListenEventAccess() }
                    }
                }.padding(5)
            }
            Picker("感知", selection: $s.mode) {
                ForEach(
                    ["P0 全量 AX", "P1 通知缓存", "P2 单帧文字", "P3 连续文字", "P4 局部文字", "P7 自动", "P8 网格"], id: \.self
                ) { Text($0).tag(String($0.prefix(2))) }
            }
            Picker("执行", selection: $s.method) {
                Text("语义优先").tag("X2")
                Text("坐标").tag("X1")
                Text("语义点击").tag("X0")
            }
            Toggle("双语 Zipformer（需安装语音包）", isOn: $s.offline)
            if s.offline { Toggle("Silero 人声检测", isOn: $s.vad) }
            Toggle("按住说话", isOn: $s.hold)
            if !s.hold { Toggle("开启后等「小糖」再接收指令", isOn: $s.wake) }
            Toggle("收到控件变化通知后提前核验", isOn: $s.notify)
            Picker("语音", selection: $s.speech) {
                Text("等待最终结果").tag("final")
                Text("预取").tag("prefetch")
                Text("稳定滚动").tag("stable")
            }
            Picker("停顿", selection: $s.pause) {
                ForEach([250, 350, 600], id: \.self) { Text("\($0) ms").tag($0) }
            }
            Toggle("用「然后」分隔多步指令，最多六步", isOn: $s.multi)
            Toggle("滚动、移动、聚焦可免确认", isOn: $s.auto)
            Toggle("允许离线服务处理指令和控件标签", isOn: $s.model)
            if s.model {
                Text("仅连接你已确认禁用云端与请求日志的本机服务。").font(.caption)
                Picker("服务", selection: $s.provider) {
                    ForEach(Provider.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.onChange(of: s.provider) { _, p in s.port = String(p.port) }
                TextField("模型名称", text: $s.modelName)
                TextField("回环端口", text: $s.port)
            }
            Button("完成") { s.settings = false }.buttonStyle(.borderedProminent)
        }
    }
}

final class Panel: NSPanel { override var canBecomeKey: Bool { true } }
@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    let session = Session(),
        panel = Panel(
            contentRect: .zero, styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
            backing: .buffered, defer: false)
    var item: NSStatusItem!, monitor: Any?, local: Any?, timer: Timer?,
        pressure: DispatchSourceMemoryPressure?
    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(
            systemSymbolName: "waveform.circle", accessibilityDescription: "SugarDive")
        let menu = NSMenu()
        menu.addItem(withTitle: "打开 SugarDive", action: #selector(show), keyEquivalent: "").target = self
        menu.addItem(withTitle: "停止", action: #selector(stop), keyEquivalent: "").target = self
        menu.addItem(withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        panel.title = "SugarDive"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: Control(s: session))
        host.sizingOptions = [.preferredContentSize, .minSize, .maxSize]
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        if let frame = NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: frame.maxX - 394, y: frame.maxY - 24))
        }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
            NSWorkspace.screensDidSleepNotification, NSWorkspace.didActivateApplicationNotification,
        ] {
            ws.addObserver(self, selector: #selector(pause(_:)), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(pause(_:)), name: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(pause(_:)), name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
        local = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if e.keyCode == 53 {
                self?.stop()
                return nil
            }
            return e
        }
        pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressure?.setEventHandler { [weak self] in
            guard let self else { return }
            if self.pressure?.data.contains(.critical) == true || self.session.model || self.session.visual {
                self.session.stop("内存压力升高，已切回本地规则")
                self.session.model = false
                self.session.mode = "P0"
            }
        }
        pressure?.resume()
        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        if let arg = CommandLine.arguments.dropFirst().first,
            [
                "--permissions", "--request-audio", "--request-ax", "--request-screen", "--request-input",
                "--audio-check", "--lab-ax", "--lab-vision", "--capture", "--capture-quick", "--lab-drag",
                "--lab-click", "--lab-scroll", "--app-check",
            ].contains(arg)
        {
            Task { await Diagnostics.run(arg, session: session) }
            return
        }
        if CommandLine.arguments.contains("--smoke-test") {
            Task { await smoke() }
        } else {
            panel.orderFrontRegardless()
        }
    }
    func smoke() async {
        let s = session
        s.submit("点右边的收藏")
        await s.job?.value
        guard let right = s.preview, let r = right.snapshot.get(right.action.target), r.center.x > 500 else {
            exit(1)
        }
        s.submit("不，左边的")
        await s.job?.value
        guard let left = s.preview, let l = left.snapshot.get(left.action.target), l.center.x < 500 else {
            exit(2)
        }
        s.confirm(right)
        guard s.preview?.nonce == left.nonce else { exit(3) }
        s.confirm(left)
        await s.job?.value
        guard s.gate.history == [.press] else { exit(4) }
        s.submit("点收藏")
        await s.job?.value
        guard s.choices.count == 2 else { exit(5) }
        s.submit("第二个")
        await s.job?.value
        guard s.preview != nil else { exit(6) }
        s.multi = true
        s.submit("等待50毫秒然后点左边的收藏")
        await s.job?.value
        await s.job?.value
        guard s.preview != nil else { exit(8) }
        s.stop()
        guard s.preview == nil, s.gate.history.isEmpty else { exit(7) }
        print("PASS synthetic preview, correction, confirmation, disambiguation and stop")
        exit(0)
    }
    func poll() {
        let s = session
        if (s.gate.phase == .planning || (s.gate.phase == .preview && s.preview == nil))
            && now() - s.began > 12
        {
            s.stop("定位超时，已撤销本次操作")
        }
        if let t = s.preview, !s.demo,
            NSWorkspace.shared.frontmostApplication?.processIdentifier != t.snapshot.pid
        {
            s.stop("前台已变化")
        }
        if let t = s.preview, now() - t.snapshot.time > 15 { s.stop("预览已过期") }
        if let c = s.context, now() - c.time > 15 { s.stop("编号已过期") }
        if !s.demo
            && ((s.wasTrusted && !AXIsProcessTrusted())
                || (s.wasVisible && !CGPreflightScreenCaptureAccess()))
        {
            s.wasTrusted = false
            s.wasVisible = false
            s.stop("权限已变化")
        }
        if s.listening
            && (AVCaptureDevice.authorizationStatus(for: .audio) != .authorized
                || (!s.offline && SFSpeechRecognizer.authorizationStatus() == .denied))
            && AVCaptureDevice.authorizationStatus(for: .audio) != .notDetermined
        {
            s.stop("请检查录音和语音识别权限")
        }
        if let monitor, !CGPreflightListenEventAccess() {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
            s.monitorAvailable = false
            s.stop("输入监听权限已撤销")
        }
        if monitor == nil && CGPreflightListenEventAccess() {
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [
                .keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .leftMouseDragged, .mouseMoved,
            ]) { [weak self] e in
                guard let self, e.cgEvent?.getIntegerValueField(.eventSourceUserData) != synthetic else {
                    return
                }
                if e.type == .keyDown && e.modifierFlags.contains([.option, .shift]) && e.keyCode == 1 {
                    self.show()
                    return
                }
                if e.type == .mouseMoved && ![Phase.executing, .planning].contains(self.session.gate.phase) {
                    return
                }
                if self.session.listening || self.session.preview != nil || self.session.context != nil
                    || [.planning, .executing, .verifying].contains(self.session.gate.phase)
                {
                    self.stop()
                }
            }
            s.monitorAvailable = monitor != nil
        }
    }
    @objc func pause(_ n: Notification) {
        if n.name != NSWorkspace.didActivateApplicationNotification || !session.demo { stop() }
    }
    @objc func stop() { session.stop() }
    @objc func show() { panel.makeKeyAndOrderFront(nil) }
}
MainActor.assumeIsolated {
    signal(SIGPIPE, SIG_IGN)
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = Delegate()
    app.delegate = delegate
    app.run()
}
