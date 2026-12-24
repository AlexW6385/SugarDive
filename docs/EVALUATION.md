# Measurements

2026-12-23, on a MacBook Air with M2 and 8 GB, macOS 27.2.1, with the usual apps open.

## Which model

Every model got the same 65 requests, which nobody had looked at while the instructions were written, on 17 screens that are written down. A grammar kept the answers in form, except for Neutrino-2, whose server has none.

| Model | Right | Median | Memory besides the weights |
|---|---|---|---|
| Qwen3 1.7B, 1.4 GB | 33 of 65 | 0.18 s | 1.0 GB |
| Qwen3.5 2B, 1.3 GB | 29 of 65 | 0.26 s | 0.4 GB |
| **Qwen3.5 4B, 2.6 GB** | **57 of 65** | 0.47 s | 0.8 GB |
| Qwen3.5 9B in 3 bits, 3.5 GB | 57 of 65 | 0.55 s | 0.7 GB |
| Neutrino-2, 4.8 GB | did not get to the first one | | 5.1 GB with the weights |

- **Qwen3.5 9B**, pressed until it fits, is no better than the 4B, for which the instructions were written. It is slower, 1.5 s against 1.0 s at the 95th percentile, and leaves 0.8 GB less for everything else.
- **Neutrino-2** starts, and answers 你好 after 46 s, the second time after 9 s. Then macOS reported critical memory pressure and the test was stopped.
- **SenseNova-Loop 9B** was not run. In 4 bits its weights are 5.8 GB, and the GPU of this Mac may use 5.3 GB. Versions in 2 bits exist, also as EXL3, but the servers for them need changes that were not tried on a Mac.
- **The model that comes with macOS** is not available on this Mac.
- TensorFold and Ollama were tried as servers as well. TensorFold only ran the 2B, no better than Ollama did. llama.cpp was as good as Ollama for the 4B and allows a grammar, which makes answers shorter.

## Rules and model together

`Scripts/check requests` puts spoken requests to everything between the words and the action, on 17 screens that are written down. 116 of them were known while the instructions for the model were written. The other 65 were not, so they say more.

| Qwen3.5 4B, 4 bits, llama.cpp | Right |
|---|---|
| new requests | 61 of 65 |
| known requests | 100 of 116 |
| in both, a title that is only roughly remembered | 15 of 15 |

34 of the 181 are plain commands and take about 6 ms. The others take 0.4 to 0.5 s at the median and 1.0 to 1.3 s at the 95th percentile, once the screen has been read. Reading a new page takes 1 to 5 s, longer while a video plays. The server uses 0.8 GB besides the 2.6 GB of weights, which stay on disk until they are needed.

## On the screen

| `Scripts/check` | What it does | Result |
|---|---|---|
| `lab` | clicks, text, menus, drag and scroll in a test window, compared with what the window reports | 30 of 30 |
| `voice` | sentences recorded with a voice of macOS, from the sound to the action in the same window | 11 of 11, 0.45 s from the last sound to the finished action at the median |
| `story` | a real site that was never seen while the instructions were written: 打开 op.gg 网站, 搜索 the name of a player, 往下滑, 打开第一局的详情看看, 点一下 one of the opponents, 回到 the first tab | 6 of 6 |

The steps of the story take 0.7 to 1.7 s from the words to the finished action. The last one takes 4 s, because the page changed and the model had to read it again.

## Through the room

`Scripts/check listen` clicks the card with the mouse and speaks with a voice of macOS through the loudspeaker into the microphone, at half the volume. In two runs 15 of 16 sentences were carried out, 0.5 to 0.6 s after the last sound at the median. For the other one the recognizer returned no words, and the card asked to say it again. After the second click nothing was heard any more, as it should be.

At a desk where somebody was typing, an earlier version took noise for speech 4 times in two minutes, and 19 times with the first rule.

Listening while nobody speaks takes 2 to 4 % of one core.

## Phrases

About 300 phrases are part of the tests. As an outside measure, the Chinese phrases of Apple's Voice Control were run once. 241 of them, for 96 commands, make sense here. 213 are understood. The other 28 are rare wordings, such as 将声音调至最低, or need a modifier key held during a click.

The older voices of macOS speak Chinese very unclearly. The recognizer writes 晚上回来 for their 往上滚, and only about half of their sentences are understood. For the rest, comparing by sound finds the right command in 25 of 44 cases and asks about it. It takes 2 of 101 everyday sentences for a command.

## Not verified

- A person speaking to the present version.
- Keys for volume, music and brightness, except mute. Screenshot, screen lock and Mission Control by voice.
- Running for days.

## Found on the way

| What happened | Why | Now |
|---|---|---|
| 打开 Chrome ended after 打开 | the transcript can stand still while a word is spoken, and 打开 is a command as well | a verb alone waits for its name |
| After opening an app nothing worked any more | it waited for an answer of the system that never came | nothing waits for the system |
| It heard nothing and did not say why | errors without words were ignored | the panel names the reason |
| The first row of the panel could not be clicked | an invisible title bar lay on top | a panel without one |
| Safari was offered twice | it is listed in two folders | each app once |
| 点删除账户 pressed 删除 | unknown words were skipped | every word has to be explained |
| Short words were missed by the real microphone only | a tap on the input delivers sound every 100 ms | an audio sink, every 11 ms |
| A double click right after a click did nothing | lists of macOS 27 count clicks themselves | the double click waits for its turn |
| A chair or the keyboard said yes | the recognizer returns 嗯 for noise, and 嗯 meant 确定 | noise opens a request less often, and 嗯 means nothing |
| 切换到 Chrome became 切换到所有 | the final transcript is worse than the last guess before it | both count |
| 关闭标签页 did nothing in Chrome with one tab | it was taken for that tab, which cannot be closed as a control | it is always the command |
| Web pages looked empty | browsers describe them only when asked | asked when a window turns out empty |
| Latin letters became pinyin | an input method was active | switched off while typing |
| Permissions were lost with each build | the signature changed | a fixed local one |
| A page could not be used while the browser asked about notifications | the small question was taken for the whole window | both are read |
| A tab or a link was "covered" | another app had laid a clear window over the screen, or the tab bar answered with an empty group | neither covers anything |
| 第一局的详情 was not on the list | a page with hundreds of links left no room for its buttons | buttons have their own share |
| The first click on the microphone froze the card for 4 s | the main thread waited for the device to open | it opens in the background |
