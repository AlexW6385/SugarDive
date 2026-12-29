# Decisions

The finished thing looks simple: read the list of controls that macOS already has, turn speech into text, give both to a small local model, and let it answer with one short line. **Most of the work is not visible in it.** It went into finding out what to leave out.

This page records that part: what had to be decided, which options there were, what the measurements said, and why one was taken. What came out of it is in the [Design](../DESIGN.md).

All numbers are from one MacBook Air with M2 and 8 GB, with the usual apps open.

## What the choices have in common

1. **Local or not at all.** No API, no account, no switch to a cloud model. A limit that is always there gives a clearer product than an exception.
2. **Fast first, then as clever as that allows.** A right answer after five seconds is worth less than a click by hand.
3. **One of each.** One model for speech, one for thinking, one request at a time, one loop. Two of anything compete for 8 GB.
4. **General, not hard-coded.** No list of supported apps, no table of button names. If macOS lists it, it can be used.
5. **The program knows, the model guesses.** Whatever can be determined exactly is never asked of the model: coordinates, whether a click landed, whether something is a delete button.
6. **Correct, do not forbid.** Every rule that blocks a mistake also blocks things that were meant. A slip that is easy to recognize is put right instead.
7. **Convenience over caution.** What really matters is not done by voice anyway. Only what cannot be undone is asked about.
8. **Measure before believing.** Several choices that sounded obvious were wrong, and are marked below.

## The big ones

### See the screen as text, not as a picture

| Option | Result |
|---|---|
| **The accessibility list of macOS** | About 0.5 s for a window. Names and exact positions |
| Screenshot of the window for the 4B | 2 of 2 right, but 8.5 s each |
| Small part of the window | 2 of 2 right in 1.5 s, about 0.9 GB more memory, and somebody has to know which part |
| A vision model that stays loaded, as OpenAI's Skydive does it | Does not fit in 8 GB next to everything else |

**Chosen: the list.** It is seventeen times faster than a screenshot and does not have to guess where something is. The price: games, canvases and icons without a name cannot be used by name. Screenshots were kept as a fallback for a while and then dropped altogether, because "sometimes slow" is harder to live with than "cannot do that, say show numbers".

### Which model thinks

The same 65 requests, which nobody had looked at while the instructions were written:

| Model | Size | Right | Median | |
|---|---|---|---|---|
| Qwen3 1.7B | 1.4 GB | 33 | 0.18 s | too small |
| Qwen3.5 2B | 1.3 GB | 29 | 0.26 s | too small |
| **Qwen3.5 4B, 4-bit** | **2.6 GB** | **57** | **0.47 s** | |
| Qwen3.5 9B, 3-bit | 3.5 GB | 57 | 0.55 s | squeezed until it fits, and then no better |
| Neutrino-2 | 4.8 GB | – | first answer after 46 s | runs out of memory |
| Qwen3 4B Instruct 2507 | | 44, with rules, against 61 | 0.33 s | faster first word, but misses too much |

**Chosen: Qwen3.5 4B.** It will only be replaced by something of at most 3 GB that gets 60 of these 65 *and* does better on real requests.

### Local, or an API for the hard cases

| Option | For | Against |
|---|---|---|
| **Local only** | Private, free, works offline | Long, open tasks stay out of reach |
| Switch by hand to a cloud model | Strong when needed | Costs money, and window contents leave the Mac |
| Switch automatically when stuck | Comfortable | Nobody knows when the screen is sent away |

**Chosen: local only.** A switch was planned at first. It was removed because it would have turned one product into two half ones.

### Hearing two languages

This took the most attempts. A recognizer of macOS knows one language, and the person says things like a Chinese request with an English button name.

| Attempt | What happened |
|---|---|
| Apple, Chinese only | English names come out as Chinese syllables, such as a phonetic rendering of Share |
| SenseVoice Small | 9 of 10 on old samples, but only after the sentence is over, and it takes no hints |
| Whisper tiny | 6 of 10, and up to 2.6 s |
| Apple twice, take the surer one | 15 of 20 transcripts led to the right step |
| Apple twice, give both to the model at once | 13 of 20. More information, worse answers |
| Apple twice, let the model join both into one sentence first | 18 of 20, but one more second and a second user of the graphics chip |
| Apple with a switch between languages | No mixing, and the switch itself has to be understood |
| X-ASR 160 ms | Smoothest subtitles, slower at the end of a sentence, 24 of 30 without hints |
| **X-ASR 480 ms** | **One small model, both languages, while speaking** |

The deciding test was 30 sentences in the voice of the person who uses it:

| | X-ASR 480 ms | Apple, told the right language each time |
|---|---|---|
| Chinese, 10 | 10 | 9 |
| English, 10 | 9 | 8 |
| Mixed, 10 | 10 | 5 |
| First word after | 0.84 s | about 0.7 s |
| Whole sentence after the pause | 0.09 s | 0.05 s |

**Chosen: X-ASR.** The second model pass, its instructions and its place in the memory of the server all disappeared with it. An earlier trial had rejected this very model, in its fastest and least exact version.

## The seventeen

✅ built · 🔶 partly built · ⬜ decided, not built yet

| | Question | Decision | |
|---|---|---|---|
| 1 | Do short commands need the model? | Everything goes through the model, rules only correct it | 🔶 |
| 2 | Somebody speaks again meanwhile | Throw the result away, keep the words | ✅ |
| 3 | How long is a pause? | Think at 0.4 s, act at about 1 s | 🔶 |
| 4 | Two languages | X-ASR | ✅ |
| 5 | How much is remembered? | The last two requests with marks of what was done, for words that point back | ✅ |
| 6 | How many controls does the model see? | 70 that never depend on the words, read ahead | 🔶 |
| 7 | Two requests for one model | There is no second kind of request any more | ✅ |
| 8 | The model does something odd | Do not block, correct | 🔶 |
| 9 | Found but not clickable | Mouse, then the app's own press, then menu or shortcut | 🔶 |
| 10 | Several steps | The same single step again, with `more` | ✅ |
| 11 | Icons without a name | Numbers on the screen, no screenshots | ✅ |
| 12 | What needs confirmation? | Deleting and paying | ✅ |
| 13 | Is it getting better? | Real requests and real recordings, always the same | ✅ |
| 14 | When is the model in memory? | While listening, and ten minutes more | ✅ |
| 15 | Cloud | Never | ✅ |
| 16 | When to change the model | Three conditions, see above | ✅ |
| 17 | How much to tell the model | A page, a made-up shop and 27 examples | ✅ |

### 1. Do short commands need the model?

| Option | For | Against |
|---|---|---|
| **Everything through the model** | Every sentence is understood in context | Slower, if the list is not read ahead |
| Only short, complete commands directly | 0.1 s | Somebody has to define "short" |
| Whatever the rules understand directly | Nothing to do | See below |
| Act first, let the model check afterwards | Fast | A click cannot be taken back |

Rules see words, not meaning. “Type the words got it” typed “the words got it”. a repeated search verb became part of the query for hot pot in Toronto. Since a pause has to be waited for anyway, the model can think during it, and the speed of rules buys nothing.

*Built so far:* what to type and what to look up is always cut out by the model. Commands in which every word is explained, such as “scroll down”, still run directly until the model is shown to be as reliable on them.

### 2. Somebody speaks again

Queueing the sentences would first do the wrong thing and then the right one. Asking the model whether the new words belong to the old ones costs a second and a chance to be wrong. **Speaking simply wins:** the unfinished answer is dropped, the words stay and go in front of the next ones. A noise without words changes nothing.

### 3. How long is a pause?

A fixed time cuts long sentences in two, or makes short ones wait. Holding a key is exact but takes a hand. Letting the model judge every pause costs up to a second. The way out was to make a cut harmless: the text is not divided into sentences at all. Half a sentence stays in front of the next words for eight seconds, and `none` means "nothing to do yet". It was first called `wait`, which made the model think it had to do something later.

### 5. What is remembered

Five actions, four answers and two rules for forgetting them used to live in different places, and failures were not remembered at all, so “why didn’t that work?” had no answer. Now there is one line of text:

> Open Maps and search for hospitals [executed open Maps, screen changed]

The idea of writing the mark *into* what was said, at the place where it happened, replaced a history section, a goal and a list of remaining steps.

The plan was to always keep the last hundred characters. On the real screen that meant seven finished requests in front of every new one, and the model lost sight of it: “search for weather” only clicked the search field, and “click Delete Account”, where there was no such button, closed the window. Now there are at most two, and only for words such as “again”, “no” or “that one”. Closing something also has to be said.

### 6. How many controls

More controls miss less and take longer. The real cost was hidden: the list that was read ahead had no place marks, the one that was asked had them, so the two never matched and the model read the whole window again, 1.8 s for every request. **What depends on the words cannot be read before they are spoken.** So the list no longer depends on them. Controls that are mentioned but had no room come after it.

Measured on 72 requests: from 2.0 s to 0.43 s with exactly the same answers.

*Not built yet:* a second part with up to 300 controls that is read in the background, and an order by importance.

### 8. The model does something odd

Of eight sentences that word checks had stopped in the logs, at least five were meant. A corrected search request was refused because the check did not find “search” where it expected it. Offering fewer actions has the same problem, asking again costs two seconds. So the program puts right what it can recognize and otherwise does what was answered.

*Not built yet:* the check before typing is still there, though wider, because 4 of 13 sentences that were not meant for the computer still end up as text. It goes when `none` catches them.

### 10. Several steps

| Option | For | Against |
|---|---|---|
| **One step, look again, next step** | Copes with whatever appears | Reads the window each time |
| Write a plan first | Asks once | Nobody knows a page that is not open yet |
| Write down two to four goals first | Does not get lost | One second more, and a 4B plans poorly |

The first version let the model write the rest of the sentence (`then search for hospitals`). It lost words and repeated steps. Now it only says that something is left: `more`. In a comparison on 72 real requests the old way got 48, the new one 49. **That is no improvement worth claiming.** It was taken because it is one mechanism instead of three.

### 12. What needs confirmation

Asking about every Return slowed down ordinary searches. The program checks the target label, shortcut and dialog context. It asks before recognized destructive and payment actions, explicit send, submit and confirmation buttons, and unfamiliar homepages suggested by the model. An ordinary Return outside a sensitive dialog still runs directly. A mismatched site or altered literal is rejected. “Okay” and “right” are too easy to say to someone else in the room.

### 17. How much to tell the model

Three findings, each against expectation:

- **Examples teach what they show, not what they mean.** The only example for the volume was `volumedown`, and “a little louder” became quieter three times. After adding both directions, 5 of 5 were right instead of 1.
- **Warnings do not work.** "Never type without a clear instruction" did not keep a 4B from typing. What the program can check was taken out of the text.
- **The made-up shoe shop has to stay.** It looked like ballast. Without it the score fell from 33 to 20 of 57: the model stopped copying names from the list and described things in its own words.

## Tried and dropped

| | Why |
|---|---|
| Answers as numbers | Picked the neighbour of what was meant |
| Answers as JSON | Three times as long to write |
| Letting the model think before it answers | 7.4 s instead of 0.35 s for each question, and no answer within the limit |
| Sentence embeddings of macOS for other wordings | “Write a new letter” was as close to “Archive” as to “Compose” |
| A table of Chinese names for common buttons | The apps bring 21,000 translations themselves |
| Two slots in the model server | Both got slower whenever they met: 3 to 4.5 s |
| Ending an idle answer after five seconds | Not needed, the next pause asks again |
| Refusing to work while a password field is open | Not reading it is enough. Everything stays on the Mac |
| Notarizing the app with Apple | A yearly fee, to spare people one click in System Settings |
| Tests on GitHub's machines | They cannot click, hear or see a screen, and used up the quota |

## Still open

- Talk that is not meant for the computer: 4 of 13 are still acted on.
- Several steps in one sentence: 3 of 11 in the written test.
- Echo of the Mac's own loudspeaker.
- Whether finding things across pages works as well with the common loop as with its own.
