# Testing

How to tell whether a change made SugarDive better, what is there for it, and what went wrong on the way. [Design](../DESIGN.md) · [Decisions](DECISIONS.md)

## Model replay suites

The default `Scripts/check steps` runs 74 requests in `Tests/steps.json`. It accepts some output variations and requires at least 70% correct. The following suites use exact matching against their expected patterns. One missed exact case fails that run.

| File under `Tests/` | Requests | Focus |
|---|---:|---|
| `model-routing.json` | 11 | Tool selection and fields |
| `voice-replay.json` | 5 | Recent conversation |
| `continuation.json` | 13 | Corrections and follow-ups |
| `brightness.json` | 7 | Absolute and relative brightness |
| `search-replacement.json` | 4 | Replacement versus insertion |
| `function-keys.json` | 3 | Function keys and forward delete |
| `intent.json` | 16 | Experimental volume and intent study |

Run one with `Scripts/check steps Tests/continuation.json`. This can close an existing app instance. These development suites have different purposes and scoring rules. No single score measures overall assistant quality.

## Five kinds of tests

Each one answers a different question. A failure further down says little as long as the ones above are not known.

| | Question | How | Needs |
|---|---|---|---|
| 1 | Is the logic right? | Tests of `Core` with a scripted desk and a scripted model, `Scripts/swift test` | Nothing, runs in seconds |
| 2 | Is it heard correctly? | Recorded sentences, `Scripts/check speech folder` | WAV files with their texts |
| 3 | Does the model choose the right step? | Written windows with requests, `Scripts/check steps` | The model |
| 4 | Do basic things work on a real screen? | `Scripts/check basic` | The screen, for some minutes |
| 5 | Do whole tasks work on real sites? | `Scripts/check smart` | The screen and the network |

Everything that needs a Mac runs on the Mac of the person who uses it. Machines on the net cannot click, hear or see a window.

### Basic and smart

The tests in real apps are divided by what they ask of the model, because the two fail for different reasons.

- **[Basic](../Tests/basic.json)** is what everybody does all day: click, scroll, type, switch apps, open a folder, change a setting. It has to work every time, and failures are bugs in reading the window or in clicking.
- **[Smart](../Tests/smart.json)** is a whole story with a goal: find a video on Bilibili and watch it from the middle, look up a player on op.gg. Failures are mostly choices of the model.

After every step the test looks at the screen itself, not at what SugarDive claims. A story ends with the first step that goes wrong, and everything after it counts as not done. When something fails, the log holds what was read, what was offered to the model, what it answered and what the window did, so the failing stage can be found without repeating anything.

### Lab

Real apps change, show dialogs and hold real data. [Lab](../Sources/Lab/main.swift) is a small app with one of everything: twins, a list, a slider, a switch, a drag target, a context menu. Each control writes into a status line what really happened to it. `open Lab.app` and talk to it. With `--fixture` it becomes a small library with pages that fail to load, for finding things across several pages.

### Recording a voice

Computer voices are far too clean, and all early speech numbers in this project came from ten of them. [`Tests/record.html`](../Tests/record.html) is one page for getting real ones: it shows a sentence, records it, and the space bar goes on to the next. Thirty sentences, ten Chinese, ten English and ten mixed, take about three minutes. At the end it saves a ZIP with the WAV files and `samples.json`, which `Scripts/check speech` reads directly. Nothing leaves the browser. The recordings themselves are not in this repository.

## Current logic tests

On 2026-12-25, `Scripts/swift test` passed all 169 tests. These cover program behavior. The model and real-window benchmarks below still need a new run after the change to model-driven desktop actions.

## Historical baseline

MacBook Air M2, 8 GB, 2026-12-24.

| Test | Result |
|---|---|
| Logic | 137 of 137 |
| Speech, 30 recorded sentences | 29, whole sentence 0.1 s after the pause |
| First step, 72 requests from real use | 55, median 0.43 s |
| First step, the 74 in this repository | 58, median 0.39 s |
| Lab, 21 steps on a real window | 21, 0.25 s from the words to the action |
| Whole requests, the same 72 | 49: 37 of 48 with one step, 3 of 11 with several, 9 of 13 that should do nothing |

The first-step scores measure the model alone. At the time, the app also handled some plain commands with rules. Ordinary desktop requests now go through the model.

From the version of 2026-12-23, not repeated in full since: 70 of 81 steps in real apps, Lab included. Calculator and switching apps 9 of 9, writing 11 of 11, browser 9 of 9, op.gg 6 of 6, folders 4 of 7, settings 4 of 6, Bilibili 6 of 12.

## What went wrong, and what it taught

**A score of 94 % on tests and a person who finds it stupid.** The 65 written requests were answered almost perfectly while daily use was disappointing. They were clean sentences on short, tidy windows. Real sentences begin with “uh”, stop in the middle and are heard on pages with sixty controls, half of them called "New Tab". Now the requests come from logs and the windows are the ones that were open.

**Made-up tasks measure the one who makes them up.** The first comparison of ways to do several steps used 57 invented tasks, most of them long. A look into the logs showed that nearly everything ever said was a single step, mixed with talk to other people. The set was thrown away and replaced by 72 requests, 13 of which should do nothing at all.

**The better idea was not better.** Three ways of doing several steps scored 48, 47 and 49. Without the comparison the new one would have been described as an improvement. It was taken because it is simpler, and that is how it is described.

**A good example can only be judged by leaving it out.** Shortening the instructions seemed safe and cost 13 of 33 right answers.

**Two seconds that nobody could explain.** Requests took 4.7 s although the window was read ahead. The log with every prompt showed why: the two lists differed in one detail. Since then the detailed log writes down how many tokens were already known and how many were read.

**Written tests cannot grow a history.** 72 requests looked fine one by one. In the first run on a real window, after seven requests in a row, the model repeated old ones and once closed the window. Each written request had come with at most one earlier one.

**The clock was wrong, not the recognizer.** X-ASR seemed to need 1.6 s for the first word. Every recording began with the click of the space bar, which the measurement took for speech. With the app's own test for speech it is 0.84 s.

**The test disturbed itself.** A check of the model measured two seconds for each answer on long windows. The app around it was reading the real screen at the same time and pushed the test window out of the memory of the model.

**A signature that changes takes the permissions with it.** Every build was signed anew, and macOS forgot what it had been allowed. `Scripts/signing-setup` makes one identity that stays.

**Noise is not silence.** At a desk with a keyboard an early version heard speech 19 times in two minutes. Speech now has to be louder than the room for a tenth of a second, which a key never is.

## Writing down a session

Every session appends to `~/Library/Logs/SugarDive/history.log`: what was heard, decided and done, but no sound. For everything the model reads and answers:

```sh
defaults write io.github.AlexW6385.SugarDive.SugarDive detailedLog -bool YES
```

`Scripts/trace.command` does it for one session only. These logs hold the text on the screen. Look through them before you share one.

## Voice replay

After `Scripts/package`, run `SugarDive.app/Contents/MacOS/SugarDive --steps "$PWD/Tests/voice-replay.json"`. This stops the running app. The local model sees simulated windows and prior turns. The check compares its output without executing desktop actions. Restart the app afterwards.

Use `Tests/model-routing.json` in the same command to compare everyday actions. The exact cases check the complete model response, including any additional steps. A single miss in an exact case fails the run.

Use `Tests/continuation.json` for bilingual corrections, deferred requests, cancellations and topic changes. These cases check raw model choices. The Swift tests also exercise retry, dispatch and verification against a fake desktop.
