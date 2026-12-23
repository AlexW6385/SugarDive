# Measurements

2026-12-23. A MacBook Air with M2 and 8 GB, macOS 27.2.1, and the macOS 26 test machine of GitHub. `Scripts/check` repeats everything here except the tables with other voices and phrases. Its target in most checks is Lab.app, which writes what happened to it into a status line, so a click counts only when the right thing received it.

## On the Mac

| Check | Result |
|---|---|
| Panel: each control with the mouse, the text field, holding the right Option key | 11 of 11 |
| Test window: click, type, menus, double and right click, drag, scroll, drawn text, two steps, Return | 32 of 32 |
| Calculator: 点7, 点3, 点5, 点加, 点4, 点等于 | 739 |
| Switching between Calculator, Chrome, Safari and the test window | 30 of 30, mostly in 0.17 s |
| System Settings and Font Book: say each unique name, find the same control | 22 of 22, 35 of 35 |
| 24 sentences as one conversation, from recorded sound to action | 24 |
| The same, thirty times softer | 24 |
| 打开计算器, 打开 Chrome, 切回去 and so on, from recorded sound | 6 of 6 |
| The conversation ten times, 13 minutes | the same every time, no slower at the end, 46 MB as at the start |

On the test machine the same checks pass, and so do TextEdit with a pinyin input method active (20 steps) and a test page in Chrome, Firefox and Safari (12 of 12 each).

## Through the microphone

On the test machine a virtual cable leads from the loudspeaker to the microphone. The mouse clicks the button of the panel, a voice of macOS speaks, and everything else is as for a person.

| | Understood and done |
|---|---|
| normal or slow | 44 of 44 |
| very fast, 300 words a minute | 20 of 22 |
| thirty times softer | 22 of 22 |
| with a fan in the room | 22 of 22 |
| with a loud one, about 10 dB below the voice | 15 of 16 |
| a web page in Chrome, with tabs, reload and zoom | 27 of 27 |
| opening, switching and quitting apps by name | 16 of 17 |

Holding the key, the name 「小糖」, turning the microphone on and off quickly, changing it while listening, three phrases in a row and a phrase after 45 seconds of silence all work. The app that failed was 切换到 Chrome, where the recognizer wrote 切换到所有.

`Scripts/check listen` repeats the main part of this. The free minutes of the test machine ran out during these trials, so the last changes, such as going on with 然后 after a pause or understanding 打开 Chrome 搜索天气, were only checked on the Mac and with recorded sound.

## Time

| From | To | Median |
|---|---|---|
| last sound | target highlighted | 0.25 s |
| last sound | action finished, when nothing has to be asked | 0.32 s |
| last sound | text to type shown | 0.95 s |
| typed phrase | target found | 40 ms |
| | the same, text the app draws itself | 1.6 to 1.9 s |
| right Option key pressed | microphone open | 0.12 s |

Of the 0.25 s, 0.16 s is the pause that shows that the phrase is over, and about 0.06 s is recognition. Listening while nobody speaks takes 3 % of one core. It uses 46 MB of memory.

## Phrases

About 300 phrases are part of the tests. As an outside measure, the Chinese phrases of Apple's Voice Control were run once. 241 of them, for 96 commands, make sense here. 213 are understood. The other 28 are rare wordings, such as 将声音调至最低, or need a modifier key held during a click.

The older voices of macOS speak Chinese very unclearly. The recognizer writes 晚上回来 for their 往上滚, and only about half of their sentences are understood. For the rest, comparing by sound finds the right command in 25 of 44 cases and asks about it. It takes 2 of 101 everyday sentences for a command.

## Not verified

- A person speaking. All sentences so far were read by voices of macOS.
- Chinese names through the offline translation. It is not installed on either machine. The button for it opens the question of the system, but nothing was downloaded.
- Keys for volume, music and brightness, except mute. Screenshot, screen lock and Mission Control by voice.
- Escape on macOS 27. Return works there, and both work on the test machine.
- Running for days.

## Found on the way

| What happened | Why | Now |
|---|---|---|
| 打开 Chrome ended after 打开 | the transcript can stand still while a word is spoken, and 打开 is a command as well | a verb alone waits for its name |
| After opening an app nothing worked any more | it waited for an answer of the system that never came | nothing waits for the system |
| It heard nothing and did not say why | errors without words were ignored | the panel names the reason |
| The first row of the panel could not be clicked | an invisible title bar lay on top | a panel without one |
| Safari was offered twice | it is listed in two folders | each app once |
| The translation could not be downloaded | the button never appeared | it does |
| 点删除账户 pressed 删除 | unknown words were skipped | every word has to be explained |
| Short words were missed by the real microphone only | a tap on the input delivers sound every 100 ms | an audio sink, every 11 ms |
| A double click right after a click did nothing | lists of macOS 27 count clicks themselves | the double click waits for its turn |
| Return cancelled instead of confirming | it went to the front app | Return and Escape belong to SugarDive while it asks |
| Web pages looked empty | browsers describe them only when asked | asked when a window turns out empty |
| Latin letters became pinyin | an input method was active | switched off while typing |
| Permissions were lost with each build | the signature changed | a fixed local one |
