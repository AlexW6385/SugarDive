# Using SugarDive

[Commands](COMMANDS.md) · [Home](../README.md) · [Design](../DESIGN.md)

## Getting started

Click the microphone on the floating card. Gray means paused and red means listening. The top line shows the transcript. The bottom line shows what SugarDive is doing. Click the bottom line to stop a task, drag the card to move it, or right-click to quit.

Speak Chinese, English or a mixture of both. Try “Open Safari”, “Click Share”, “The one on the left”, or “Scroll down half a page”. Say “show numbers” to select an unnamed control by number. Say “show grid” to narrow down a location.

### Follow-ups and corrections

Speak again to interrupt. Each pause submits a separate request. The model can refer to the previous five complete transcripts, including interruptions, actions and replies. It can still misinterpret a correction. Check the card before continuing.

For a longer task, try “Find the installation guide in the help center”. Navigation takes up to eight steps. Say “pause navigation” to pause and “resume” to continue. If a step produces no observable response, check the window before trying again.

### Confirmations and limits

- Check the target before saying “confirm”. Say “cancel” to decline. SugarDive asks before recognized delete, payment, overwrite, send, submit and confirmation controls. Ordinary Return and window closing can run immediately.
- An unfamiliar homepage may require confirmation. SugarDive stops if the site conflicts with the request or the model adds an unsupported path or query. Try spelling out the full URL.
- When closing several tabs, SugarDive checks the count in the same window after each close. It stops if the count becomes unreadable. Quitting an app sends a quit request directly.
- “Search for moonlight” replaces an existing query and submits it. “Type moonlight” inserts text at the cursor.
- “Set brightness to 50 percent” requires a supported built-in main display. “Brighter” uses a brightness key. Absolute volume requires a writable default output.
- SugarDive cannot identify who is speaking. Pause listening during conversations and video playback.

## Permissions

| Permission | Purpose |
|---|---|
| Accessibility | Read controls, click and type |
| Microphone | Recognize speech locally |
| Input Monitoring (optional) | Stop when you take over the keyboard or mouse |
| Screen Recording (optional) | Recognize text without accessibility labels |

## Build from source

```sh
xcode-select --install     # Skip if the command line tools are installed
Scripts/signing-setup      # Optional stable signature across local builds
Scripts/setup              # Download models, build and launch
```

Remove `~/Library/Application Support/SugarDive/model/` to delete downloaded models. For practice, open `Lab.app`. Its buttons and switches simulate desktop controls. See [Testing](TESTING.md) for tests and log locations.
