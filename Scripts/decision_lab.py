# /// script
# requires-python = ">=3.10"
# dependencies = ["numpy>=1.26", "onnxruntime>=1.20,<2", "tokenizers==0.22.2"]
# ///
"""Offline SugarDive choice lab. Never dispatches commands. Run with uv run Scripts/decision_lab.py --help."""

import argparse
import hashlib
import json
import os
import random
import re
import statistics
import tempfile
import time
import urllib.request
from pathlib import Path

import numpy as np
import onnxruntime as ort
from tokenizers import Tokenizer

ROOT = Path(__file__).resolve().parents[1]
CACHE = Path(os.getenv("SUGARDIVE_LAB", Path.home() / ".cache" / "sugardive-lab"))
MODELS = {
    "nano": (
        "Tamkimd/tamev-nano-tinybert",
        "model_int8.onnx",
        "a83a4604a803df9efed89ed2e419184c2a1de995174ae6e8b3682de985c47484",
        "d241a60d5e8f04cc1b2b3e9ef7a4921b27bf526d9f6050ab90f9267a1f9e5c66",
    ),
    "mini": (
        "Xenova/paraphrase-multilingual-MiniLM-L12-v2",
        "onnx/model_quantized.onnx",
        "66fc00f5f29afcaff34092e1bdd20008ca3918265a82fb9695a551e510cc4ebc",
        "b60b6b43406a48bf3638526314f3d232d97058bc93472ff2de930d43686fa441",
    ),
    "bge": (
        "Xenova/bge-small-zh-v1.5",
        "onnx/model_quantized.onnx",
        "15b717c382bcb518ba457b93ea6850ede7f4f1cd8937454aa06972366cd19bcc",
        "48cea5d44424912a6fd1ea647bf4fe50b55ab8b1e5879c3275f80e339e8fae26",
    ),
}


def asset(name, index):
    repo, model, *checks = MODELS[name]
    file = [model, "tokenizer.json"][index]
    path = CACHE / name / Path(file).name
    path.parent.mkdir(parents=True, exist_ok=True)

    def verify(p):
        if hashlib.sha256(p.read_bytes()).hexdigest() != checks[index]:
            raise ValueError(f"Unexpected SHA256: {p}")

    if path.exists():
        verify(path)
    else:
        with tempfile.TemporaryDirectory(dir=path.parent) as d:
            tmp = Path(d) / "download"
            urllib.request.urlretrieve(
                f"https://huggingface.co/{repo}/resolve/main/{file}", tmp
            )
            verify(tmp)
            tmp.replace(path)
    return path


class Ranker:
    def __init__(self, name):
        self.name = name
        config = ort.SessionOptions()
        config.intra_op_num_threads = config.inter_op_num_threads = 1
        self.net = ort.InferenceSession(
            str(asset(name, 0)), config, providers=["CPUExecutionProvider"]
        )
        self.tok = Tokenizer.from_file(str(asset(name, 1)))
        pad = "<pad>" if name == "mini" else "[PAD]"
        self.tok.enable_padding(pad_id=self.tok.token_to_id(pad), pad_token=pad)
        self.last = None

    def encode(self, strings, limit=128):
        self.tok.enable_truncation(max_length=limit)
        rows = self.tok.encode_batch(strings)
        return {
            key: np.array([getattr(row, attr) for row in rows], dtype=np.int64)
            for key, attr in [
                ("input_ids", "ids"),
                ("attention_mask", "attention_mask"),
            ]
        }

    def embed(self, strings):
        x = self.encode(strings)
        x["token_type_ids"] = np.zeros_like(x["input_ids"])
        h = self.net.run(None, x)[0]
        v = (
            h[:, 0]
            if self.name == "bge"
            else (h * x["attention_mask"][:, :, None]).sum(axis=1)
        )
        return v / np.maximum(np.linalg.norm(v, axis=1, keepdims=True), 1e-9)

    def scores(self, query, labels):
        if self.name == "nano":
            ctx = self.encode([query + "\nWhich action should the computer take?"])
            opts = self.encode(labels, 48)
            feed = {"ctx_" + k: v for k, v in ctx.items()}
            feed.update({"opt_" + k: v[None] for k, v in opts.items()})
            return self.net.run(["probs"], feed)[0][0]
        if self.last != tuple(labels):
            self.vectors = np.concatenate(
                [self.embed(labels[i : i + 16]) for i in range(0, len(labels), 16)]
            )
            self.last = tuple(labels)
        return self.vectors @ self.embed([query])[0]


# Candidate descriptions are independent of fixture answers. Slots remain unresolved.
BASE = {
    "open Calculator": "打开计算器 Open Calculator",
    "quit Calculator": "关闭计算器 Quit Calculator",
    "open Google Chrome": "打开谷歌浏览器 Open Chrome",
    "open Safari": "打开 Safari",
    "key cmd+t": "浏览器新建标签页 New browser tab",
    "key cmd+r": "刷新网页 Reload page",
    "key volumeup": "增大音量 Volume up",
    "key volumedown": "降低音量 Volume down",
    "key brightnessup": "调高亮度 Increase brightness",
    "key brightnessdown": "调低亮度 Decrease brightness",
    "key mute": "静音 Mute",
    "scroll top": "滚动到顶部 Scroll to top",
    "scroll bottom": "滚动到底部 Scroll to bottom",
    "scroll up": "向上滚动 Scroll up",
    "scroll down": "向下滚动 Scroll down",
    "volume": "设置指定音量 Set volume percentage",
    "clipboard open": "打开剪贴板链接 Open copied URL",
    "none": "取消 停止 不执行 Cancel stop",
    "say": "回答问题 Answer question",
    "key cmd+w": "关闭标签页 Close tab",
}


def menu(scene):
    actions = BASE.copy()
    fields = [i for i in scene["items"] if i["role"].endswith("Field")]
    for item in scene["items"]:
        name = item["name"]
        if name:
            actions["click " + name] = "点击 Click " + name
    for i, item in enumerate(fields, 1):
        slot = f" @{i}" if len(fields) > 1 else ""
        actions["type" + slot] = "输入文字 Type into " + item["name"]
        actions["search" + slot] = "提交搜索 Search in " + item["name"]
    return actions


def cases():
    for suite in ["model-routing", "voice-replay", "continuation"]:
        for scene in json.loads((ROOT / "Tests" / (suite + ".json")).read_text()):
            for q, *patterns in scene["asks"]:
                context = " ".join(scene.get("history", [])[-1:])
                yield suite, context, q, menu(scene), patterns
    for q, expected in [
        ("Turn up the sound", "key volumeup"),
        ("Lower the volume", "key volumedown"),
        ("Launch Chrome", "open Google Chrome"),
        ("Go to the bottom", "scroll bottom"),
        ("Close the current tab", "key cmd+w"),
        ("Scroll down a bit", "scroll down"),
        ("Cancel that", "none"),
        ("Make the display brighter", "key brightnessup"),
    ]:
        yield "English", "", q, BASE, [re.escape(expected)]
    for q, expected in [
        ("不要打开计算器", "none"),
        ("别往下滚了", "none"),
        ("不要关闭标签页", "none"),
        ("不要调高音量，调低", "key volumedown"),
        ("别打开 Chrome，打开 Safari", "open Safari"),
        ("不要点刷新", "none"),
    ]:
        yield (
            "negation",
            "",
            q,
            menu({"items": [{"name": "刷新", "role": "Button"}]}),
            [re.escape(expected)],
        )


def evaluate(model):
    totals = {}
    for suite, ctx, q, actions, patterns in cases():
        # Score action and field only, never fabricated text or numeric values.
        targets = [
            re.sub(r"^((?:type|search|volume|say)(?: @\d+)?) .*", r"\1", p)
            for p in patterns
        ]
        ranks = model.scores((ctx + " " + q).strip(), list(actions.values()))
        best = list(actions)[int(np.argmax(ranks))]
        ok = any(re.fullmatch(p, best) for p in targets)
        totals.setdefault(suite, []).append(int(ok))
        print("OK" if ok else "MISS", q, "=>", best, "expected", targets)
    print(model.name, {k: f"{sum(v)}/{len(v)}" for k, v in totals.items()})


def benchmark(model):
    for k in (20, 50, 100, 200):
        labels = list(BASE.values()) + [
            f"点击文件 Click file {i}" for i in range(k - 20)
        ]
        rng = random.Random(17)
        hits, times = 0, []
        for i in range(21):
            if i == 0:
                rng.shuffle(labels)
            start = time.perf_counter()
            scores = model.scores("打开计算器", labels)
            ms = (time.perf_counter() - start) * 1000
            if i == 0:
                first = ms
            else:
                times.append(ms)
                hits += labels[int(np.argmax(scores))] == BASE["open Calculator"]
        print(
            f"{model.name} K={k} changed={first:.1f}ms warm median={statistics.median(times):.1f}ms p95={np.percentile(times, 95):.1f}ms repeat-hit={hits}/20"
        )


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--model", choices=[*MODELS, "all"], default="mini")
    p.add_argument("--try-it", action="store_true", help="interactive simulation only")
    p.add_argument(
        "--buttons", nargs="*", default=["刷新", "黑洞是如何形成的", "宇宙的起源"]
    )
    args = p.parse_args()
    for name in MODELS if args.model == "all" else [args.model]:
        m = Ranker(name)
        if args.try_it:
            choices = menu(
                {"items": [{"name": b, "role": "Button"} for b in args.buttons]}
            )
            print(
                name,
                "仅模拟，不执行。分数为",
                "模型概率" if name == "nano" else "余弦相似度",
            )
            while True:
                try:
                    q = input("指令 (空行结束)> ").strip()
                except EOFError:
                    break
                if not q:
                    break
                t = time.perf_counter()
                scores = m.scores(q, list(choices.values()))
                print(
                    f"{(time.perf_counter() - t) * 1000:.1f} ms",
                    [
                        (list(choices)[i], round(float(scores[i]), 4))
                        for i in np.argsort(-scores)[:3]
                    ],
                )
        else:
            evaluate(m)
            benchmark(m)
        del m


if __name__ == "__main__":
    main()
