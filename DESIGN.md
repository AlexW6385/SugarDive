# Design

SugarDive is a voice assistant that operates a Mac: it listens, looks at the window in front, and does what was said. Everything runs on the Mac itself, on a MacBook Air with 8 GB.

This page is the blueprint of what is built. Why it is built this way, and what was tried and given up, is in [Decisions](docs/DECISIONS.md). How it is tested is in [Testing](docs/TESTING.md).

## The idea

SugarDive explores how a model chooses tools from the current screen, recent speech and observed results. The desktop session requires a Mind implementation. ToolSpec supplies the standard action descriptions and decoding rules. The executor resolves targets, checks the plan and records the outcome. A failed inference does not trigger a rule-based substitute.

[Architecture](docs/ARCHITECTURE.md)

## One request

```mermaid
flowchart TD
    A[Microphone] -->|loud enough to be speech| B["X-ASR<br/>writes Chinese and English while you speak"]
    A -.->|at the same moment| C["Read the window<br/>names and places of all controls"]
    C --> D["Qwen3.5 4B reads the list<br/>before you have finished"]
    B -->|pause| F["Qwen3.5 4B writes one line<br/>click Share"]
    D --> F
    F --> G{"Needs confirmation?"}
    G -->|yes| H[Wait for confirmation]
    G -->|no| I[Check the target again, act, watch the window]
    H --> I
    I --> J["Mark what really happened<br/>Clicked Share. Window changed."]
    J -->|the model wrote more| F
    J -->|otherwise| A
```

1. **Hear.** While it is quiet only the loudness is measured. Speech opens a part, which also gets the 0.8 s before it, so no first syllable is lost. X-ASR writes along, about every half second.
2. **Notice the pause.** After 0.42 s of silence the recognizer gets two seconds of artificial silence at once, which makes it write the last words within 0.1 s. The turn ends after 0.85 to 2 seconds of stable recognized words. If sound continues, the app requests the final transcript before acting.
3. **Look.** A changed screen can trigger prefill. The actual cache hit depends on the shared prefix.
4. **Choose.** Each ordinary request goes to the model. It can select a tool, answer, ask for clarification or decline to act.
5. **Check and act.** The control is looked up again just before the click. If it moved, is covered or is gone, nothing is clicked. The mouse really moves there, so you can see it.
6. **Mark.** The program writes down what it did and whether the window changed. With `more` the model gets another look after the window responds, up to 20 actions per request. If a step gets no response, the dependent steps stop.

Speaking again at any point stops what is being thought about. The interrupted request stays in the history as a separate segment.

## What the model reads and writes

Instructions, tools and examples precede the screen and recent history. The current request is the final user message. A sample window follows.

```
App: Shop (Shoes)
# Buttons
Cart [top right]
Add to wishlist [right]
Next page [bottom right]
# Rows
Boots [left]
Sandals [left]
# Cursor
None
# Other apps
Maps, Mail, Clock
```

| Said | Answer |
|---|---|
| Show me my cart | `click Cart` |
| Open Maps and search for hospitals | `open Maps` and a second line `more` |
| Open Maps and search for hospitals (Maps opened, window changed) | `search hospitals` |
| I just got home and am changing shoes | `none` |

See [ToolSpec](Sources/Core/Tools.swift) for the standard tools. Places such as top right are only for the model to tell things apart. The coordinates stay in the program, which turns the name back into a point.

SpeechWindow keeps five complete previous utterances. Only the live preview uses a 100-character limit. Each committed utterance carries its own action results, replies and interruptions. The current request goes last, in full, after earlier segments and the progress of this turn.

## Who decides what

| The program | The model |
|---|---|
| When a sentence is over, and when to stop | What the sentence means |
| Which controls exist, and where | Which one is meant |
| Whether something was really done | Whether anything is left to do |
| Which actions need confirmation | Whether it was spoken to at all (`none`) |
| Stop, cancel, confirm and numbers | What to type and what to look up |
| Execute the selected tool | Choose typing or submitting a search |

## Why it is fast enough

Starting the microphone loads the weights and fixed instructions. Speech onset triggers a screen read. Stable changes can trigger further prefills until 20 seconds after the last voice activity. During silence beyond that window, both periodic scans and speculative app-switch reads pause. Only the newest pending scene is kept. The foreground request waits for an active prefill to finish and sends the full prompt to the same slot. The backend reuses the matching token prefix. Check cache_n and prompt_n for each response to measure actual reuse.

## The parts

| Folder | What it does |
|---|---|
| [`Core`](Sources/Core) | All decisions. Knows nothing about macOS, so it is tested without a screen |
| — [`Flow`](Sources/Core/Flow.swift) | The conversation: when a phrase ends, what runs, what is asked, what comes next |
| — [`Mind`](Sources/Core/Mind.swift) | The list, the instructions and the grammar for the model |
| — [`Talk`](Sources/Core/Talk.swift) | What was said and done lately, with the marks |
| — [`Reader`](Sources/Core/Reader.swift), [`Finder`](Sources/Core/Finder.swift) | The rules: every way to read a phrase, matched with what is on the screen |
| — [`Say`](Sources/Core/Say.swift) | What needs confirmation, and how a step is put into words |
| [`Audio`](Sources/Audio) | Microphone, loudness, X-ASR |
| [`Sherpa`](Sources/Sherpa) | The few C calls to the library that runs X-ASR |
| [`Inference`](Sources/Inference) | Starts and asks the language model, downloads both models |
| [`Mac`](Sources/Mac) | Reads windows, moves the mouse, types, watches what happens |
| [`App`](Sources/App) | The card on the screen, the log, the checks |
| [`Lab`](Sources/Lab) | A window with one of everything, to test against |

About 21,000 pairs of Chinese and English names come from the translation tables of the apps and of macOS, so a spoken translation of Share can find the English button without a word list of its own.

## What it runs on

| | Size | Memory |
|---|---|---|
| Qwen3.5 4B, 4-bit, on [llama.cpp](https://github.com/ggml-org/llama.cpp) | 2.6 GB | 2.6 GB and 0.7 GB for the server |
| [X-ASR](https://huggingface.co/GilgameshWind/X-ASR-zh-en) 480 ms, on [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) | 0.14 GB | about 0.3 GB |
| The app | 1 MB | 0.07 GB |

Both models are downloaded when the app is opened for the first time and checked against fixed checksums. They leave memory ten minutes after listening stops. The model server only listens on the loopback address, with a key that changes on every start.

## Limits

- A control that macOS does not list cannot be used by name. “show numbers” numbers what can be clicked, “show grid” divides the window.
- Requests with several steps work one step at a time but not reliably yet. Finding something across pages still uses an older loop of its own ([`Goal`](Sources/Core/Goal.swift)), with 8 steps and 75 seconds.
- Some talk that is not meant for the computer is still taken for something to type.
- Sound from the Mac's own loudspeaker is not filtered out, so a voice in a video can interrupt.
- Password fields are never read, noted down or filled in.
