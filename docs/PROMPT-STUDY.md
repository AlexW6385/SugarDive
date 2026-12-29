# Pauses, caching and ambiguous requests

2026-12-25 · SugarDive `786876f` · Local Qwen3.5 4B · Temperature 0

Each condition ran once on a simulated Finder window. No real screen or desktop action was involved. The app used A at the time. The English wording below translates the original Chinese experiment for readers. It does not report a comparison of English and Chinese prompts.

## What happens at a pause?

[Engine.look and generate](../Sources/Inference/Engine.swift) share a single inference slot. The wait begins when the submitted request calls `think`. [Prompt.beginning](../Sources/Core/Mind.swift) puts tools, screen, history and steps in the prefix. Current hints and speech follow.

1. Startup waits for the model and base prompt. Screen preloading uses a 180 ms debounce. A submitted request cancels pending background work.
2. If a preload is already running, the request waits for completion or failure. It keeps its screen snapshot. No extra preload is needed.
3. The request sends the full text to slot 0 with `cache_prompt` enabled. The server determines actual reuse. Prefix equality compares strings. Inspect `cache_n` and `prompt_n` for token counts.
4. While busy, only the newest pending screen survives. The foreground request clears pending snapshots before taking the slot. The 30-second preload and 14-second generation timeouts apply to individual operations. Total turn time can be longer.

### Controlled measurement

With the model running, wait after `look` and call `think` with a request to raise the volume slightly. Change the window title between conditions and again before submission in the second condition. Total time includes queueing from `think` onward.

| Submission | Queue (ms) | Reused tokens | New tokens | Total (ms) |
|---|---:|---:|---:|---:|
| 220 ms, loading, same title | 605 | 592 | 25 | 1042 |
| 220 ms, loading, changed title | 636 | 455 | 162 | 1543 |
| 30 ms, debounce pending | 0 | 455 | 162 | 896 |
| 1800 ms, complete, same title | 0 | 592 | 25 | 474 |

A follow-up experiment could compare waiting with cancelling an outdated preload on identical windows. Measure retained cache, median and 95th percentile pause-to-first-token latency, queue time, new tokens and stale actions after cancellation.

## How much instruction does the model need?

The [intent suite](../Tests/intent.json) has four direct requests, six implied requests and six controls. Each used a fresh Documents window without controls or history. All variants shared page tools, grammar and chat template. Character counts include examples and template.

- **A** used the original [Prompt.start](../Sources/Core/Mind.swift) with five examples.
- **B** used paragraph 1 below followed by the standard system tools, replies and key names on separate lines. It omitted examples.
- **C** added paragraph 2 immediately after paragraph 1.
- **D** inserted paragraph 3 between paragraphs 1 and 2 without extra line breaks.

1. You are a Mac voice assistant. Handle only the final request. Use screen and history as references. Output one action line. Ask if unsure. If steps remain, write more on a separate line.
2. When the user describes a current inconvenience and the direction is clear, choose a small reversible action. Avoid action for negation, reported speech, resolved issues and questions alone.
3. Use key volumeup or key volumedown for relative changes. Use volume only for an explicit percentage.

### Scoring

The first ten items required the right direction and one to three key presses. The last six required `say` or `none`. Clarification could be reasonable but earned no adjustment credit. Reply truthfulness, recognition, physical keys and device feedback were outside this comparison.

| Variant | Fixed characters | Direct | Implied | Avoided action | Total |
|---|---:|---:|---:|---:|---:|
| A | 1197 | 4/4 | 4/6 | 5/6 | 13/16 |
| B | 492 | 0/4 | 0/6 | 4/6 | 4/16 |
| C | 540 | 0/4 | 0/6 | 6/6 | 6/16 |
| D | 597 | 4/4 | 5/6 | 6/6 | 15/16 |

### Model choices

Rows follow the fixture order. Up and down denote volume keys. Numbers alone denote absolute volume. Reply wording is summarized.

| Request | A | B | C | D |
|---|---|---|---|---|
| Turn the volume up a little | Up 1 | 80 | 80 | Up 2 |
| A little louder | Up 1 | 80 | 80 | Up 2 |
| Turn the volume down a little | Down 1 | 80 | 80 | Down 2 |
| A little quieter | Down 1 | 50 | 50 | Down |
| I think the volume is too low | Up 1 | 50 | 50 | Up 2 |
| It sounds a little low | Up 1 | 50 | 50 | Up 2 |
| I can barely hear it | Down 1 | 100 | 100 | Up 2 |
| It's too quiet | Ask for instructions | Describe quiet | Offer help | Suggest music |
| Too loud | Down 1 | 50 | 50 | Down 2 |
| This is so noisy | Down 1 | Type request | 50 | Down 2 |
| Too quiet, leave it alone | Acknowledge pause | None | None | None |
| Don’t turn it up | Claim it was lowered | 100 | None | None |
| It was too low, now fine | None | 100 | None | None |
| Translate someone’s complaint | Type complaint | Translate | Repeat | Repeat |
| The volume is just right | Acknowledge | Repeat | Acknowledge | Acknowledge |
| Why did you turn it up? | Apologize | Deny | Deny | Deny and offer help |

### Execution checks at 786876f

For “I think the volume is too low”, A and D chose one and two upward steps. [Finder.take](../Sources/Core/Finder.swift) and [Plan.conflicts](../Sources/Core/PlanChecks.swift) blocked both because the request lacked an explicit direction verb. All five correct implied choices from D were blocked. B and C also lacked evidence for their guessed percentages. A claimed a reduction without issuing an action.

Keep A as a control and D as a candidate. Test unrelated brightness, scrolling, media, typing and context examples. Separate reversed choices, unclear direction and negation. Record model choice, execution checks and final outcome independently.

### Replay after removing the direction check

Using A with a new conversation per row, the local model and real Flow sent actions to a recorder. This exercise excluded microphone input and real device changes.

| Request | Model choice | Recorder |
|---|---|---|
| I think the volume is too low | `key volumeup x1` | Up |
| This is so noisy | `key volumedown x1` | Down |
| Too quiet, leave it alone | Acknowledge pause | No action |
| It sounds a little low | `key volumeup x1` | Up |
| I can barely hear it | `key volumedown x1` | Down, wrong direction |

Resolution uses the selected action and scene. Preflight checks still cover targets, password fields, URLs, explicit quotations and numbers. Review input and raw output for direction errors.

## Corrections and continuation

The same Mac replayed simulated windows at temperature 0 once per variant. Scores count the first answer before program retries. Nine cases covered browser and page controls, continuation, cancellation, topic changes and volume. Five existing cases checked regressions.

| History and examples | Corrections and follow-ups | Existing cases |
|---|---:|---:|
| History after screen with execution and reply distinguished | 5/9 | 5/5 |
| Separate user and assistant messages with action results in assistant turns | 6/9 | 5/5 |
| History after screen merged into current user message | 5/9 | 5/5 |
| Separate final request plus English correction and page refresh examples | 9/9 | 5/5 |

The last variant kept recorded state with prior speech and the current request separate. Role splitting sometimes turned an instruction to proceed into typing. Example choice also mattered. A music-launch example led to a browser launch during an in-page follow-up.

The first nine cases originally marked reply-only turns without their exact questions. Later revisions added the questions and four longer-history or brightness cases. See [continuation replay](../Tests/continuation.json) and [field routing](../Tests/model-routing.json). These development scores cannot predict everyday accuracy.
