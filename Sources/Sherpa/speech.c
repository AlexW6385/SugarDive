#include "include/speech.h"
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// These have to be laid out exactly as in c-api.h of sherpa-onnx v2.0.4 (Apache License 2.0), which is the version
// that Installer.swift and Scripts/model download.
typedef struct { const char *encoder, *decoder, *joiner; } Transducer;
typedef struct { const char *encoder, *decoder; } Paraformer;
typedef struct { const char *model; } Single;
typedef Single Kaldi;
typedef struct {
    Transducer transducer;
    Paraformer paraformer;
    Single zipformer2_ctc;
    const char *tokens;
    int32_t num_threads;
    const char *provider;
    int32_t debug;
    const char *model_type, *modeling_unit, *bpe_vocab, *tokens_buf;
    int32_t tokens_buf_size;
    Single nemo_ctc, t_one_ctc;
    Kaldi kaldi;
} Model;
typedef struct {
    struct { int32_t sample_rate, feature_dim; } feat_config;
    Model model_config;
    const char *decoding_method;
    int32_t max_active_paths, enable_endpoint;
    float rule1, rule2, rule3;
    const char *hotwords_file;
    float hotwords_score;
    struct { const char *graph; int32_t max_active; } ctc_fst_decoder_config;
    const char *rule_fsts, *rule_fars;
    float blank_penalty;
    const char *hotwords_buf;
    int32_t hotwords_buf_size;
    struct { const char *dict_dir, *lexicon, *rule_fsts; } hr;
} Config;
typedef struct {
    const char *text, *tokens;
    const char *const *tokens_arr;
    float *timestamps;
    int32_t count;
    const char *json;
} Result;

struct SpeechModel {
    void *library;
    const void *recognizer;
    const void *(*create)(const Config *);
    void (*destroy)(const void *);
    const void *(*stream)(const void *);
    const void *(*hinted)(const void *, const char *);
    void (*drop)(const void *);
    void (*accept)(const void *, int32_t, const float *, int32_t);
    int32_t (*ready)(const void *, const void *);
    void (*decode)(const void *, const void *);
    const Result *(*result)(const void *, const void *);
    void (*forget)(const Result *);
    void (*finished)(const void *);
};
struct SpeechStream {
    const void *stream;
    int32_t rate;
};

SpeechModel *speech_load(const char *folder, const char *library, float score, char *why, int32_t size) {
    char path[8][1200];
    const char *files[] = {"encoder.int8.onnx", "decoder.onnx", "joiner.int8.onnx", "tokens.txt", "bpe.vocab"};
    for (int i = 0; i < 5; i++) snprintf(path[i], sizeof path[i], "%s/%s", folder, files[i]);
    snprintf(path[5], sizeof path[5], "%s/%s", folder, library);
    SpeechModel *m = calloc(1, sizeof *m);
    if (!m) return NULL;
    m->library = dlopen(path[5], RTLD_NOW | RTLD_LOCAL);
    if (!m->library) {
        snprintf(why, (size_t)size, "%s", dlerror());
        free(m);
        return NULL;
    }
    const char *(*version)(void) = (const char *(*)(void))dlsym(m->library, "SherpaOnnxGetVersionStr");
    if (!version || strcmp(version(), "2.0.4") != 0) {
        snprintf(why, (size_t)size, "another version of sherpa-onnx: %s", version ? version() : "unknown");
        speech_unload(m);
        return NULL;
    }
    struct { const char *name; void **to; } calls[] = {
        {"SherpaOnnxCreateOnlineRecognizer", (void **)&m->create},
        {"SherpaOnnxDestroyOnlineRecognizer", (void **)&m->destroy},
        {"SherpaOnnxCreateOnlineStream", (void **)&m->stream},
        {"SherpaOnnxCreateOnlineStreamWithHotwords", (void **)&m->hinted},
        {"SherpaOnnxDestroyOnlineStream", (void **)&m->drop},
        {"SherpaOnnxOnlineStreamAcceptWaveform", (void **)&m->accept},
        {"SherpaOnnxIsOnlineStreamReady", (void **)&m->ready},
        {"SherpaOnnxDecodeOnlineStream", (void **)&m->decode},
        {"SherpaOnnxGetOnlineStreamResult", (void **)&m->result},
        {"SherpaOnnxDestroyOnlineRecognizerResult", (void **)&m->forget},
        {"SherpaOnnxOnlineStreamInputFinished", (void **)&m->finished},
    };
    for (size_t i = 0; i < sizeof calls / sizeof *calls; i++) {
        *calls[i].to = dlsym(m->library, calls[i].name);
        if (!*calls[i].to) {
            snprintf(why, (size_t)size, "missing %s", calls[i].name);
            speech_unload(m);
            return NULL;
        }
    }
    Config c;
    memset(&c, 0, sizeof c);
    c.feat_config.sample_rate = 16000;
    c.feat_config.feature_dim = 80;
    c.model_config.transducer = (Transducer){path[0], path[1], path[2]};
    c.model_config.tokens = path[3];
    c.model_config.num_threads = 2;
    c.model_config.provider = "cpu";
    // Words to expect only work with this kind of search.
    c.decoding_method = "modified_beam_search";
    c.max_active_paths = 4;
    c.model_config.modeling_unit = "bpe";
    c.model_config.bpe_vocab = path[4];
    c.hotwords_score = score;
    m->recognizer = m->create(&c);
    if (!m->recognizer) {
        snprintf(why, (size_t)size, "the model could not be loaded");
        speech_unload(m);
        return NULL;
    }
    return m;
}
void speech_unload(SpeechModel *m) {
    if (!m) return;
    if (m->recognizer) m->destroy(m->recognizer);
    // The library stays open, because onnxruntime does not survive being closed.
    free(m);
}
SpeechStream *speech_start(SpeechModel *m, const char *hints) {
    const void *stream = hints && *hints ? m->hinted(m->recognizer, hints) : NULL;
    if (!stream) stream = m->stream(m->recognizer);
    if (!stream) return NULL;
    SpeechStream *s = calloc(1, sizeof *s);
    if (!s) return NULL;
    s->stream = stream;
    s->rate = 16000;
    return s;
}
static int32_t decode(SpeechModel *m, SpeechStream *s) {
    int32_t any = 0;
    while (m->ready(m->recognizer, s->stream)) {
        m->decode(m->recognizer, s->stream);
        any = 1;
    }
    return any;
}
int32_t speech_feed(SpeechModel *m, SpeechStream *s, int32_t rate, const float *samples, int32_t count) {
    s->rate = rate;
    m->accept(s->stream, rate, samples, count);
    return decode(m, s);
}
void speech_finish(SpeechModel *m, SpeechStream *s) {
    // Less than two seconds loses the last word now and then.
    int32_t count = s->rate * 2;
    float *silence = calloc((size_t)count, sizeof *silence);
    if (silence) m->accept(s->stream, s->rate, silence, count);
    free(silence);
    m->finished(s->stream);
    decode(m, s);
}
int32_t speech_text(SpeechModel *m, SpeechStream *s, char *out, int32_t size) {
    out[0] = 0;
    const Result *r = m->result(m->recognizer, s->stream);
    if (!r) return 0;
    if (r->text) snprintf(out, (size_t)size, "%s", r->text);
    m->forget(r);
    return (int32_t)strlen(out);
}
void speech_end(SpeechModel *m, SpeechStream *s) {
    if (!s) return;
    m->drop(s->stream);
    free(s);
}
