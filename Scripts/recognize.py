"""Offline Float32 mono stdin -> UTF-8 partial/final records, or synthetic WAV benchmark."""
from pathlib import Path
import sys, wave, time
import numpy as np
import sherpa_onnx as so

root=Path(sys.argv[1])
def weight(prefix):
    return str(next(root.glob(prefix+'*.onnx')))
recognizer=so.OnlineRecognizer.from_transducer(
    tokens=str(root/'tokens.txt'),encoder=weight('encoder'),decoder=weight('decoder'),
    joiner=weight('joiner'),num_threads=1,enable_endpoint_detection=True,
    rule2_min_trailing_silence=float(sys.argv[3])/1000,rule3_min_utterance_length=15)
def decode(stream,samples,rate):
    stream.accept_waveform(rate,samples)
    while recognizer.is_ready(stream):
        recognizer.decode_stream(stream)
    return recognizer.get_result(stream).strip()
if sys.argv[2]=='test':
    for path in sys.argv[4:]:
        with wave.open(path) as f:
            assert f.getsampwidth()==2 and f.getnchannels()==1
            samples=np.frombuffer(f.readframes(f.getnframes()),dtype='<i2').astype('float32')/32768
            rate=f.getframerate()
        stream=recognizer.create_stream()
        start=time.monotonic()
        for end in range(0,len(samples)+rate*2,320):
            packet=samples[end:end+320] if end<len(samples) else np.zeros(320,'float32')
            text=decode(stream,packet,rate)
            if text and recognizer.is_endpoint(stream):break
        print(Path(path).stem, text, round(1000*(time.monotonic()-start)),round(1000*(end+320-len(samples))/rate),flush=True)
    sys.exit()
rate=int(float(sys.argv[2]))
stream=recognizer.create_stream()
previous=''
vad=None
if 'vad' in sys.argv:
    config=so.VadModelConfig()
    config.silero_vad.model=str(root/'silero_vad.onnx')
    config.silero_vad.min_speech_duration=0.1
    config.sample_rate=16000
    vad=so.VoiceActivityDetector(config,buffer_size_in_seconds=10)
speaking=False
while True:
    block=sys.stdin.buffer.read(rate//50*4)
    if not block:break
    samples=np.frombuffer(block,dtype='<f4')
    if vad:
        vad.accept_waveform(np.interp(np.arange(320)*rate/16000,np.arange(len(samples)),samples).astype('float32'))
        loud=vad.is_speech_detected()
        while not vad.empty():vad.pop()
    else:loud=np.mean(samples*samples)>0.00035
    if loud and not speaking:print('S',flush=True)
    speaking=loud
    text=decode(stream,samples,rate)
    if text and text!=previous:print('P'+text,flush=True)
    previous=text
    if recognizer.is_endpoint(stream):
        if text:print('F'+text,flush=True)
        recognizer.reset(stream)
        previous=''
