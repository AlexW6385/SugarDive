# SugarDive

Operate your Mac by voice, in Chinese, English or both. Speech recognition (X-ASR, one model for both languages) and the language model run on the Mac itself. No account, no API key, no cost per use.

[Design](DESIGN.md) · [Decisions](docs/DECISIONS.md) · [Testing](docs/TESTING.md) · [Guide](docs/USAGE.md)

- **Any app.** It reads the controls that macOS lists for accessibility, so there is no list of supported apps.
- **Both languages in one sentence.** One recognizer hears Chinese and English while you speak.
- **Fast.** It reads the window while you talk. Response time depends on how much of the screen can be reused. Even simple desktop commands go through the model.
- **Screen-aware controls.** Qwen3.5 4B receives a list of targets. The app checks each target before acting.
- **Fits in 8 GB.** Developed and measured on a MacBook Air with M2 and 8 GB.

It works best for short, clear steps in the front window. Complex web pages, long tasks and look-alike buttons still go wrong, so keep an eye on it.

## Install

You need a Mac with Apple silicon, macOS 14 or later and about 4 GB of free space.

1. Download **[SugarDive.zip](https://github.com/AlexW6385/SugarDive/releases/latest/download/SugarDive.zip)**, open it and move SugarDive to Applications.
2. Open it. The app is not notarized by Apple, so macOS stops it the first time: go to System Settings › Privacy & Security, scroll down and choose **Open Anyway**.
3. It downloads its models once (2.8 GB) and shows the progress. If you quit in between, it goes on from there.
4. Click the microphone and allow Accessibility and Microphone. Input Monitoring (stops when you take over the mouse) and Screen Recording (reads text that has no label) are optional.

To build it yourself, install Apple's command line tools (`xcode-select --install`), clone this repository and run `Scripts/setup`.

## Use

Click the microphone on the card and speak.

| Task | Example |
|---|---|
| Click | Click Share. Click the second Play button. |
| Scroll | Scroll down half a page. Go to the top. |
| Apps and sites | Open Safari. Open Chrome and search for weather. |
| Write | Type hello in Notes. |
| Describe a target | Open the video about black holes. |
| Several steps | Find the installation guide in the help center. |
| Unnamed control | Show numbers, then say a number. |
| Stop | Stop. Cancel. |

When the card asks for confirmation, check the target and say “confirm”. This includes recognized delete, payment, overwrite and submission controls, and unfamiliar website suggestions. More in the [guide](docs/USAGE.md).

## Privacy

Audio, screen content and transcripts stay on the Mac. Password fields are not read. Sessions append transcripts and window text to `~/Library/Logs/SugarDive/history.log`. Look through it before you share it.

## Timeline

Launch a debug build, run `Scripts/trace.command`, or use `open SugarDive.app --args --debug` with the app closed. The log button opens `history.log.html` beside the raw log. Expand **Full model input** for each call or **Details** for actions and observations. Grouped preloads show changes to the screen and prompt. Refresh if live updates are blocked. The viewer uses `history.log.html.live.html` for recent changes. Logs grow over time and may contain private information.

[Architecture](docs/ARCHITECTURE.md) · [Commands](docs/COMMANDS.md) · [Capabilities](docs/CAPABILITIES.md) · [Tools](docs/TOOLS.md) · [Prompt study](docs/PROMPT-STUDY.md)

## License

[MIT](LICENSE). The models, llama.cpp and sherpa-onnx are downloaded separately and have their own licenses.
