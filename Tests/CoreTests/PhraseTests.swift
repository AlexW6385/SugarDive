import Testing

@testable import Core

/// Everyday phrases on one window. Each line is an answer, then the phrases that should lead to it.
private func check(_ table: String, _ w: World, _ topic: String) {
    var wrong = [String]()
    var total = 0
    for line in table.split(separator: "\n") {
        let parts = line.components(separatedBy: " <- ")
        for q in parts[1].components(separatedBy: " / ") {
            total += 1
            let got = ask(q, w)
            if got != parts[0] { wrong.append("\(q): \(got), expected \(parts[0])") }
        }
    }
    #expect(wrong.isEmpty, "\(topic) \(total - wrong.count)/\(total)\n\(wrong.joined(separator: "\n"))")
}

@Test func clicking() {
    check(
        """
        press 8 <- 点分享 / 点击分享 / 点一下分享 / 帮我点一下分享 / 请点击分享按钮 / 按分享 / 点开分享 / 单击分享 / 分享 / 点那个分享 / 点按分享 / 轻点分享 / 选择分享 / 分享点一下 / 把分享点一下 / 麻烦你点一下那个分享按钮吧 / click 分享 / 点叫分享的按钮
        press 9 <- 打开评论 / 我要看评论 / 点评论 / 看看评论
        press 5 <- 点下载 / 下载 / 点下载按钮
        press 1 <- 点返回 / 点返回按钮 / 返回 / 点 back / click the back button
        press 2 <- 点前进
        press 16 <- 点蓝牙 / 打开蓝牙 / 开启蓝牙 / 把蓝牙打开 / 蓝牙打开
        say 「蓝牙」已经是关闭的 <- 关闭蓝牙 / 把蓝牙关掉
        """, world(), "clicking")
}
@Test func positions() {
    check(
        """
        press 7 <- 点右边的收藏 / 点击右侧的收藏按钮 / 右边那个收藏 / 点最右边的收藏 / 点右边收藏 / 点收藏右边那个 / 收藏，右边的
        press 6 <- 点左边收藏 / 点左侧的收藏 / 点第一个收藏 / click the left 收藏
        press 14 <- 点第二个播放 / 点中间的播放 / 点中间那个播放 / 播放第二个
        press 15 <- 第三个播放 / 点最下面的播放 / 点最后一个播放 / 点倒数第一个播放 / 点最后那个播放
        press 13 <- 点最上面那个播放 / 点第一个播放 / 点倒数第三个播放
        press 9 <- 点分享下面的那个按钮 / 点分享下面的按钮
        choose press 6 | press 7 <- 点收藏 / 收藏
        """, world(), "positions")
}
@Test func scrolling() {
    check(
        """
        scroll 0 1 50 <- 下翻半页 / 往下翻半页 / 向下滚动半页 / 往下滚半屏
        scroll 0 1 85 <- 往下滚 / 向下滚动 / 往下翻 / 向下翻页 / 往下滑 / 页面往下 / 翻页 / scroll down / 继续往下 / 向下滑动页面 / 往下拉 / 下翻 / 再往下 / 向下轻扫 / 下一页 / 翻到下一页 / 往下翻一页
        scroll 0 1 15 <- 往下拉一点 / 往下一点 / 再往下滚一点点
        scroll 0 -1 85 <- 上翻 / 往上滚 / 向上滚动 / scroll up
        scroll 0 -1 15 <- 往上翻一点
        scroll 0 -1 0 <- 回到顶部 / 滚动到顶部 / 滑到最上面 / 滚到开头 / go to the top
        scroll 0 1 0 <- 滚到最下面 / 滚动到底部 / 滑到最下方 / 翻到底 / 拉到最底下 / scroll to the bottom
        scroll 1 0 85 <- 向右滚动 / 往右滑
        scroll -1 0 0 <- 滚动到最左侧
        scroll 0 1 85 ×3 <- 向下滚动三次 / 向下滚动3次
        scroll 0 1 85 ×2 <- 往下翻两页
        """, world(), "scrolling")
}
@Test func typing() {
    check(
        """
        type 4 你好 <- 输入你好 / 打字你好 / 写你好 / 帮我输入你好 / 输入：你好 / 输入“你好”
        type 4 hello world <- 输入 hello world / type hello world
        type 4 Hello <- 输入 Hello
        type 4 别忘了取消订阅 <- 输入别忘了取消订阅
        type 4 猫 <- 在搜索框输入猫 / 在搜索里输入猫 / 往搜索框里输入猫 / 搜索框里输入猫 / 在搜索栏中输入猫
        type 4 猫 ↩ <- 搜索猫 / 搜一下猫 / 输入猫然后回车 / 帮我搜索一下猫 / 在搜索框输入猫并回车 / 在搜索框搜索猫
        type 4 天气 ↩ <- 搜一下天气 / 搜寻天气 / search 天气 / search for 天气
        """, world(focus: 4), "typing")
    check("focus 4 <- 聚焦搜索 / 点搜索框 / 点一下搜索栏 / 选中搜索框 / 点输入框", world(), "focusing")
}
@Test func keys() {
    check(
        """
        key ↩ <- 回车 / 按回车 / 按一下回车 / 按回车键 / 敲回车 / 按 enter / 换行
        key ␣ <- 按空格 / 空格 / 按空格键
        key ⎋ <- 按 esc / esc / 按 escape 键
        key ⇥ <- 按 tab / tab
        key ⇥ ×3 <- 按三次 tab / 按 tab 三次
        key ⌫ <- 删掉 / 退格 / 按删除键
        key ⌦ <- 向前删除
        key ⌘G <- 查找下一个
        key ↓ <- 按下箭头 / 向下箭头 / 按向下键 / 下键
        key ⌘C <- 按 command c / 按 cmd+c / command 加 c
        key ⇧⌘T <- 按 command shift t / cmd+shift+t
        press Copy <- 复制 / 拷贝 / 复制一下 / 帮我复制 / 把这个复制一下 / copy
        press Copy <- 拷贝该内容 / 拷贝此内容 / 拷贝所选内容 / 复制选中的内容
        key ↓ <- 下移 / 向下移动
        key ↑ ×3 <- 向上移动3次
        key ⇧⇥ <- 上一栏
        press Paste <- 粘贴 / 粘贴一下 / 粘贴到这里
        press Undo <- 撤销 / 撤回
        press Undo ×2 <- 撤销两次
        press Select All <- 全选 / 全部选中
        press Save <- 保存 / 保存一下 / 保存文件
        press Find… <- 查找
        press Print… <- 打印
        press New Folder <- 新建文件夹
        """, world(), "keys")
}
@Test func pointing() {
    check(
        """
        doubleClick 11 <- 双击项目 / 项目双击 / 连按两下项目 / 点两下项目
        rightClick 11 <- 右键项目 / 右键点击项目 / 右击项目 / 在项目上点右键 / 右键点一下项目 / right click 项目
        doubleClick 1 <- 双击 / 双击一下 / 点按两次
        rightClick 1 <- 右键 / 点右键
        press 1 <- 点一下 / 点击
        rightClick 8 <- 显示分享的操作 / 查看分享的选项
        doubleClick 12 <- 打开目标文件夹
        hover 8 <- 鼠标移到分享 / 把鼠标放到分享上 / 移到分享 / 把鼠标移动到分享上面 / 鼠标指向分享
        drag 11 12 <- 把项目拖到目标文件夹 / 拖动项目到目标文件夹 / 把这个拖到目标文件夹 / 把项目移到目标文件夹 / 把项目放进目标文件夹 / 项目放进目标文件夹 / 拖到目标文件夹 / 将项目拖到目标文件夹里
        """, world(), "pointing")
}
@Test func windowsAndApps() {
    check(
        """
        press New Tab <- 再开一个标签页 / 打开一个标签页
        press Close Tab <- 关闭这个网页 / 关掉这个页面
        press New Folder <- 新建一个文件夹 / 帮我新建一个文件夹
        press Zoom In <- 放大一点 / 再放大一点
        key ⌃⇥ <- 切换标签页 / 下一个标签页
        key Mute <- 把声音关掉 / 静音 / 关掉声音
        key Unmute <- 取消静音 / 打开声音
        key Volume + <- 音量调高一点 / 再大声一点 / 把音量调大
        key Brightness + <- 亮度调高一点 / 屏幕亮一点
        doubleClick 11 <- 双击打开项目 / 双击项目
        open Safari <- 打开 Safari / 启动 Safari / 切换到 Safari / 切到 safari / open safari
        open 微信 <- 切换到微信 / 打开微信 / 帮我打开一下微信 / 打开微信应用
        open Google Chrome <- 打开 chrome / 打开 Google Chrome / 打开 Chrome 浏览器 / 切换到 Chrome 浏览器
        open Visual Studio Code <- 打开 VS Code / 打开 vscode / 打开 Visual Studio Code
        open 系统设置 <- 打开系统设置
        quit Safari <- 退出 Safari / 关闭 Safari / 把 Safari 关掉
        hide Safari <- 隐藏 Safari
        blocked 「微信」 is not running <- 退出微信
        press AXCloseButton <- 关闭窗口 / 关掉窗口 / 关闭这个窗口 / 把窗口关掉 / 关闭当前窗口
        press AXMinimizeButton <- 最小化窗口 / 最小化 / 把窗口最小化 / 最小化这个窗口
        press AXFullScreenButton <- 全屏 / 进入全屏 / 窗口全屏
        press New Tab <- 新建标签页 / 新建一个标签页 / 开个新标签页 / 打开新标签页
        press Close Tab <- 关掉这个标签页 / 关闭标签页 / 关闭当前标签页
        press New Window <- 新建窗口 / 开一个新窗口
        key ⌃⇥ <- 切到下一个标签 / 下一个标签页
        press File <- 打开文件菜单 / 点文件菜单 / 文件菜单
        press Copy <- 点编辑菜单里的拷贝 / 编辑菜单里的拷贝
        press 3 <- 刷新 / 刷新一下 / 重新加载页面 / 刷新网页
        press 1 <- 后退 / 后退一页 / 回到上一页
        press 2 <- 前进 / 前往下一页
        press Settings… <- 打开设置 / 设置
        quit Google Chrome <- 退出应用 / 退出这个应用 / 退出 / 退出此应用程序 / 关闭这个应用
        hide Google Chrome <- 隐藏 / 隐藏应用 / 隐藏这个应用
        open Safari <- 切换应用 / 上一个应用 / 切回去
        press Zoom Out <- 缩小
        press Fill <- 最大化 / 最大化窗口 / 把窗口最大化
        blocked This app doesn’t offer 「另存为」 <- 另存为
        key ⇧⌘3 <- 截图 / 截屏
        key ⌃⌘Q <- 锁屏 / 锁定屏幕
        """, world(), "windows and apps")
}
@Test func aSingleTabIsClosedLikeAnyOther() {
    func tabs(_ names: [String]) -> World {
        world(names.enumerated().map { Element($0 + 1, "AXTab", [$1], box(10 + Double($0) * 200, 5, 180)) })
    }
    for names in [["天气"], ["天气", "新闻"]] {
        for q in ["关闭标签页", "关掉这个标签页", "关闭当前标签页", "把标签页关掉"] {
            #expect(ask(q, tabs(names)) == "press Close Tab", "\(q) with \(names.count)")
        }
    }
}
@Test func wordsNobodyKnowsAreNotIgnored() {
    let account = [
        Element(1, "AXButton", ["删除"], box(10, 10)), Element(2, "AXButton", ["注销账户"], box(10, 60)),
    ]
    let cart = [
        Element(1, "AXButton", ["Add"], box(10, 10)), Element(2, "AXButton", ["Add to Cart"], box(200, 10)),
    ]
    let history = [
        Element(1, "AXButton", ["Clear"], box(10, 10)),
        Element(2, "AXButton", ["Clear History"], box(200, 10)),
    ]
    func q(_ s: String, _ e: [Element]) -> String { ask(s, world(e, menus: false)) }
    #expect(q("点删除账户", account) == "unknown 删除账户")
    #expect(q("点加入购物车", cart) == "press 2")
    #expect(q("点清除历史记录", history) == "unknown 清除历史记录")
    #expect(q("点保存为模板", [Element(1, "AXButton", ["保存"], box(10, 10))]) == "unknown 保存为模板")
    #expect(q("点减速", [Element(1, "AXButton", ["Subtract"], box(10, 10))]) == "unknown 减速")
    // Polite words before the verb mean nothing, after it they are a name.
    #expect(
        q("点开始", account) == "unknown 开始" && q("点现在", account) == "unknown 现在"
            && q("开始点删除", account) == "press 1")
    #expect(q("点画上去的字", account) == "unknown 画上去的字")
    #expect(
        q(
            "打开设置",
            [
                Element(1, "AXButton", ["Open"], box(10, 10)),
                Element(2, "AXButton", ["Settings"], box(99, 10)),
            ]) == "press 2")
}
