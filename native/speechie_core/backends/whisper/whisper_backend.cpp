#include "whisper_backend.h"
#include "whisper.h"

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>

namespace {

void quiet_whisper_log(enum ggml_log_level level, const char* text, void* /*user_data*/) {
    if (level >= GGML_LOG_LEVEL_ERROR && text) {
        std::fputs(text, stderr);
    }
}

void ensure_whisper_log_configured() {
    static std::once_flag once;
    std::call_once(once, []() {
        whisper_log_set(quiet_whisper_log, nullptr);
    });
}

char* alloc_cstr(const std::string& s, speechie_alloc_fn alloc_fn) {
    void* raw = alloc_fn ? alloc_fn(s.size() + 1) : std::malloc(s.size() + 1);
    char* out = static_cast<char*>(raw);
    if (out) {
        std::memcpy(out, s.c_str(), s.size() + 1);
    }
    return out;
}

}  // namespace

struct speechie_whisper_backend_ctx {
    whisper_context* raw = nullptr;
};

extern "C" {

speechie_status_t speechie_whisper_backend_init(
    const char* model_path,
    bool use_gpu,
    speechie_whisper_backend_ctx_t** out_ctx) {
    if (!model_path || !out_ctx) {
        return SPEECHIE_ERR_INVALID_ARG;
    }
    *out_ctx = nullptr;
    ensure_whisper_log_configured();

    whisper_context_params cparams = whisper_context_default_params();
    cparams.use_gpu = use_gpu;
    whisper_context* raw = whisper_init_from_file_with_params(model_path, cparams);
    if (!raw && use_gpu) {
        // Automatic graceful fallback to CPU if GPU init fails.
        cparams.use_gpu = false;
        raw = whisper_init_from_file_with_params(model_path, cparams);
    }
    if (!raw) {
        return SPEECHIE_ERR_MODEL_LOAD;
    }

    auto* wrapper = new (std::nothrow) speechie_whisper_backend_ctx();
    if (!wrapper) {
        whisper_free(raw);
        return SPEECHIE_ERR_OUT_OF_MEMORY;
    }
    wrapper->raw = raw;
    *out_ctx = wrapper;
    return SPEECHIE_OK;
}

speechie_status_t speechie_whisper_backend_transcribe(
    speechie_whisper_backend_ctx_t* ctx,
    const float* pcm_16k_mono,
    size_t sample_count,
    const char* language_hint_or_null,
    int32_t n_threads,
    speechie_progress_cb progress_cb,
    void* user_data,
    speechie_alloc_fn alloc_fn,
    speechie_transcript_t* out_transcript) {
    if (!ctx || !ctx->raw || !pcm_16k_mono || sample_count == 0 || !out_transcript) {
        return SPEECHIE_ERR_INVALID_ARG;
    }
    std::memset(out_transcript, 0, sizeof(*out_transcript));

    whisper_full_params params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.n_threads = n_threads > 0 ? n_threads : 4;
    params.print_progress = false;
    params.print_realtime = false;
    params.print_timestamps = false;
    params.print_special = false;
    params.translate = false;
    params.token_timestamps = true;
    params.language = (language_hint_or_null && std::strlen(language_hint_or_null) > 0)
                          ? language_hint_or_null
                          : "auto";

    struct ProgressState {
        speechie_progress_cb cb;
        void* user_data;
        bool cancelled = false;
    } pstate{progress_cb, user_data, false};

    if (progress_cb) {
        params.progress_callback = [](whisper_context*, whisper_state*, int progress, void* ud) {
            auto* st = static_cast<ProgressState*>(ud);
            if (st && st->cb) {
                if (!st->cb(static_cast<float>(progress) / 100.0f, st->user_data)) {
                    st->cancelled = true;
                }
            }
        };
        params.progress_callback_user_data = &pstate;
        params.abort_callback = [](void* ud) -> bool {
            auto* st = static_cast<ProgressState*>(ud);
            return st && st->cancelled;
        };
        params.abort_callback_user_data = &pstate;
    }

    const int rc = whisper_full(ctx->raw, params, pcm_16k_mono, static_cast<int>(sample_count));
    if (pstate.cancelled) {
        return SPEECHIE_ERR_CANCELLED;
    }
    if (rc != 0) {
        return SPEECHIE_ERR_INFERENCE;
    }

    const int n_segs = whisper_full_n_segments(ctx->raw);
    const size_t alloc_count = static_cast<size_t>(n_segs > 0 ? n_segs : 1);
    const size_t bytes = alloc_count * sizeof(speechie_segment_t);
    auto* segs = static_cast<speechie_segment_t*>(alloc_fn ? alloc_fn(bytes) : std::malloc(bytes));
    if (!segs) {
        return SPEECHIE_ERR_OUT_OF_MEMORY;
    }
    std::memset(segs, 0, bytes);

    size_t valid_count = 0;
    for (int i = 0; i < n_segs; ++i) {
        const char* raw_text = whisper_full_get_segment_text(ctx->raw, i);
        std::string txt = raw_text ? raw_text : "";
        const size_t first = txt.find_first_not_of(" \t\r\n");
        if (first == std::string::npos) {
            continue;
        }
        const size_t last = txt.find_last_not_of(" \t\r\n");
        txt = txt.substr(first, last - first + 1);

        segs[valid_count].start_ms = whisper_full_get_segment_t0(ctx->raw, i) * 10;
        segs[valid_count].end_ms = whisper_full_get_segment_t1(ctx->raw, i) * 10;
        segs[valid_count].speaker_index = -1;
        segs[valid_count].text = alloc_cstr(txt, alloc_fn);
        ++valid_count;
    }

    const int lang_id = whisper_full_lang_id(ctx->raw);
    const char* lang_str = whisper_lang_str(lang_id);

    out_transcript->segments = segs;
    out_transcript->segment_count = valid_count;
    out_transcript->detected_language = alloc_cstr(lang_str ? lang_str : "und", alloc_fn);
    return SPEECHIE_OK;
}

void speechie_whisper_backend_free(speechie_whisper_backend_ctx_t* ctx) {
    if (!ctx) {
        return;
    }
    if (ctx->raw) {
        whisper_free(ctx->raw);
    }
    delete ctx;
}

}  // extern "C"
