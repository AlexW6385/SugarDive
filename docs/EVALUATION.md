# Measurements

2026-12-23, on a MacBook Air with M2 and 8 GB, macOS 27.2.1. `Scripts/check` repeats everything here except the older voices and the phrases of Voice Control. Its target in most checks is Lab.app, which writes what happened to it into a status line, so a click counts only when the right thing received it.

| Check | Result |
|---|---|
| Panel: each control with the mouse, the text field, holding the right Option key | 11 of 11 |
| Test window: click, type, menus, double and right click, drag, scroll, drawn text, two steps, Return | 32 of 32 |
| Calculator: 点7, 点3, 点5, 点加, 点4, 点等于 | 739 |
| Opening and switching between Calculator, Chrome, Safari and the test window, the mute key | all, mostly in 0.17 s |
| TextEdit: windows, typing Chinese and English, undo, also with the iFlytek and the WeType input method on, which still work afterwards | all |
| A test page in Chrome and in Safari, then closing its tab | 13 of 13 each |
| System Settings and Font Book: say each unique name, find the same control | 22 of 22, 36 of 36 |
| 24 sentences as one conversation, from recorded sound to action | 24 |
| The same, thirty times softer | 22 |
| 打开计算器, 打开 Chrome, 切回去 and so on, from recorded sound | 5 of 6, one 切换到 Chrome went to Calculator |

## The model

`Scripts/check requests` puts spoken requests to everything between the words and the action, on 17 screens that are written down. 116 of them were known while the instructions for the model were written. The other 65 were not, so they say more.

| Qwen3.5 4B, 4 bits, llama.cpp | Right |
|---|---|
| new requests | 61 of 65 |
| known requests | 101 of 116 |
| of these, a title that is only roughly remembered | 15 of 15 |

34 of the 181 are plain commands and take about 6 ms. The others take 0.43 s at the median and 1.0 s at the 95th percentile, once the screen has been read. Reading a new page takes 1 to 5 s, longer while a video plays. The server uses 0.8 GB besides the 2.6 GB of weights, which stay on disk until they are needed.

## Through the room

`Scripts/check listen` speaks with a voice of macOS through the loudspeaker into the microphone, at half the volume. The mouse clicks the button of the panel, and everything else is as for a person: sentences for the test window, opening, switching and quitting apps, holding the key, and the name 「小糖」.

| Version | Right |
|---|---|
| the first one that was tried this way | 35 of 41 |
| after the changes for noise and lost syllables | 36 of 42 |
| after those for the names of apps, twice | 38 of 42 |
| the present one | 12 of 12, then somebody needed the Mac |

What went wrong at last was a very soft sentence without any words, 回去 for 切回去, and pro for Chrome. The present version asks about the second, and takes pro for Chrome when no other open app comes close.

At a desk where somebody was typing, noise opened a request 19 times in two minutes with the old rule. The same sound does so 4 times with the new one.

## Time

| From | To | Median |
|---|---|---|
| last sound | target highlighted | 0.25 s |
| last sound | action finished, when nothing has to be asked | 0.32 s |
| last sound | text to type shown | 0.95 s |
| typed phrase | target found | 40 ms |
| | the same, text the app draws itself | 1.6 to 1.9 s |
| right Option key pressed | microphone open | 0.12 s |

Of the 0.25 s, 0.16 s is the pause that shows that the phrase is over, and about 0.06 s is recognition. Listening while nobody speaks takes 2 to 4 % of one core. It uses 46 MB of memory, also after 13 minutes without a break.

## Phrases

About 300 phrases are part of the tests. As an outside measure, the Chinese phrases of Apple's Voice Control were run once. 241 of them, for 96 commands, make sense here. 213 are understood. The other 28 are rare wordings, such as 将声音调至最低, or need a modifier key held during a click.

The older voices of macOS speak Chinese very unclearly. The recognizer writes 晚上回来 for their 往上滚, and only about half of their sentences are understood. For the rest, comparing by sound finds the right command in 25 of 44 cases and asks about it. It takes 2 of 101 everyday sentences for a command.

## Not verified

- A person speaking. All sentences so far were read by voices of macOS.
- Chinese names through the offline translation. The button for it opens the question of the system, but nothing was downloaded.
- Keys for volume, music and brightness, except mute. Screenshot, screen lock and Mission Control by voice.
- Escape on macOS 27. It is also the emergency stop of the program that ran the checks. Return works.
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
| A chair or the keyboard said yes | the recognizer returns 嗯 for noise, and 嗯 meant 确定 | noise opens a request less often, and 嗯 means nothing |
| 切换到 Chrome became 切换到所有 | the final transcript is worse than the last guess before it | both count |
| 关闭标签页 did nothing in Chrome with one tab | it was taken for that tab, which cannot be closed as a control | it is always the command |
| Return cancelled instead of confirming | it went to the front app | Return and Escape belong to SugarDive while it asks |
| Web pages looked empty | browsers describe them only when asked | asked when a window turns out empty |
| Latin letters became pinyin | an input method was active | switched off while typing |
| Permissions were lost with each build | the signature changed | a fixed local one |
