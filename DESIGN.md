# Design

SugarDive is a voice assistant that operates a Mac: it listens, looks at the window in front, and does what was said. Everything runs on the Mac itself, on a MacBook Air with 8 GB.

This page is the blueprint of what is built. Why it is built this way, and what was tried and given up, is in [Decisions](docs/DECISIONS.md). How it is tested is in [Testing](docs/TESTING.md).

## The idea

A small language model is good at one narrow thing: given a short list and a sentence, pick the right line. So everything around it is arranged to ask only that.

- **Input is text, not pixels.** macOS already keeps a list of every button, link and field for accessibility. SugarDive hands that list to the model instead of a screenshot.
- **Output is one short line.** `click Share`, `scroll down`, `open Maps`. A grammar makes it impossible to name something that is not on the list.
- **The program does the rest.** It knows when to ask, checks the target again, moves the mouse, sees what happened and tells the model. It never leaves to the model what it can know for certain.

## One request

```mermaid
flowchart TD
    A[Microphone] -->|loud enough to be speech| B["X-ASR<br/>writes Chinese and English while you speak"]
    A -.->|at the same moment| C["Read the window<br/>names and places of all controls"]
    C --> D["Qwen3.5 4B reads the list<br/>before you have finished"]
    B -->|0.42 s of silence| E{"Do the rules<br/>explain every word?"}
    E -->|yes| G
    E -->|no| F["Qwen3.5 4B writes one line<br/>click Share"]
    D --> F
    F --> G{"Needs confirmation?"}
    G -->|yes| H[Wait for 确定]
    G -->|no| I[Check the target again, act, watch the window]
    H --> I
    I --> J["Mark what really happened<br/>【已做完：click Share，画面变了】"]
    J -->|the model wrote more| F
    J -->|otherwise| A
```

1. **Hear.** While it is quiet only the loudness is measured. Speech opens a part, which also gets the 0.8 s before it, so no first syllable is lost. X-ASR writes along, about every half second.
2. **Notice the pause.** After 0.42 s of silence the recognizer gets two seconds of artificial silence at once, which makes it write the last words within 0.1 s. The model starts to think right then. The request runs when it has been quiet for 0.85 to 2 s, depending on how complete the sentence is.
3. **Look.** The window is read when an app comes to the front and when somebody starts to speak. The list goes to the model immediately, so that only the words are left to read afterwards.
4. **Choose.** Plain commands such as 往下翻 or "click Share", where the rules can explain every single word, need no model. Everything else is one question to the model, including what exactly is to be typed or looked up.
5. **Check and act.** The control is looked up again just before the click. If it moved, is covered or is gone, nothing is clicked. The mouse really moves there, so you can see it.
6. **Mark.** The program writes down what it did and whether the window changed. With `more` the model gets another look after the window responds, up to 20 actions per request. If a step gets no response, the dependent steps stop.

Speaking again at any point stops what is being thought about. The words are kept and become the beginning of the next request.

## What the model reads and writes

The instructions and 27 examples come first and never change. Then the window, then the words:

```
应用：Shop「Shoes」
# 按钮
Cart [右上]
Add to wishlist [右边]
Next page [右下]
# 行
Boots [左边]
Sandals [左边]
# 光标
无
# 其他应用
Maps、Mail、Clock
```

| Said | Answer |
|---|---|
| 看看购物车里有啥 | `click Cart` |
| 打开地图然后搜一下医院 | `open Maps` and a second line `more` |
| 打开地图然后搜一下医院【已做完：open Maps，画面变了】 | `search 医院` |
| 我刚到家在换鞋呢 | `none` |

There are 15 actions: click, double, right, drag, type, key, scroll, search, go, slide, calc, open, quit, say and none. Places such as 右上 are only for the model to tell things apart. The coordinates stay in the program, which turns the name back into a point.

When the words point back to something, as 不是这个 and 再大一点 do, the last two requests go in front of them with their marks. A request that stands on its own gets no history, because the model then tended to do the old thing again.

## Who decides what

| The program | The model |
|---|---|
| When a sentence is over, and when to stop | What the sentence means |
| Which controls exist, and where | Which one is meant |
| Whether something was really done | Whether anything is left to do |
| Which actions need a 确定 | Whether it was spoken to at all (`none`) |
| Stop, cancel, confirm and numbers | What to type and what to look up |
| Obvious slips, such as `type` after 搜索 | |

## Why it is fast enough

The model reads about 290 tokens a second and writes 27. A window is 200 to 800 tokens, so reading it after the last word would take up to three seconds. Three things avoid that.

- **The list is read ahead**, while the person speaks.
- **It is the same list whatever is said.** Every control has its place mark, and controls that the words mention but that had no room come after the list. The question therefore starts with exactly the text that was read ahead, and 10 to 13 new tokens are left.
- **One model, one request at a time.** The recognizer runs on the processor, the language model has the graphics chip to itself.

With the list read, an answer takes 0.43 s at the median over 72 real requests.

## The parts

| Folder | What it does |
|---|---|
| [`Core`](Sources/Core) | All decisions. Knows nothing about macOS, so it is tested without a screen |
| — [`Flow`](Sources/Core/Flow.swift) | The conversation: when a phrase ends, what runs, what is asked, what comes next |
| — [`Mind`](Sources/Core/Mind.swift) | The list, the instructions and the grammar for the model |
| — [`Talk`](Sources/Core/Talk.swift) | What was said and done lately, with the marks |
| — [`Reader`](Sources/Core/Reader.swift), [`Finder`](Sources/Core/Finder.swift) | The rules: every way to read a phrase, matched with what is on the screen |
| — [`Say`](Sources/Core/Say.swift) | What needs a 确定, and how a step is put into words |
| [`Audio`](Sources/Audio) | Microphone, loudness, X-ASR |
| [`Sherpa`](Sources/Sherpa) | The few C calls to the library that runs X-ASR |
| [`Inference`](Sources/Inference) | Starts and asks the language model, downloads both models |
| [`Mac`](Sources/Mac) | Reads windows, moves the mouse, types, watches what happens |
| [`App`](Sources/App) | The card on the screen, the log, the checks |
| [`Lab`](Sources/Lab) | A window with one of everything, to test against |

About 21,000 pairs of Chinese and English names come from the translation tables of the apps and of macOS, so 分享 finds a button called Share without a word list of its own.

## What it runs on

| | Size | Memory |
|---|---|---|
| Qwen3.5 4B, 4-bit, on [llama.cpp](https://github.com/ggml-org/llama.cpp) | 2.6 GB | 2.6 GB and 0.7 GB for the server |
| [X-ASR](https://huggingface.co/GilgameshWind/X-ASR-zh-en) 480 ms, on [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) | 0.14 GB | about 0.3 GB |
| The app | 1 MB | 0.07 GB |

Both models are downloaded when the app is opened for the first time and checked against fixed checksums. They leave memory ten minutes after listening stops. The model server only listens on the loopback address, with a key that changes on every start.

## Limits

- A control that macOS does not list cannot be used by name. 显示编号 numbers what can be clicked, 网格 divides the window.
- Requests with several steps work one step at a time but not reliably yet. Finding something across pages still uses an older loop of its own ([`Goal`](Sources/Core/Goal.swift)), with 8 steps and 75 seconds.
- Some talk that is not meant for the computer is still taken for something to type.
- Sound from the Mac's own loudspeaker is not filtered out, so a voice in a video can interrupt.
- Password fields are never read, noted down or filled in.
