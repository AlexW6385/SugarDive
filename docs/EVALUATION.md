# Measurements

2026-12-23. A MacBook Air with M2 and 8 GB, macOS 27.2.1, and the macOS 26 test machine of GitHub. `Scripts/check` repeats everything here except the last two tables. Its target in most checks is Lab.app, which writes what happened to it into a status line, so a click counts only when the right thing received it.

## On the Mac

| Check | Result |
|---|---|
| Test window: click, type, menus, double and right click, drag, scroll, drawn text, two steps | 31 of 31, four runs in a row |
| Calculator: 点7, 点3, 点5, 点加, 点4, 点等于 | 739 |
| System Settings and Font Book: say each unique name, find the same control | 22 of 22, 35 of 35 |
| 30 sentences, read by a voice of macOS | 30 understood, 25 of them word for word |
| 21 sentences as one conversation, from sound to action | 21 handled correctly |

On the test machine the same checks pass, and so do TextEdit with a pinyin input method active (20 steps) and a test page in Chrome, Firefox and Safari (12 of 12 each).

## Time

| From | To | Median |
|---|---|---|
| last sound | target highlighted | 0.25 s |
| last sound | action finished, when nothing has to be asked | 0.31 s |
| last sound | text to type shown | 0.95 s |
| typed phrase | target found | 40 ms |
| | the same, text the app draws itself | 1.6 to 1.9 s |

Of the 0.25 s, 0.16 s is the pause that shows that the phrase is over, and about 0.06 s is recognition. It uses 46 MB of memory.

## Phrases

About 300 phrases are part of the tests. As an outside measure, the Chinese phrases of Apple's Voice Control were run once. 241 of them, for 96 commands, make sense here. 213 are understood. The other 28 are rare wordings, such as 将声音调至最低, or need a modifier key held during a click.

Three more voices of macOS speak Chinese very unclearly. Only 12 to 16 of their 30 sentences are understood directly. For the rest, comparing by sound finds the right command in 25 of 44 cases and asks about it. It takes 2 of 101 everyday sentences for a command.

## Not verified

- Answering with Return on macOS 27. Escape works there in the same way, and both work on the test machine.
- A person speaking into the microphone. It delivers sound as expected, but all sentences so far came from files.
- Holding the right Option key, and the name 「小糖」.
- Chinese names through the offline translation. It is not installed on either machine.
- Volume, screenshot, screen lock and Mission Control by voice.
- Changing the microphone while listening, and running for days.
- The newer speech engine of macOS 26. Its Chinese model would have to be downloaded first.

## Found on the way

| What happened | Why | Now |
|---|---|---|
| 点删除账户 pressed 删除 | unknown words were skipped | every word has to be explained |
| Short words were missed by the real microphone only | a tap on the input delivers sound every 100 ms | an audio sink, every 11 ms |
| A double click right after a click did nothing | lists of macOS 27 count clicks themselves | the double click waits for its turn |
| Return cancelled instead of confirming | it went to the front app | Return and Escape belong to SugarDive while it asks |
| Web pages looked empty | browsers describe them only when asked | asked when a window turns out empty |
| Latin letters became pinyin | an input method was active | switched off while typing |
| Permissions were lost with each build | the signature changed | a fixed local one |
