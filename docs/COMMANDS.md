# Voice commands

[Setup](USAGE.md) · [Tool reference](TOOLS.md) · [Coverage and gaps](CAPABILITIES.md)

Click the microphone and name one action and target. Watch the card for the result. Say “stop” or click the lower card to interrupt.

## Examples

| Task | Try saying | What matters |
|---|---|---|
| Apps | Open Safari. Switch to Chrome. Hide Safari. Quit Safari. | Name an installed or running app. |
| Windows | Minimize this window. Exit full screen. | App menus vary. Video players may have separate controls. |
| Tabs | New tab. Previous tab. Close two tabs. Reopen the last tab. | Multiple closes require a readable tab count. |
| URLs | Open example.com. Open the copied link. | The clipboard must contain a web URL. A frontmost browser can use the current tab. |
| Site search | Search for weather on this page. | A recognizable search field lets the app replace the query and submit. Otherwise focus the field, type, then press Return. |
| Pointer | Click Save on the right. Double-click Report. Right-click the folder. Hover over Share. Drag A to B. | Each target must be identifiable. |
| Unnamed controls | Show numbers. Number 16. Show grid. | Wait for the overlay. Refresh numbers after a page change. |
| Scroll | Scroll down half a page. Scroll right. Go to the top. | A scrollable area must be available. |
| Editing | Focus Search. Type hello. Select all. Copy. Paste. Undo. | Check focus. Enter passwords yourself. |
| Shortcuts | Save. Find. Print. Press Return. Press Escape. Press F. Show desktop. | The front app interprets shortcuts. Show desktop sends F11 and depends on the macOS shortcut setting. |
| Audio | Set volume to 50 percent. Quieter. Mute. Unmute. | Targets the default output. |
| Display | Set brightness to zero. Set brightness to 100 percent. Brighter. | Absolute values require a supported built-in main display. |
| Media | Play. Pause. Next track. | The active session may belong to another player. |
| Sliders | Set progress to 50 percent. Jump to 1:30. | Seeking needs an identifiable slider and duration. |
| Questions | Which buttons can you see? What is 35 divided by 7? | Screen summaries can omit controls. |
| Navigation | Find the installation guide in the help center. Pause navigation. Resume. | Navigation takes one step at a time, up to eight. |

## How actions reach the Mac

Accessibility supplies window controls, roles, positions, focus and menus. Optional OCR can add text. A label alone does not establish that the control is clickable. The executor checks the target again before using Accessibility or Core Graphics. Scroll events need the correct container. Text and shortcuts depend on focus, the input source and app menus.

NSWorkspace and NSRunningApplication manage apps. The system or browser address bar opens URLs. The clipboard command uses NSPasteboard for a web link. There is no general browser automation or arbitrary script interface.

**Absolute volume** writes an integer from 0 to 100 through Core Audio and checks the default output within 0.5 percentage points. Some external devices block software volume changes. A player may have a separate level. **Relative volume** sends media keys whose increments do not guarantee a final percentage. Absolute brightness uses the private DisplayServices framework, which can change across macOS versions.

When a request fails, check whether a tool exists, whether the target or device is available, which tool the model selected, and whether a confirmation or safety check stopped the action. See [action types](../Sources/Core/Types.swift), [grammar](../Sources/Core/Mind.swift), [device control](../Sources/Mac/Hands.swift) and [window access](../Sources/Mac/Desktop.swift).

## Context

Each pause submits a turn. The model sees the preceding five complete transcripts with available actions, observations, replies and interruptions. The current request comes last. For example, “The one with a score of 13 to 5” can clarify “Open the second match”. Password entry clears conversation context.

## Reading the timeline

In debug mode, click the log button. Newest requests appear first. Search includes collapsed content.

- **Pause** shows the time since the last transcript change and transcript. A local command may need no model call.
- **Full model input** shows the actual prompt for one numbered call. A retry or next step gets its own number. **Output constraints** shows the grammar passed separately. **Inference and cache** shows timing, previously processed input tokens, new input and generated tokens. A matching prefix can come from a preload or a previous request.
- **Details** includes speech onset, context, plan, execution and observations. A checkmark indicates dispatch. A window response alone does not establish task success.
- **Preload** groups consecutive screen and prompt changes. Listening prepares the model and base prompt. Screen preloading starts with speech and remains active for 20 seconds after the last speech activity. Expand a job to see its baseline, removed and added lines, full text and timing. Late completions remain with their original jobs.
