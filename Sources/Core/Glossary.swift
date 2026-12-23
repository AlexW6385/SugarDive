// Spoken Chinese names for controls that an English interface labels in English. Only whole labels are
// listed, so a match is as strict as saying the label itself.
enum Glossary {
    private static let names: [String: [String]] = [
        "add": ["加号", "加"], "subtract": ["减号", "减"], "multiply": ["乘号", "乘"], "divide": ["除号", "除以"],
        "equals": ["等于号", "等号", "等于"], "point": ["小数点"], "percent": ["百分号"],
        "all clear": ["全部清除", "清零"], "clear": ["清除", "清空"],
        "ok": ["确定", "好的"], "cancel": ["取消"], "close": ["关闭"], "done": ["完成"], "save": ["保存"],
        "open": ["打开"], "edit": ["编辑"], "delete": ["删除"], "remove": ["移除"], "copy": ["复制", "拷贝"],
        "paste": ["粘贴"], "undo": ["撤销"], "redo": ["重做"], "new": ["新建"], "next": ["下一步", "下一个"],
        "previous": ["上一步", "上一个"], "continue": ["继续"], "back": ["返回", "后退"], "forward": ["前进"],
        "go back": ["返回", "后退"], "go forward": ["前进"], "reload": ["刷新", "重新加载"], "refresh": ["刷新"],
        "search": ["搜索", "查找"], "find": ["查找"], "share": ["分享", "共享"], "download": ["下载"],
        "upload": ["上传"], "print": ["打印"], "send": ["发送"], "reply": ["回复"], "favorite": ["收藏"],
        "favourite": ["收藏"], "like": ["点赞"], "play": ["播放"], "pause": ["暂停"], "mute": ["静音"],
        "settings": ["设置"], "preferences": ["偏好设置"], "help": ["帮助"], "more": ["更多"],
        "show sidebar": ["显示边栏"], "hide sidebar": ["隐藏边栏"], "home": ["主页", "首页"], "general": ["通用"],
        "network": ["网络"], "bluetooth": ["蓝牙"], "sound": ["声音"], "notifications": ["通知"],
        "displays": ["显示器"], "battery": ["电池"], "keyboard": ["键盘"], "wallpaper": ["墙纸", "壁纸"],
        "appearance": ["外观"], "accessibility": ["辅助功能"], "privacy & security": ["隐私与安全性"],
    ]
    static func spoken(_ label: String) -> [String] { [label] + (names[label] ?? []) }
}
