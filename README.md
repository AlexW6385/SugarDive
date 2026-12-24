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
| Input Monitoring | noticing that you took over |
| Screen Recording | reading text that an app draws itself |

Speech needs dictation to be on (System Settings › Keyboard › Dictation). The Chinese language pack is downloaded the first time you listen, or added there by hand before macOS 26.

SugarDive is a small card with a microphone. Press it, and it listens until you press it again. The card shows what was heard and what was done. A right click quits.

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

What was understood is done at once. Only what cannot be taken back, such as delete, send or pay, waits for a 「确定」. When several things have the same name, each gets a number to choose by.

Using the mouse or the keyboard yourself stops whatever is going on.

## Privacy

Recognition, reading and the model run on the Mac, and nothing is sent anywhere. The model answers on a local port with a key that changes at every start, and stops when it has not been needed for ten minutes. Recordings, transcripts, pictures and names from the screen are kept in memory only as long as they are needed. Only a copy of the public translations of macOS is stored. Password fields are never read or filled, and while one is active SugarDive stays out. While the microphone is on, it hears everyone in the room.

## Test

```bash
Scripts/check basic                        # everyday steps, about five minutes
Scripts/check smart "Hide on bush #KR1"    # long stories on real sites
Scripts/check basic aloud                  # the same through the loudspeaker and the microphone
```

The tests run on this Mac only, in real apps. Keep hands off the mouse and keyboard meanwhile. What is said and what the screen should show then is in two files, and a new test is one more line in them:

| | |
|---|---|
| [Basic](Tests/basic.json) | clicks, menus, drag and lists in a test window, then sums, folders, writing, settings and web pages in Calculator, Finder, TextEdit, System Settings and Chrome |
| [Smart](Tests/smart.json) | finding a video on Bilibili by a few words of its title and watching it, looking up a player and an opponent on op.gg |

A story ends with the first step that goes wrong. The log in `Runs` then says what was heard, what the model chose, what was done, what was expected, and what was on the screen, so the reason can be found there.

`swift test` checks the code without a screen (`Scripts/swift test` when only the Command Line Tools are installed).
