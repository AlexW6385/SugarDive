# Desktop capabilities and gaps

[Commands and arguments](TOOLS.md) · [Examples](COMMANDS.md) · [Replay tests](TESTING.md)

An action needs a model command, an executor for the current app or device, and a way to observe the outcome when possible. For example, a brightness key can increase brightness. Setting 50% required adding a separate command and display interface.

## Current commands

The [reference](TOOLS.md) lists all 18 actions, two replies, two navigation commands and 36 named keys. The app handles confirmations, numbers, grid selection, cancellation and stop. Shortcuts and visible controls depend on the active app.

## Coverage by task

| Task | Direct support | Via shortcuts or controls | Missing dedicated capabilities |
|---|---|---|---|
| Apps | Launch, switch, hide, quit by name | Previous app, settings | Process queries, choosing a window, handling hung apps |
| Windows | Locate visible buttons | New, close, minimize, full screen, switch, desktop | List by title, restore, move, resize, tile, move across displays |
| Browser tabs | Count checks during repeated closes | New, reopen, cycle, close, select visible tabs | List across windows, match URL, deduplicate, pin, verify destination |
| Web | URLs, copied links, site and web search | Back, forward, refresh, find, zoom, bookmarks, history, downloads | Read URL, wait for results, verify downloads |
| Screen | Accessibility, focus, menus, limited OCR, numbers, grid | Locate controls, explain visible text | Full documents, offscreen content, general vision, cross-window comparison |
| Pointer | Click, double-click, right-click, hover, drag between targets | Menus and file dragging | Hold, modified click, precise distance, multi-select, gestures |
| Scrolling | Four directions, ends, proportions, sliders, limited seeking | Paging and chapter selection | Scroll a chosen container to text or exact pixels |
| Keyboard | Keys, repetition, shortcuts, F1–F12, both delete keys | Save, print, undo, redo, move cursor | Holds, independent modifier events, layout handling |
| Forms | Focus, insert, select fields, replace search queries | Select, cut, copy, paste, clear | General overwrite, readback, range replacement, bulk fill |
| Clipboard | Validate and open one link | Copy, paste, paste plain text | Controlled text, image and file access, restoration |
| Files | Double-click or drag visible items | Create, rename, copy, trash, undo, preview, open paths | Path lookup, batch jobs, conflicts, previews and result checks |
| Audio | Default volume, relative steps, mute and unmute | Device selection in Settings | Device queries, headphones, microphone gain and mute, per-app volume |
| Display | Brightness keys and supported internal brightness | Settings and dark mode | External displays, resolution, arrangement, refresh rate, Night Shift |
| Media | Play, pause, previous, next, some sliders | Speed, captions, mute, picture in picture, full screen | Player selection, metadata, state, consistent seeking |
| Capture | Text recognition for targeting | Screenshot and recording shortcuts | Save a chosen region, return files, check recording state |
| Network and devices | Open Settings | Wi-Fi, Bluetooth, Focus in Control Center | Query or change networks, connect devices, read battery status |
| Session and power | Stop task or listening | Lock and sleep | Confirmable logout, restart and shutdown |
| Conversation | Arithmetic, five recent turns, follow-ups, interruption, limited navigation | Combine visible actions | Conditional waits, long task recovery, reversible batches, persistent task memory |

## Suggested priorities

1. Read current window, tab, field, volume, brightness and playback state on demand.
2. Separate insertion, clearing, replacement and submission. Check focus before overwriting.
3. Offer window and tab lists with short identifiers. Distinguish page tabs from browser tabs.
4. Wait for a title, control or file with a timeout. Report progress before trying another submission.
5. Start file, clipboard and device support with read-only queries and single targets. Require explicit targets and confirmation for destructive batches.

## What checks establish

Before dispatch, check permissions, password entry, window and target changes. After dispatch, compare volume or brightness within 0.5 percentage points. Check app activation, hiding or exit, some switch states and slider positions, and the tab count after each close.

A window event alone cannot prove the right URL opened, a form submitted or a file saved. The timeline shows dispatched actions, failures and interruptions. Expand **Details** for observations.

## Adding a tool

Check [definitions](../Sources/Core/Tools.swift), [prompt and grammar](../Sources/Core/Mind.swift), [mapping](../Sources/Core/Finder.swift), [validation](../Sources/Core/Types.swift), [execution](../Sources/Mac/Hands.swift) and [history](../Sources/Core/Flow.swift). Add positive and negative tests, model replay, regression coverage and documentation. Keep the grammar complete and add prompt hints where relevant.
