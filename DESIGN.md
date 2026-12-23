# How SugarDive works

The goal: understand the basic commands reliably, act as fast as possible, and know nothing about particular apps.

## The idea

What people ask for is a small closed set: press, scroll, type, drag, hit a key, open an app. The words for these are grammar and can be written down ([Words.swift](Sources/Core/Words.swift)). What they ask it *of* is open. Names of things are never written down here. They come from the Mac at that moment.

A phrase is understood only when every word is explained, either as grammar or as part of a name that exists. 「点删除账户」 therefore never presses 删除: with no 删除账户 on screen, nothing happens.

## From sound to action

| Step | Where |
|---|---|
| Notice speech, recognize it on the device, notice the pause | [Microphone](Sources/Audio/Microphone.swift) |
| Decide when the phrase is over, keep the conversation, ask, confirm, go on | [Flow](Sources/Core/Flow.swift) |
| List every way to read the phrase | [Reader](Sources/Core/Reader.swift) |
| Match the readings with the window, the menus and the apps | [Finder](Sources/Core/Finder.swift) |
| Compare by sound when the transcript makes no sense | [Ear](Sources/Core/Ear.swift) |
| Read the window, check the target again, act, watch what happens | [Desktop](Sources/Mac/Desktop.swift), [Hands](Sources/Mac/Hands.swift) |

`Core` contains no Mac code. The understanding and the whole conversation are tested without a screen, against a scripted desk.

## Names

Each reading gets a cost, the lowest one wins, and equal ones become a numbered choice.

1. The exact name in the window, then in the menus, then of an app.
2. The same name in the other language. Localized apps ship a table with each text in every language, and so does macOS. That gives about 21,000 pairs without writing one of them.
3. For web pages and other apps, the offline translation of macOS.
4. The same or nearly the same sound, similar wording, or a longer name that contains the words. These are guesses, and a guess is always a question.
5. Text that an app draws itself, read from a picture of the window. This is slow, so it comes last.

Commands such as 保存 or 全屏 go to the button or menu item of the front app first, so they do what that app means by them. The standard shortcut is used when the app lists none.

## Mishearing

Recognition is less sure than the screen. Names on screen and of apps are given to the recognizer in advance. Of the versions it returns, the first one that makes sense here is taken. The last guess it made while somebody was speaking counts as one more version, because it is sometimes right where the final ones are not. If none makes sense, the sounds are compared with every command and every name that could be meant right now. An exact match in sound counts, a close one is asked about.

After 切换到 only an open app can be meant. If its name was not understood, the closest one is taken, or the open ones are shown to choose from.

A room is never silent. Speech has to be clearly louder than the room for a tenth of a second, or a little louder for most of half a second, before anything is recognized. A key or the mouse is over before that, and nothing is lost by waiting, because the last 0.8 s are kept. What still gets through mostly comes back as 嗯, which therefore means nothing here. A 确定 that is much softer than the request before it came from somewhere else and does not count.

## Safety

- Every plan gets a ticket that works once. A new request, a correction or a stop voids all earlier ones, also in the middle of a drag.
- Right before acting, the target is looked up again. It must be the same control in the same place, enabled and not covered. If it moved, it is found again and the question is repeated.
- How a plan may be confirmed depends on what a mistake costs: nothing needed, a word, or a hand on the Mac. The words that mark the last group, such as delete, send and pay, are a short list in the code. A missing one only means that a voice can confirm that step.
- An action is never repeated on its own. When the window does not react, SugarDive says so, and the remaining steps are dropped.
- Nothing that hangs makes it deaf. No step waits for an answer of the system, and one that takes ten seconds is given up. Whatever keeps it from hearing is said on the panel.

## Speed

- The window is read when an app comes to the front and when somebody starts to speak, not when the phrase is over.
- A pause of 160 ms closes the recognition request, because a closed one answers much sooner. If the person goes on, the next part is added to the same phrase.
- A complete phrase ends after 0.2 s of silence, an unfinished one after 0.8 s, and text to type after 0.9 s. A verb alone is never complete, because 打开 is most likely the beginning of 打开 Chrome.
- A phrase that is certain and harmless runs without a question.

Chromium, Firefox and Electron describe their pages only when asked. SugarDive asks when a window turns out to be empty, and takes that back when it quits.

## Tried and dropped

- **A small language model** (0.8B, on this 8 GB Mac): 7 of 49 answers were right, and swap grew by 2 GB until the test was stopped. The rules do the same requests in a few milliseconds. The model that comes with macOS is not available on this Mac.
- **Sentence embeddings of macOS** for requests in other words: 新写一封信 was as close to 归档 as to 写邮件.
- **A separate speech engine** (streaming Zipformer): more setup, and 7 of 10 test sentences right where the engine of macOS now gets nearly all.
- **A table with the Chinese names of common buttons**: the tables of the apps cover more and need no care.

## Limits

- A request in other words than those on screen is not understood: 「写封信」 does not find 新邮件. 显示编号 always works.
- Text can only be typed as a whole. There are no commands for editing it by voice.
- Only the front window is operated. Other windows of the same app can be the end of a drag.
