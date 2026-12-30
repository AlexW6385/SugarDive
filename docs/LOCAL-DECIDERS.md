# Local decision benchmark

This branch connects three local classifiers to the Swift `--steps` runner. It uses simulated windows and prints predicted commands. It never forwards them to the desktop executor. The installed app keeps its Qwen model. The rollback commit on main is `736ea61`.

## Try one request

Use the Mac setup from the README, including SugarDive's local inference server and Qwen weights. Then run `Scripts/setup-deciders` once from the repository root. The setup script builds the release executable and keeps optional weights and a Python environment under `Runs/deciders`. Pass one model name to install only that model. The measurements used Python 3.13, Laya 0.4.38 on MPS and the bundled llama-server with Metal.

```sh
Scripts/deciders qwen --app "Google Chrome" --query "press F"
Runs/deciders/env/bin/python Scripts/deciders laya --app "Google Chrome" --query "press F"
Scripts/deciders 2b --app "Google Chrome" --query "press F"
Scripts/deciders 4b --app "Google Chrome" --query "press F"
```

A query uses an empty simulated window. It applies the stricter numeric check and offers a missing-target option for all three decision models. For reproducibility, the fixture benchmark retains the first adapter, which automatically takes a sole available target. For example, a request to launch Calculator in a fixture listing only Chrome can become an incorrect Chrome launch. That error belongs to the adapter. For controls, apps, focus and history, use a fixture such as `--file Tests/continuation.json`. To test your own scenario, copy a fixture and edit the window and requests. Each invocation loads one model. Use a single file for timing multiple requests.

## Reproduce the comparison

```sh
Scripts/deciders qwen > Runs/deciders/qwen.log
Runs/deciders/env/bin/python Scripts/deciders laya > Runs/deciders/laya-run.log
Scripts/deciders 2b > Runs/deciders/2b.log
Scripts/deciders 4b > Runs/deciders/4b.log
Scripts/decision-report Runs/deciders/{qwen,laya-run,2b,4b}.log
```

Run commands separately. The Swift runner exits unsuccessfully if an exact case fails or overall accuracy is below 70%. A completed comparison still prints the final count. The report checks row counts and request order. The nine suites in `Scripts/deciders` contain 141 first-step requests, including repeated requests in different contexts. Only ten queries are entirely ASCII. They are too few to estimate a language effect.

## What gets scored

Swift creates the same Scene for each model. Qwen uses its existing instructions, constrained generation and preload behavior. Its grammar can force an unambiguous literal key or a reply for a marked question. This compares integrated systems, so scores cannot isolate the model weights. Other models receive screen text, history and the latest utterance. Every first decision includes all 18 actions and both response options in ToolSpec.standard. No retrieval or top-k stage removes actions. The Swift runner sends only input data over a local pipe. Expected patterns stay in the scorer.

For example, searching requires the search verb, a literal query and sometimes the index of a field. After choosing the verb, the adapter uses Swift extraction for literal keys, volume and text where available. It can ask another choice question about a key, app, direction or screen control. Argument support is incomplete. The shortcut list is finite, unnamed website resolution is heuristic, arbitrary replies use a fixed clarification and missing arguments produce an explicit diagnostic. The original numeric heuristic can confuse a relative change with an absolute level. No predicted command is safe to execute automatically.

The Mapika adapter uses the plain state-first prompt and greedy single-token label selection. It does not estimate calibrated confidence. Laya uses the multilingual choice API. The optional `--expanded` variant also offers 27 common key commands directly, raises Laya's head budget and checks for an explicit level before formatting a percentage. It changes multiple variables. The separate `--zh` variant translates only the first question and its option descriptions. All variants retain the entire original action menu.

Verb matches count any allowed first verb, including alternatives. Passes use the original Swift regular expressions, including their allowances for generic replies. They do not measure task completion or the factual quality of replies. The negative subset consists of 19 requests accepting only a reply or no action. An action selection on one of those counts even if a required argument is missing. Latency covers scene building, inference, communication and argument selection after startup. It excludes speech recognition, model loading, desktop execution and verification. This is one sequential run per configuration on an M2 with 8 GB of memory. No thermal or cache isolation was attempted.

## Measurements

| Configuration | Correct verb / 141 | Passed / 141 | Follow-ups / 13 | Action on negative / 19 | Median ms | P95 ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Qwen3.5 4B as shipped | 132 | 115 | 13 | 2 | 1023 | 2097 |
| [Laya multilingual](https://huggingface.co/convaiinnovations/laya-multilingual) | 60 | 40 | 2 | 8 | 63 | 234 |
| [Mapika 2B Q4_K_M](https://huggingface.co/Mapika/decider-2b-GGUF) | 70 | 57 | 3 | 8 | 481 | 1288 |
| [Mapika 4B Q4_K_M](https://huggingface.co/Mapika/decider-4b-GGUF) | 105 | 91 | 5 | 3 | 1639 | 3473 |
| Laya expanded | 67 | 35 | 2 | 13 | 102 | 227 |
| Mapika 2B expanded | 96 | 82 | 11 | 9 | 779 | 1199 |
| Laya Chinese first question and labels | 43 | 26 | 0 | 17 | 62 | 193 |

Keep Qwen as the default. The expanded 2B adapter improved follow-ups but selected a key to lower the volume when told to avoid raising it. The 4B adapter had the highest decision-model pass count and took longer than Qwen. Selecting an argument can require another pass over the scene. A faster classifier would need separate evaluation on held-out requests with explicit abstention and a fallback before it could control the desktop. The language comparison applies only to this Laya configuration.

## One-pass decisions with preloading

Build the native helper with `Scripts/build-slots` after setup. It uses the same pinned llama.cpp b13638 library as SugarDive. It reads the logits at all answer positions in one call to `llama_decode`, following the [Mapika prompt format](https://github.com/Mapika/decider/blob/main/decider/prompt.py). No predicted letter is inserted into another question. A single request can ask about the action, key, scroll direction, application, input field, control and drag destination. Empty and singleton argument lists need no model decision. The existing parser still handles literal keys, numbers and free text.

Run these commands separately. A suite with missed exact cases returns a nonzero status even after all 141 cases finish.

```sh
Scripts/deciders qwen --warm > Runs/deciders/qwen-warm.log
Scripts/deciders 2b --joint schema --expanded > Runs/deciders/2b-joint-schema.log
Scripts/deciders 4b --joint schema --expanded > Runs/deciders/4b-joint-schema.log
Scripts/deciders 2b --joint state --expanded > Runs/deciders/2b-joint-state.log
Scripts/deciders 4b --joint state --expanded > Runs/deciders/4b-joint-state.log
Scripts/decision-report Runs/deciders/{qwen-warm,2b-joint-schema,4b-joint-schema,2b-joint-state,4b-joint-state}.log
```

There are 25 simulated windows. Each receives one completed preload before its first query. The earlier test called Qwen's debounced look method immediately before asking, which did not guarantee that the preload finished. This version waits for the query-independent prefix on each backend. Qwen uses its existing server slot. Mapika saves and restores the complete per-sequence state, including recurrent memory. The request timer includes restoration, prompt construction, argument selection and any cache miss. No request text or expected output is passed to preload.

Both Mapika layouts offer the same 47 actions and shortcuts. The state-first layout matches the checkpoint configs. It preloads the screen and history, then reads the request and questions together. The experimental schema-first layout puts all questions before the screen so they can also be cached. Neither downloaded checkpoint reports schema-first training. A query can introduce new targets and invalidate that prefix. In that case the worker decodes the revised prompt in full once. The two layouts therefore differ in both question order and how much work can be done before speech ends.

| Configuration | Passed / 141 | Follow-ups / 13 | Action on negative / 19 | Prefix hits / 141 | Median prefill ms | Median request ms | P95 request ms | Combined seconds |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Qwen3.5 4B warm | 115 | 13 | 2 | 141 | 722 | 382 | 948 | 82.74 |
| 2B schema first | 54 | 6 | 5 | 133 | 1005 | 104 | 1022 | 59.31 |
| 4B schema first | 84 | 12 | 4 | 133 | 3068 | 280 | 2804 | 174.41 |
| 2B state first | 84 | 11 | 9 | 140 | 123 | 1241 | 2221 | 211.46 |
| 4B state first | 104 | 12 | 5 | 140 | 361 | 3283 | 7261 | 590.75 |

Combined time sums all 25 preloads and 141 request timings. A hit means some prefix tokens were reused. Median fresh token counts were 25 for Qwen, 46 for schema first and 789 for state first. These are single runs on the same Mac without thermal isolation. The initial Mapika library load overlapped the end of the Qwen run. The results compare complete adapters, including Qwen's existing grammar restrictions. They cannot attribute changes solely to batching or model weights. Keep Qwen as the default.
