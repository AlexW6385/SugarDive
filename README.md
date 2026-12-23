# SugarDive

Operate a Mac by voice or text, in Chinese, with English names mixed in: 「点右边的收藏」, 「往下翻半页」, 「打开备忘录」.

It works on whatever app is in front. There is no list of supported apps or buttons. Names come from the window itself, the menus of the app, the installed apps, and the translations that macOS and its apps ship with, so an English button also answers to its Chinese name. A language model on the Mac understands what is said in other words: 「看看何同学做的那个桌子」, 「上B站看看」. Everything runs on the Mac.

[How it works](DESIGN.md) · [Measurements and open points](docs/EVALUATION.md)

## Start

macOS 14 or later on Apple silicon, Swift 5.9 or later.

```bash
Scripts/signing-setup   # once, so that macOS keeps the permissions after a new build
Scripts/model           # once, downloads the language model and its server (2.7 GB)
Scripts/package         # builds SugarDive.app and Lab.app, a window for testing
open SugarDive.app
```

| Permission | Needed for |
|---|---|
| Accessibility | reading the names on screen and pressing them. Nothing works without it |
| Microphone, speech recognition | listening. Asked for the first time you turn it on |
| Input Monitoring | noticing that you took over, and the hold-to-talk key |
| Screen Recording | reading text that an app draws itself |

Speech needs dictation to be on (System Settings › Keyboard › Dictation). The Chinese language pack is downloaded the first time you listen, or added there by hand before macOS 26. To use Chinese names for the English buttons of web pages, download the offline translation in the settings of SugarDive (macOS 26 or later).

Click the microphone and speak. The ring around it moves with your voice, and the panel shows the words as they come. If it cannot hear or recognize anything, the panel says why. ⌥⇧S brings the panel up to type instead.

## Say

| | |
|---|---|
| Click | 点分享 · 点右边的收藏 · 点第二个播放 · 双击项目 · 右键项目 · 打开蓝牙 |
| Go on from there | 左边的 · 第二个 · 另一个 · 不，左边的 · 再来一次 |
| Scroll | 往下翻半页 · 往下滚一点 · 回到顶部 · 滚到最下面 |
| Write | 输入你好 · 在备注里输入你好 · 搜索天气 |
| Keys and commands | 复制 · 撤销 · 保存 · 按回车 · 按 command shift t · 声音大一点 · 暂停 · 截图 |
| Apps and windows | 打开微信 · 打开浏览器 · 切换到 Safari · 切回去 · 退出音乐 · 新建标签页 · 最大化窗口 |
| Menus | 点文件菜单里的导出图片 |
| Drag | 把项目拖到目标文件夹 |
| In your own words | 那个讲黑洞的视频打开看看 · 后面还有吗 · 上 YouTube 看看 · 35 除以 7 是几 |
| Several steps | 点分享然后点复制链接 · 打开 Chrome 搜索天气 |
| Things without a name | 显示编号 · 网格 |
| Stop | 取消 · 停止 · 停止听 |

Plain commands are carried out by rules within a few milliseconds. Everything else goes to the model, which can only choose something that is on the screen at that moment. Without the model the plain commands still work.

- **At once**: whatever was understood and does no harm, such as clicking, scrolling, typing and opening apps. A setting brings back a question before clicks and typing.
- **After an answer**: guesses. The target is highlighted. 「确定」 or Return carries it out, 「取消」 or Escape drops it.
- **Only by hand**: whatever is hard to take back, such as delete, send or pay. A voice in the room or in a video could say yes, so this needs Return or the mouse.

Using the mouse or the keyboard yourself cancels whatever is pending. The app can listen all the time, while the right Option key is held, or after its name 「小糖」.

## Privacy

Recognition, reading, translation and the model run on the Mac, and nothing is sent anywhere. The model answers on a local port with a key that changes at every start, and stops when it has not been needed for ten minutes. Recordings, transcripts, pictures and names from the screen are kept in memory only as long as they are needed. Two things are stored: your settings, and a copy of the public translations of macOS. Password fields are never read or filled, and while one is active SugarDive stays out. In the mode that listens all the time, it hears everyone in the room.

## Test

```bash
swift test       # Scripts/swift test when only the Command Line Tools are installed
Scripts/check    # on the screen and aloud, about eight minutes. Keep hands off the Mac meanwhile
```

`Scripts/check requests` puts 181 spoken requests to the rules and the model on screens that are written down in [requests.json](Tests/requests.json). `Scripts/check` works in Lab.app, Calculator, TextEdit and a test page in the browsers that are installed, reads System Settings and Font Book, and speaks to the microphone through the loudspeaker. It closes what it has opened, and leaves the settings, the clipboard and the volume as they were. One part alone: `Scripts/check listen`, or any other name listed at its top.
