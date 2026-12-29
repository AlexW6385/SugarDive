# Model command reference

[Capabilities](CAPABILITIES.md) · [Spoken examples](COMMANDS.md) · [Prompt experiments](PROMPT-STUDY.md)

Standard mode offers 18 actions and two reply options. Navigation adds two exclusive commands. Each call selects one command. Expand **Full model input → Output constraints** to see the actual decoding grammar for a call.

## Ten system actions

| Example | Effect | Conditions |
|---|---|---|
| `open Safari` | Launch or switch apps | Use an indexed app name. Paths are unsupported. |
| `quit Safari` | Request termination | The app may ask to save. |
| `hide Safari` | Hide an app | The app must be identifiable. |
| `go example.com` | Open a URL | Checked against the request. May require confirmation. |
| `clipboard open` | Open a copied web link | Only `open` is valid. The clipboard must contain a verifiable URL. Other clipboard contents remain unavailable. |
| `calc (35+7)/2` | Local arithmetic with decimals, percentages and parentheses | Up to 80 normalized characters. A recognized calculator may receive the expression directly. |
| `key cmd+w x2` | Key, shortcut or media key | Grammar allows x1 through x99. Plans allow at most 60 repeats. Closing has additional checks. |
| `volume 50` | Set default output volume | Integer 0–100 without a percent sign. Requires writable output. No per-app control. |
| `brightness 50` | Set screen brightness | Integer 0–100. Requires a built-in main display supporting DisplayServices. Reads the value back. |
| `scroll down 50%` | Scroll up, down, left or right | Defaults to 85%. Accepts 1–99%. Use `top` or `bottom` without a percentage to jump. The app chooses a container. |

### All 36 named keys

| Group | Names |
|---|---|
| Editing | `return space tab escape delete forwarddelete` |
| Function | `f1 f2 f3 f4 f5 f6 f7 f8 f9 f10 f11 f12` |
| Movement | `left right up down pageup pagedown home end` |
| Audio | `volumeup volumedown mute unmute` |
| Display | `brightnessup brightnessdown` |
| Playback | `play pause next previous` |

Combine `cmd+`, `ctrl+`, `option+` and `shift+` with named keys, letters a–z, digits 0–9, backslash or <code>= , . / ; ' - [ ] &#96;</code>. Use `key f` to press F and `type f` to insert text. Letters, digits and the listed punctuation also work without modifiers. Function keys and forward delete are always available in standard mode. Relevant requests also get reminders in the prompt. The front app interprets shortcuts such as `key cmd+r` and `key ctrl+cmd+f`. Media keys target the active playback session.

## Eight page actions

| Example | Effect and limits |
|---|---|
| `click Search` | Click a control or focus a field. |
| `double Report.pdf` | Double-click. The app decides what opens. |
| `right Documents` | Right-click, usually to open a context menu. |
| `hover Share` | Move the pointer without clicking. |
| `drag Draft → Archive` | Use distinct targets separated by a spaced arrow. |
| `slide Progress → 50%` | Set 0–100% or seek to `1:30`. Seconds require two digits below 60. Seeking depends on duration and may use approximate arrow presses. |
| `type @1 See you tomorrow` | Insert text without submitting. Password fields are excluded. |
| `search @2 cherry blossoms` | Focus the field, replace the query and submit. Without a specified field the browser may handle the search. |

With multiple fields, `type` and `search` require a current field ID. With zero or one field, omit it as in `type hello`. Verify focus if a field cannot be located.

Use a listed target name without its position hint. A fallback `?description` can request matching or OCR. It allows 1–16 characters excluding digits, newlines and `→ : ? ( ) %`. The model receives no screen pixels or arbitrary coordinate tool. The executor uses accessibility actions or mouse events. Menus and shortcuts can extend coverage. There is no general shell, filesystem or browser DOM tool.

## Replies and navigation

| Output | When to use it |
|---|---|
| `say Which device?` | Answer or clarify. Explicit read-only tests allow only `say` with 1–145 non-newline characters. Ordinary questions can also lead to actions. |
| `none` | Take no action. No arguments. |
| `done Installation Guide` | Navigation only. Quote evidence of arrival. |
| `ask Which version?` | Navigation only. Request missing information. |

Append `more` on its own line after an action to observe and continue. Replies cannot use it. Navigation offers a subset of click, scroll up/down, open, search and go plus done and ask. Free text allows 1–100 characters. The app list has at most six matches. Navigation excludes arbitrary keys and typing.

The app handles stop, cancel, confirmation, numbers and grid selection. It checks targets, permissions, URLs, quoted text and numbers. The model can still choose the wrong direction. Compare the raw choice with the action and observations in **Details**.

[Definitions](../Sources/Core/Tools.swift) · [Grammar](../Sources/Core/Mind.swift) · [Keys and sliders](../Sources/Core/Types.swift) · [Resolution](../Sources/Core/Finder.swift) · [Execution](../Sources/Core/Flow.swift) · [Request checks](../Sources/Core/PlanChecks.swift)
