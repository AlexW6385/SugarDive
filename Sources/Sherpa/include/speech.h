#ifndef SUGARDIVE_SPEECH_H
#define SUGARDIVE_SPEECH_H
#include <stdint.h>

/// The few calls of sherpa-onnx that SugarDive needs. The library is downloaded together with the model and is
/// opened at run time, so that building the app needs nothing from it. All calls belong on one thread at a time.
typedef struct SpeechModel SpeechModel;
typedef struct SpeechStream SpeechStream;

/// `folder` holds the library in lib, the model files and bpe.vocab. NULL when that fails, and `why` says it.
SpeechModel *speech_load(const char *folder, const char *library, float score, char *why, int32_t size);
void speech_unload(SpeechModel *model);

/// One stretch of speech. `hints` are words to expect, spelled as the model spells them and separated by "/".
SpeechStream *speech_start(SpeechModel *model, const char *hints);
/// Sound of any sample rate. Decodes what is complete, and returns 1 when it decoded something.
int32_t speech_feed(SpeechModel *model, SpeechStream *stream, int32_t rate, const float *samples, int32_t count);
/// Nothing more comes. The model only writes a word when it has heard what follows, so it gets silence.
void speech_finish(SpeechModel *model, SpeechStream *stream);
/// The transcript so far. Returns its length in bytes, without the zero at the end.
int32_t speech_text(SpeechModel *model, SpeechStream *stream, char *out, int32_t size);
void speech_end(SpeechModel *model, SpeechStream *stream);

#endif
