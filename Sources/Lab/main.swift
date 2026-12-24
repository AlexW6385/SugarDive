import AppKit

// A window with one of everything, for the basic test. Every control writes what happened to it into the status
// line, so the test can compare that with what was asked for.

final class Status: NSTextField {
    static let shared = Status(labelWithString: "status: ready")
    static func say(_ s: String) { shared.stringValue = "status: " + s }
}
final class DragBox: NSTextField {
    private var moved = false
    weak var goal: NSView?
    override func mouseDown(with event: NSEvent) { moved = false }
    override func mouseDragged(with event: NSEvent) { moved = true }
    override func mouseUp(with event: NSEvent) {
        guard moved, let goal, goal.bounds.contains(goal.convert(event.locationInWindow, from: nil)) else {
            return
        }
        Status.say("dropped on " + (goal.accessibilityLabel() ?? ""))
    }
}
final class Lab: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate,
    NSTextFieldDelegate
{
    var window: NSWindow!
    let table = NSTableView()
    func add(_ v: NSView, _ x: Double, _ y: Double, _ w: Double, _ h: Double = 28, _ to: NSView) {
        v.frame = NSRect(x: x, y: y, width: w, height: h)
        to.addSubview(v)
    }
    func button(_ title: String, _ tag: Int = 0) -> NSButton {
        let b = NSButton(title: title, target: self, action: #selector(pressed))
        b.tag = tag
        return b
    }
    private let pages = [
        "资料库": ["图书馆", "照片", "旅行指南"],
        "图书馆": ["文学", "科普", "历史"],
        "科普": ["星空图鉴", "海洋世界"],
        "照片": ["今年", "去年"],
        "去年": ["春季赏花", "秋季徒步"],
        "旅行指南": ["地图", "城市手册"],
        "地图": ["加载失败，重试", "返回首页"],
        "加载失败，重试": ["海岛地图", "大陆地图"]
    ]
    private func showPage(_ name: String) {
        let page = name == "返回首页" ? "资料库" : name
        window.title = page == "秋季徒步" ? page + "相册" : pages[page] == nil ? page + "详情" : page
        let v = window.contentView!
        v.subviews.forEach { $0.removeFromSuperview() }
        for (i, title) in (pages[page] ?? ["返回首页"]).enumerated() {
            add(button(title), 40, 460 - Double(i) * 60, 240, 36, v)
        }
    }
    @objc func pressed(_ b: NSButton) {
        if CommandLine.arguments.contains("--fixture") { showPage(b.title); return }
        Status.say("pressed \(b.title) \(b.tag)") }
    @objc func toggled(_ b: NSButton) { Status.say("\(b.title) \(b.state == .on ? "on" : "off")") }
    @objc func picked(_ p: NSPopUpButton) { Status.say("picked " + (p.titleOfSelectedItem ?? "")) }
    @objc func opened() { Status.say("opened row \(table.clickedRow + 1)") }
    @objc func copied(_ i: NSMenuItem) { Status.say("menu " + i.title) }
    func controlTextDidChange(_ n: Notification) {
        if let f = n.object as? NSTextField {
            Status.say("typed \(f.placeholderString ?? ""): \(f.stringValue)")
        }
    }
    @objc func entered(_ f: NSTextField) {
        Status.say("entered \(f.placeholderString ?? ""): \(f.stringValue)")
    }

    func numberOfRows(in tableView: NSTableView) -> Int { 200 }
    func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        NSTextField(labelWithString: "文件 \(row + 1)")
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        Status.say("selected row \(table.selectedRow + 1)")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let screen = NSScreen.main!.visibleFrame
        window = NSWindow(
            contentRect: NSRect(x: screen.minX + 20, y: screen.maxY - 620, width: 620, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "SugarDive Lab"
        let v = window.contentView!
        add(Status.shared, 20, 520, 560, 20, v)
        add(button("收藏", 1), 20, 470, 90, 28, v)
        add(button("收藏", 2), 500, 470, 90, 28, v)
        add(button("分享"), 130, 470, 90, 28, v)
        add(button("保存为模板"), 240, 470, 120, 28, v)
        let off = button("不可用")
        off.isEnabled = false
        add(off, 380, 470, 90, 28, v)
        let box = NSButton(checkboxWithTitle: "蓝牙", target: self, action: #selector(toggled))
        add(box, 20, 430, 200, 28, v)
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: ["红色", "绿色", "蓝色"])
        popup.target = self
        popup.action = #selector(picked)
        popup.setAccessibilityLabel("颜色")
        add(popup, 240, 430, 120, 28, v)
        for (i, name) in ["备注", "搜索"].enumerated() {
            let f = i == 0 ? NSTextField() : NSSearchField()
            f.placeholderString = name
            f.delegate = self
            f.target = self
            f.action = #selector(entered)
            add(f, 20 + Double(i) * 220, 390, 200, 26, v)
        }
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        let column = NSTableColumn(identifier: .init("name"))
        column.width = 240
        table.addTableColumn(column)
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(opened)
        let context = NSMenu()
        for t in ["重新命名", "复制路径"] {
            context.addItem(withTitle: t, action: #selector(copied), keyEquivalent: "").target = self
        }
        table.menu = context
        scroll.documentView = table
        add(scroll, 20, 100, 270, 270, v)
        let item = DragBox(labelWithString: "项目")
        item.isBordered = true
        add(item, 330, 250, 100, 30, v)
        let near = NSTextField(labelWithString: "目标文件夹")
        near.isBordered = true
        add(near, 480, 250, 110, 30, v)
        near.setAccessibilityLabel(near.stringValue)
        item.goal = near

        let menu = NSMenu()
        for (title, items) in [("SugarDive Lab", [("Quit", "q")]), ("文件", [("导出图片", "e"), ("存储", "s")])] {
            let top = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let sub = NSMenu(title: title)
            for (t, k) in items {
                let i = sub.addItem(
                    withTitle: t,
                    action: t == "Quit" ? #selector(NSApplication.terminate) : #selector(copied),
                    keyEquivalent: k)
                if t != "Quit" { i.target = self }
            }
            top.submenu = sub
            menu.addItem(top)
        }
        let edit = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        edit.submenu = NSMenu(title: "编辑")
        for (t, a, k) in [
            ("全选", #selector(NSText.selectAll), "a"), ("拷贝", #selector(NSText.copy(_:)), "c"),
            ("粘贴", #selector(NSText.paste), "v"),
        ] {
            edit.submenu!.addItem(withTitle: t, action: a, keyEquivalent: k)
        }
        menu.addItem(edit)
        NSApp.mainMenu = menu
        if CommandLine.arguments.contains("--fixture") { showPage("资料库") }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
let app = NSApplication.shared
let delegate = Lab()
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
