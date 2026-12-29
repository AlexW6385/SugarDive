# How SugarDive chooses an action

A model comparison needs three separate records. Keep the input the model received, its raw choice, and the action macOS actually received.

```mermaid
flowchart LR
  A[Speech transcript] -->|Pause| B[Current request]
  C[Window and focus] --> D[Model input]
  E[Conversation and action history] --> D
  B --> D
  F[Tool definitions] --> D
  D --> G[Model]
  G -->|Raw output| H[Parse and check]
  F --> H
  H -->|Valid action| I[macOS]
  I -->|Observed result| E
  H -->|Reply, no action or failure| J[Return and log]
```

## Tool selection

**System tools** load with the fixed prompt. App control, keys, volume, brightness and scrolling have consistent arguments across windows. The current window still determines which area scrolls.

**Page tools** depend on a window snapshot. The model sees labels and relative positions. The executor keeps accessibility references and coordinates. When there are multiple fields, the prompt and decoding grammar use identifiers from the same snapshot.

One model call can select either group, answer a question or do nothing. Navigation offers a narrower set of actions. A screen update can reuse the fixed prefix.

## From speech to execution

Consider “Type loading in the search box” with one field visible.

1. **Observe.** Read the front app, controls, positions and focus. Screen changes can trigger preloading from the start of speech until 20 seconds after the last voice activity. A pause submits the request. Preloading alone authorizes no action.
2. **Assemble input.** Include tools, the screen summary, recent transcripts, results and attempted steps. Put the current request last. The summary can omit controls or shorten long labels. Inspect **Full model input** in the timeline.
3. **Choose.** The model might return `type loading` or `search loading`. Only the latter submits. The word “search” in a field name does not change the selected tool.
4. **Execute.** Parse arguments, resolve targets, check permissions and request confirmation where needed. A `none` response, invalid output or inference failure does not trigger a substitute action from the rule engine.
5. **Observe again.** Record the action and available feedback. A reply alone has a separate history entry. A false completion claim can trigger a retry if no action ran and the request was actionable. With `more` the next call sees an updated screen. A window response alone cannot prove task completion.

The app handles stop, cancellation, confirmation, numbers, grid selection, password fields and step limits. A question may trigger extra screen reading. The model chooses whether to act and in which direction. Checks can miss a mistaken interpretation.

## Extension points

| Change | Code | How to check |
|---|---|---|
| Input | [Scene and Prompt](../Sources/Core/Mind.swift), [SpeechWindow](../Sources/Core/Talk.swift) | Inspect wording, targets, focus and history |
| Inference | [Mind](../Sources/Core/Mind.swift), [Engine](../Sources/Inference/Engine.swift), [Session](../Sources/App/Session.swift) | Compare raw choices, latency and failures on identical snapshots |
| Tools | [ToolSpec](../Sources/Core/Tools.swift), [Finder](../Sources/Core/Finder.swift) | Check names, arguments, action mapping, execution and observations |
| Execution | [Flow](../Sources/Core/Flow.swift), [Mac](../Sources/Mac) | Compare output, plan, action and window response |

## Comparing models

The current implementation uses local llama.cpp and a specific chat template. Changing models requires adapting weights, template, context length, grammar and caching. Upgrading hardware alone leaves the model unchanged.

[Routing](../Tests/model-routing.json) and [conversation replay](../Tests/voice-replay.json) run the local model on simulated windows without desktop actions. Follow [Testing](TESTING.md), keep tools and inputs constant, and retain failures. Separate transcription errors, missing controls, incorrect choices and execution failures. A rule tailored to one failed prompt can distort a comparison.
