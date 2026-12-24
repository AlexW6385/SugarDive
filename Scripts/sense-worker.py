"""One local recognizer. Binary float32 mono PCM in, one UTF-8 result per utterance out."""
from pathlib import Path
import struct
import sys

import numpy as np
import sherpa_onnx

base = Path(__file__).resolve().parent
model = sherpa_onnx.OfflineRecognizer.from_sense_voice(
    model=str(base / "model.int8.onnx"), tokens=str(base / "tokens.txt"),
    num_threads=3, language="zh", use_itn=True,
)
source = sys.stdin.buffer
while header := source.read(8):
    rate, size = struct.unpack("<II", header)
    if not (8000 <= rate <= 192000 and 0 < size <= 4 * rate * 32 and size % 4 == 0):
        raise ValueError("Invalid PCM frame")
    audio = np.frombuffer(source.read(size), dtype="<f4")
    stream = model.create_stream()
    stream.accept_waveform(rate, audio)
    model.decode_stream(stream)
    text = " ".join(stream.result.text.split()).strip(" 。！？!?，,")
    print(text, flush=True)
