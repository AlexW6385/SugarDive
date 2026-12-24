"""Offline CPU comparison for the ten existing WAV fixtures from ce07386^."""
import hashlib
import time
import wave
from pathlib import Path

import numpy as np
from pywhispercpp.model import Model

weights = Path(".build/asr-lab/ggml-tiny.bin")
with weights.open("rb") as stream:
    if hashlib.file_digest(stream, "sha256").hexdigest() != (
        "be07e048e1e599ad46341c8d2a135645097a538221678b7acdd1b1919c6e1b21"
    ):
        raise SystemExit("Unexpected model hash")

model = Model(
    str(weights), language="zh", n_threads=2, no_context=True, temperature=0.0,
    temperature_inc=0.0, print_progress=False, context_params={"use_gpu": False},
)
expected = [
    "点右边的收藏", "点左边的收藏", "下翻半页", "停止", "第二个",
    "点右边不左边的", "打开算了", "选择star", "移到右上角", "不要删除",
]


def replay(i):
    with wave.open(f".build/samples/{i}.wav") as wav:
        if (wav.getframerate(), wav.getsampwidth(), wav.getnchannels()) != (16000, 2, 1):
            raise ValueError("Only 16 kHz mono int16 PCM fixtures supported")
        frames = wav.readframes(wav.getnframes())
    audio = np.frombuffer(frames, dtype="<i2").astype("float32") / 32768
    start = time.monotonic()
    transcript = "".join(s.text for s in model.transcribe(audio))
    return transcript, int((time.monotonic() - start) * 1000)


print("warmup ms", replay(1)[1])
times = []
correct = 0
for i, label in enumerate(expected, 1):
    words, ms = replay(i)
    exact = "".join(filter(str.isalnum, words.lower())) == label
    print("case", i, "exact", exact, "ms", ms, "text", words)
    correct += exact
    times.append(ms)
times.sort()
print(f"exact={correct}/10 p50={times[4]} p95={times[9]} ms")
