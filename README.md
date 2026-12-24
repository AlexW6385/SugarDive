# SugarDive

Operate your Mac by voice, in Chinese, English or both. Speech recognition and the language model run on the Mac itself. No account, no API key, no cost per use.

**[中文](#中文)** · [How it works](DESIGN.md) · [Status and measurements](docs/STATUS.md)

- **Any app.** It reads the controls that macOS lists for accessibility, so there is no list of supported apps.
- **Fast where it can be.** Plain commands such as "scroll down" or 「点分享」 go through rules in a few milliseconds. Everything else goes to a small language model.
- **It cannot make up a button.** The model (Qwen3.5 4B) can only choose from what is on the screen at that moment.
- **Fits in 8 GB.** Developed and measured on a MacBook Air with M2 and 8 GB.

It works best for short, clear steps in the front window. Complex web pages, long tasks and look-alike buttons still go wrong, so keep an eye on it.

## Install

You need a Mac with Apple silicon, macOS 14 or later, about 6 GB of free space, and Apple's command line tools (`xcode-select --install`), because the app is built from source.

```bash
git clone https://github.com/AlexW6385/SugarDive.git
cd SugarDive
Scripts/setup
```

This downloads the model (2.7 GB), builds the app and opens it. Then allow what macOS asks for: Accessibility, Microphone and Speech Recognition. Input Monitoring (stops when you take over the mouse) and Screen Recording (reads text that has no label) are optional.

## Use

Click the microphone on the card and speak.

| | |
|---|---|
| Click | click Share · 点右边的收藏 · 点第二个播放 |
| Scroll | scroll down · 往下翻半页 · 回到顶部 |
| Apps and sites | open Safari · 打开 Chrome 搜索天气 |
| Write | 在备注里输入你好 |
| In your own words | 那个讲黑洞的视频打开看看 |
| Several steps | 帮我找到帮助中心里的安装指南 |
| No name on it | 显示编号, then say the number |
| Stop | 停止 · 取消 |

Deleting, sending and paying wait for a 「确定」. More in the [guide](docs/USAGE.md) (Chinese).

## Privacy

Audio, screen content and transcripts stay on the Mac. Password fields are not read. Each session writes a log with transcripts and some window text to `~/Library/Logs/SugarDive/`. Look through it before you share it.

## 中文

用语音操作 Mac，中文、英文、混着说都可以。语音识别和语言模型都在本机运行，不用账号，不用 API，不花钱。

- **不挑应用**：读取 macOS 辅助功能列出的控件，没有「支持列表」。
- **能快就快**：「点分享」「往下翻」这类指令走规则，几毫秒完成，其余交给小模型。
- **不会凭空点击**：模型（Qwen3.5 4B）只能从当前屏幕上真实存在的控件里选。
- **8 GB 内存能跑**：在 M2、8 GB 的 MacBook Air 上开发和测试。

目前适合在前台窗口做目标明确的短操作。复杂网页、长任务和相似按钮仍会出错，请留意结果。

### 安装

需要 Apple 芯片、macOS 14 以上、约 6 GB 空间，以及苹果的命令行工具（`xcode-select --install`），因为要从源码编译。

```bash
git clone https://github.com/AlexW6385/SugarDive.git
cd SugarDive
Scripts/setup
```

它会下载模型（2.7 GB）、编译并打开应用。然后按提示允许辅助功能、麦克风和语音识别。输入监控（你动鼠标时自动停下）和屏幕录制（识别没有名字的文字）可选。

点卡片上的麦克风就可以说话。叫不出名字的按钮，说「显示编号」再报数字。删除、发送、付款会等你说「确定」。完整说明见[使用说明](docs/USAGE.md)。

声音、屏幕内容和转写都留在本机，不读取密码框。会话日志在 `~/Library/Logs/SugarDive/`，含转写和部分窗口文字，分享前请检查。

## License

[MIT](LICENSE). The model and llama.cpp are downloaded separately and have their own licenses.
