# 语音模块的独立评测

当前版本使用本机 SenseVoice。相同十段合成语音中，SenseVoice 首选逐字命中 9/10，Apple 动态热词组为 6/10。样本量小，不能据此推算真人语音识别率。详见[语音与上下文实验](VOICE-CONTEXT.md)和[阶段总结](STATUS.md)。

测试用的是这台 Mac 现有的十段合成语音 WAV。它们由历史版本的 `Scripts/speech-bench`（`ce07386^`）生成，中文短句 9 条，夹英文的短句 1 条。保留了自我纠正、否定和识别失败的样本。没有重新生成音频，也没有在房间里播放或录音。

## 历史对照的评分口径

对每个完整文件只做语音转写，统一小写、去掉空格及标点后与标签逐字比较。`exact` 为第一候选命中数，`any` 为候选中含正确答案的样本数。空结果计错。此口径会忽略账号中的符号，无法衡量账号逐字符保真度。Apple 的三组实验共享同一屏幕词表和应用名输入，先测无提示，再测旧词表构造算法和新算法。刻意没有针对每句单独提供热词。一次预热不计入分位数，P50、P95 按最近秩计算，十条时 P95 就是最慢一条。耗时为文件识别调用至最终结果，不含说话、端点检测、LLM 或操作时间。

历史日志 `Runs/device-audio-check-*.log` 中有 7 次完整记录。同一批录音重复七遍，原始首选逐字匹配每次都是无词表 5/10、旧固定词表 8/10。旧诊断调用了 `Spoken.normalize`，所以六份日志的后处理得分为 10/10。直接把这个数当成识别率会掩盖「点右边不左边的」识别为「脸右边不左边的」以及「移到右上角」识别为「一到右上角」的错误。历史固定词表与后来的动态词表不同。

## 复现

先运行 `Scripts/sense` 和 `Scripts/package`。准备好上述十个 `.build/samples/{1..10}.wav` 后运行 `Scripts/asr`。当前入口离线调用 SenseVoice，无需 Apple 听写授权。首条耗时包含冷启动，按归一化后的首选文本统计 exact。清单中的 apps 和 names 字段须保留，可填空数组，当前识别不使用它们。脚本成功仅表示所有文件都得到了转写，准确率以输出的分数为准。原始音频不入库。也可用 `Scripts/asr /绝对路径/目录` 指定自己的本地样本，在该目录放每段不超过 32 秒的单声道 WAV 和 `samples.json`，例如

```json
{
  "apps": ["Paper Plane", "Atlas Studio"],
  "names": ["项目", "归档", "Road Map"],
  "samples": [
    {"file": "a.wav", "text": "切换到 Atlas Studio"},
    {"file": "b.wav", "text": "点一下 Road Map"}
  ]
}
```

可选的 CPU 对照使用 [pywhispercpp](https://github.com/absadiki/pywhispercpp) 和 [Whisper tiny 多语种权重](https://huggingface.co/ggerganov/whisper.cpp/blob/main/ggml-tiny.bin)，只测试原来的十个文件。实验脚本在加载本地文件前检查 SHA-256。产品运行不需要这个虚拟环境。

```sh
python3.13 -m venv .build/asr-lab
.build/asr-lab/bin/pip install --only-binary=:all: pywhispercpp==1.5.1
curl -fL https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny.bin -o .build/asr-lab/ggml-tiny.bin
/usr/bin/time -l .build/asr-lab/bin/python Scripts/asr-whisper.py
```

## 历史对照结果

Whisper tiny 双线程 CPU、中文、无历史上下文、温度 0。首选匹配 2/10，ICU Traditional-Simplified 转换后 6/10。P50 为 868 ms，P95 为 2612 ms，进程峰值 footprint 为 204.3 MiB。测试时有并行编译与桌面测试，耗时不能外推到空闲状态。唯一的混合句「选择 Star」转成「全se star」，「下翻半页」转成「下翻版也」。繁简转换能解决 4 条表记差异，不能修复这些误听。原始日志保留在本机 `Runs/asr-whisper.log`。

## 旧版 Apple 听写的交互路径

热词保留完整英文应用名、末词、带动词的短语及部分拉丁字母标签，去重后最多 100 项。对于语音启动和切换应用，若英文断词与唯一已知名称仅差空格，会在候选末尾追加该名称。原有转写仍在前面，搜索、输入和关闭操作不走这条补全路径。换音频设备时会清除旧采样率积累的半个时窗，避免无法再次检测端点。

这批短句没有足够的混合语言、账号、技术词、环境噪声或长停顿。尚无法据此给出真人混说成功率或对实时打断的结论。当时默认使用 Apple 本地识别，现已移除。

## 本机 Apple Speech 复测

2026-12-23，已签名应用内离线回放，日志 `Runs/asr3.log`。单位为毫秒。

| 热词 | 首选 | 任一候选 | 空结果 | P50 | P95 |
|---|---:|---:|---:|---:|---:|
| 无 | 5/10 | 6/10 | 0 | 66 | 99 |
| 改动前的动态热词 | 6/10 | 7/10 | 0 | 66 | 232 |
| 新热词 | 6/10 | 7/10 | 0 | 55 | 88 |

这批数据无法证明新热词提高了准确率。每组只有十条且运行顺序固定，尾延迟差也可能受缓存和系统负载影响。热词与断词修复分开评测，后者只通过了文本级测试。
