// Single-model worker for the offline benchmark. No generated tokens.
#include "llama.h"
#include <vector>
#include <cstring>
#include <cmath>

static llama_model *model;
static llama_context *ctx;
static llama_batch batch;
static std::vector<uint8_t> snapshot;
static int saved;
constexpr int capacity = 4096;

extern "C" int start_slots(const char *path) {
    llama_backend_init();
    auto m = llama_model_default_params();
    m.n_gpu_layers = -1;
    model = llama_model_load_from_file(path, m);
    if (!model) return -1;
    auto c = llama_context_default_params();
    c.n_ctx = c.n_batch = capacity;
    c.n_ubatch = 2048;
    c.n_seq_max = 1;
    ctx = llama_init_from_model(model, c);
    if (!ctx) return -2;
    batch = llama_batch_init(capacity, 0, 1);
    return 0;
}
extern "C" void stop_slots() {
    llama_batch_free(batch);
    llama_free(ctx);
    llama_model_free(model);
    llama_backend_free();
}
extern "C" int encode_text(const char *text, int *out) {
    return llama_tokenize(llama_model_get_vocab(model), text, strlen(text), out, capacity, false, false);
}

// A zero-slot call saves the query-independent prefill. Restore the recurrent
// state too, so alternative requests in the same fixture never see each other.
extern "C" int read_slots(const int *ids, int n, const int *slots, int count,
                          const int *letters, int width, float *scores, int reuse) {
    auto mem = llama_get_memory(ctx);
    llama_memory_clear(mem, false);
    int prefix = count && reuse ? saved : 0;
    if (n <= 0 || n + prefix > capacity) return -1;
    if (prefix && llama_state_seq_set_data(ctx, snapshot.data(), snapshot.size(), 0) != snapshot.size()) return -2;
    if (llama_memory_seq_pos_max(mem, 0) != prefix - 1) return -3;
    batch.n_tokens = n;
    for (int i = 0; i < n; ++i) {
        batch.token[i] = ids[i];
        batch.pos[i] = prefix + i;
        batch.n_seq_id[i] = 1;
        batch.seq_id[i][0] = 0;
        batch.logits[i] = false;
    }
    for (int k = 0; k < count; ++k) {
        if (slots[k] < 0 || slots[k] >= n) return -4;
        batch.logits[slots[k]] = true;
    }
    if (llama_decode(ctx, batch)) return -5;
    llama_synchronize(ctx);
    if (!count) {
        snapshot.resize(llama_state_seq_get_size(ctx, 0));
        if (snapshot.empty() || llama_state_seq_get_data(ctx, snapshot.data(), snapshot.size(), 0) != snapshot.size()) return -6;
        saved = prefix = n;
    }
    for (int k = 0; k < count; ++k) {
        auto logits = llama_get_logits_ith(ctx, slots[k]);
        if (!logits) return -7;
        for (int j = 0; j < width; ++j) {
            float value = logits[letters[j]];
            if (!std::isfinite(value)) return -8;
            scores[k*width+j] = value;
        }
    }
    return prefix;
}
