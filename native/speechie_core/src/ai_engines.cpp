#include "speechie_core.h"

#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#ifdef SPEECHIE_HAS_WHISPER
#include "whisper.h"
#endif

#ifdef SPEECHIE_HAS_SHERPA
#include "sherpa-onnx/c-api/c-api.h"
#endif

#ifdef SPEECHIE_HAS_LLAMA
#include "llama.h"
#endif

namespace {

char* alloc_cstr(const std::string& s) {
    char* out = static_cast<char*>(std::malloc(s.size() + 1));
    if (out) {
        std::memcpy(out, s.c_str(), s.size() + 1);
    }
    return out;
}

}  // namespace

struct speechie_whisper_ctx {
#ifdef SPEECHIE_HAS_WHISPER
    whisper_context* raw = nullptr;
#else
    int unused = 0;
#endif
};

struct speechie_diarizer_ctx {
#ifdef SPEECHIE_HAS_SHERPA
    const SherpaOnnxOfflineSpeakerDiarization* raw = nullptr;
#else
    int unused = 0;
#endif
};

struct speechie_llm_ctx {
#ifdef SPEECHIE_HAS_LLAMA
    llama_model* model = nullptr;
    llama_context* ctx = nullptr;
    int32_t n_ctx = 4096;
#else
    int unused = 0;
#endif
};

extern "C" {

speechie_capabilities_t speechie_get_capabilities(void) {
    speechie_capabilities_t caps{};
    caps.version = "0.1.0";
#ifdef SPEECHIE_HAS_WHISPER
    caps.whisper_enabled = true;
#endif
#ifdef SPEECHIE_HAS_SHERPA
    caps.sherpa_enabled = true;
#endif
#ifdef SPEECHIE_HAS_LLAMA
    caps.llama_enabled = true;
#endif
#ifdef SPEECHIE_HAS_METAL
    caps.metal_enabled = true;
#endif
#ifdef SPEECHIE_HAS_VULKAN
    caps.vulkan_enabled = true;
#endif
#ifdef SPEECHIE_HAS_CUDA
    caps.cuda_enabled = true;
#endif
    return caps;
}

/* ==================== WHISPER ==================== */

speechie_status_t speechie_whisper_init(
    const char* model_path,
    bool use_gpu,
    speechie_whisper_ctx_t** out_ctx) {
    if (!model_path || !out_ctx) {
        return SPEECHIE_ERR_INVALID_ARG;
    }
    *out_ctx = nullptr;

#ifdef SPEECHIE_HAS_WHISPER
    whisper_context_params cparams = whisper_context_default_params();
    cparams.use_gpu = use_gpu;
    whisper_context* raw = whisper_init_from_file_with_params(model_path, cparams);
    if (!raw && use_gpu) {
        // Automatic graceful fallback to CPU if GPU init fails
        cparams.use_gpu = false;
        raw = whisper_init_from_file_with_params(model_path, cparams);
    }
    if (!raw) {
        return SPEECHIE_ERR_MODEL_LOAD;
    }
    auto* wrapper = new speechie_whisper_ctx();
    wrapper->raw = raw;
    *out_ctx = wrapper;
    return SPEECHIE_OK;
#else
    (void)use_gpu;
    return SPEECHIE_ERR_BACKEND_NOT_BUILT;
#endif
}

speechie_status_t speechie_whisper_transcribe(
    speechie_whisper_ctx_t* ctx,
    const float* pcm_16k_mono,
    size_t sample_count,
    const char* language_hint_or_null,
    int32_t n_threads,
    speechie_progress_cb progress_cb,
    void* user_data,
    speechie_transcript_t* out_transcript) {
    if (!ctx || !pcm_16k_mono || sample_count == 0 || !out_transcript) {
        return SPEECHIE_ERR_INVALID_ARG;
    }
    std::memset(out_transcript, 0, sizeof(*out_transcript));

#ifdef SPEECHIE_HAS_WHISPER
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
    auto* segs = static_cast<speechie_segment_t*>(
        std::calloc(static_cast<size_t>(n_segs > 0 ? n_segs : 1), sizeof(speechie_segment_t)));
    if (!segs) {
        return SPEECHIE_ERR_OUT_OF_MEMORY;
    }

    size_t valid_count = 0;
    for (int i = 0; i < n_segs; ++i) {
        const char* raw_text = whisper_full_get_segment_text(ctx->raw, i);
        std::string txt = raw_text ? raw_text : "";
        // Trim leading/trailing whitespace
        const size_t first = txt.find_first_not_of(" \t\r\n");
        if (first == std::string::npos) {
            continue;
        }
        const size_t last = txt.find_last_not_of(" \t\r\n");
        txt = txt.substr(first, last - first + 1);

        segs[valid_count].start_ms = whisper_full_get_segment_t0(ctx->raw, i) * 10;
        segs[valid_count].end_ms = whisper_full_get_segment_t1(ctx->raw, i) * 10;
        segs[valid_count].speaker_index = -1;
        segs[valid_count].text = alloc_cstr(txt);
        ++valid_count;
    }

    const int lang_id = whisper_full_lang_id(ctx->raw);
    const char* lang_str = whisper_lang_str(lang_id);

    out_transcript->segments = segs;
    out_transcript->segment_count = valid_count;
    out_transcript->detected_language = alloc_cstr(lang_str ? lang_str : "und");
    return SPEECHIE_OK;
#else
    (void)language_hint_or_null;
    (void)n_threads;
    (void)progress_cb;
    (void)user_data;
    return SPEECHIE_ERR_BACKEND_NOT_BUILT;
#endif
}

void speechie_whisper_free(speechie_whisper_ctx_t* ctx) {
    if (!ctx) {
        return;
    }
#ifdef SPEECHIE_HAS_WHISPER
    if (ctx->raw) {
        whisper_free(ctx->raw);
    }
#endif
    delete ctx;
}

/* ==================== SHERPA-ONNX DIARIZATION ==================== */

speechie_status_t speechie_diarizer_init(
    const char* segmentation_model_path,
    const char* embedding_model_path,
    int32_t num_threads,
    speechie_diarizer_ctx_t** out_ctx) {
    if (!segmentation_model_path || !embedding_model_path || !out_ctx) {
        return SPEECHIE_ERR_INVALID_ARG;
    }
    *out_ctx = nullptr;

#ifdef SPEECHIE_HAS_SHERPA
    SherpaOnnxOfflineSpeakerDiarizationConfig config{};
    config.segmentation.pyannote.model = segmentation_model_path;
    config.segmentation.num_threads = num_threads > 0 ? num_threads : 2;
    config.segmentation.provider = "cpu";
    config.embedding.model = embedding_model_path;
    config.embedding.num_threads = num_threads > 0 ? num_threads : 2;
    config.embedding.provider = "cpu";
    config.clustering.num_clusters = -1;
    config.clustering.threshold = 0.5f;
    config.min_duration_on = 0.3f;
    config.min_duration_off = 0.5f;

    const SherpaOnnxOfflineSpeakerDiarization* raw =
        SherpaOnnxCreateOfflineSpeakerDiarization(&config);
    if (!raw) {
        return SPEECHIE_ERR_MODEL_LOAD;
    }
    auto* wrapper = new speechie_diarizer_ctx();
    wrapper->raw = raw;
    *out_ctx = wrapper;
    return SPEECHIE_OK;
#else
    (void)num_threads;
    return SPEECHIE_ERR_BACKEND_NOT_BUILT;
#endif
}

speechie_status_t speechie_diarizer_run(
    speechie_diarizer_ctx_t* ctx,
    const float* pcm_16k_mono,
    size_t sample_count,
    int32_t num_speakers_hint_or_zero,
    float cluster_threshold,
    speechie_diarization_t* out_diarization) {
    if (!ctx || !pcm_16k_mono || sample_count == 0 || !out_diarization) {
        return SPEECHIE_ERR_INVALID_ARG;
    }
    std::memset(out_diarization, 0, sizeof(*out_diarization));

#ifdef SPEECHIE_HAS_SHERPA
    (void)num_speakers_hint_or_zero;
    (void)cluster_threshold;
    const SherpaOnnxOfflineSpeakerDiarizationResult* result =
        SherpaOnnxOfflineSpeakerDiarizationProcess(ctx->raw, pcm_16k_mono, static_cast<int32_t>(sample_count));
    if (!result) {
        return SPEECHIE_ERR_INFERENCE;
    }
    const int32_t n = SherpaOnnxOfflineSpeakerDiarizationResultGetNumSegments(result);
    const SherpaOnnxOfflineSpeakerDiarizationSegment* segs =
        SherpaOnnxOfflineSpeakerDiarizationResultSortByStartTime(result);

    auto* out_ivs = static_cast<speechie_speaker_interval_t*>(
        std::calloc(static_cast<size_t>(n > 0 ? n : 1), sizeof(speechie_speaker_interval_t)));
    if (!out_ivs) {
        SherpaOnnxOfflineSpeakerDiarizationDestroySegment(segs);
        SherpaOnnxOfflineSpeakerDiarizationDestroyResult(result);
        return SPEECHIE_ERR_OUT_OF_MEMORY;
    }

    int32_t max_spk = -1;
    for (int32_t i = 0; i < n; ++i) {
        out_ivs[i].start_ms = static_cast<int64_t>(segs[i].start * 1000.0f);
        out_ivs[i].end_ms = static_cast<int64_t>(segs[i].end * 1000.0f);
        out_ivs[i].speaker_index = segs[i].speaker;
        if (segs[i].speaker > max_spk) {
            max_spk = segs[i].speaker;
        }
    }

    SherpaOnnxOfflineSpeakerDiarizationDestroySegment(segs);
    SherpaOnnxOfflineSpeakerDiarizationDestroyResult(result);

    out_diarization->intervals = out_ivs;
    out_diarization->interval_count = static_cast<size_t>(n);
    out_diarization->speaker_count = max_spk + 1;
    return SPEECHIE_OK;
#else
    (void)num_speakers_hint_or_zero;
    (void)cluster_threshold;
    return SPEECHIE_ERR_BACKEND_NOT_BUILT;
#endif
}

void speechie_diarizer_free(speechie_diarizer_ctx_t* ctx) {
    if (!ctx) {
        return;
    }
#ifdef SPEECHIE_HAS_SHERPA
    if (ctx->raw) {
        SherpaOnnxDestroyOfflineSpeakerDiarization(ctx->raw);
    }
#endif
    delete ctx;
}

/* ==================== LLAMA.CPP LOCAL LLM ==================== */

speechie_status_t speechie_llm_init(
    const char* model_path,
    int32_t n_ctx,
    int32_t n_gpu_layers,
    speechie_llm_ctx_t** out_ctx) {
    if (!model_path || !out_ctx) {
        return SPEECHIE_ERR_INVALID_ARG;
    }
    *out_ctx = nullptr;

#ifdef SPEECHIE_HAS_LLAMA
    llama_backend_init();
    llama_model_params mparams = llama_model_default_params();
    mparams.n_gpu_layers = n_gpu_layers;

    llama_model* model = llama_model_load_from_file(model_path, mparams);
    if (!model && n_gpu_layers != 0) {
        // Automatic graceful fallback to CPU
        mparams.n_gpu_layers = 0;
        model = llama_model_load_from_file(model_path, mparams);
    }
    if (!model) {
        return SPEECHIE_ERR_MODEL_LOAD;
    }

    llama_context_params cparams = llama_context_default_params();
    cparams.n_ctx = n_ctx > 0 ? static_cast<uint32_t>(n_ctx) : 4096u;
    llama_context* ctx = llama_init_from_model(model, cparams);
    if (!ctx) {
        llama_model_free(model);
        return SPEECHIE_ERR_MODEL_LOAD;
    }

    auto* wrapper = new speechie_llm_ctx();
    wrapper->model = model;
    wrapper->ctx = ctx;
    wrapper->n_ctx = static_cast<int32_t>(cparams.n_ctx);
    *out_ctx = wrapper;
    return SPEECHIE_OK;
#else
    (void)n_ctx;
    (void)n_gpu_layers;
    return SPEECHIE_ERR_BACKEND_NOT_BUILT;
#endif
}

speechie_status_t speechie_llm_generate(
    speechie_llm_ctx_t* ctx,
    const char* system_prompt_utf8,
    const char* user_prompt_utf8,
    int32_t max_tokens,
    float temperature,
    speechie_token_cb token_cb,
    void* user_data,
    char** out_full_response_utf8) {
    if (!ctx || !user_prompt_utf8 || !out_full_response_utf8) {
        return SPEECHIE_ERR_INVALID_ARG;
    }
    *out_full_response_utf8 = nullptr;

#ifdef SPEECHIE_HAS_LLAMA
    const llama_vocab* vocab = llama_model_get_vocab(ctx->model);
    std::string prompt;
    if (system_prompt_utf8 && std::strlen(system_prompt_utf8) > 0) {
        prompt += "<|im_start|>system\n";
        prompt += system_prompt_utf8;
        prompt += "<|im_end|>\n";
    }
    prompt += "<|im_start|>user\n";
    prompt += user_prompt_utf8;
    prompt += "<|im_end|>\n<|im_start|>assistant\n";

    const int n_prompt = -llama_tokenize(
        vocab, prompt.c_str(), static_cast<int32_t>(prompt.size()), nullptr, 0, true, true);
    if (n_prompt <= 0) {
        return SPEECHIE_ERR_INFERENCE;
    }
    std::vector<llama_token> prompt_tokens(static_cast<size_t>(n_prompt));
    if (llama_tokenize(
            vocab, prompt.c_str(), static_cast<int32_t>(prompt.size()),
            prompt_tokens.data(), n_prompt, true, true) < 0) {
        return SPEECHIE_ERR_INFERENCE;
    }

    llama_memory_clear(llama_get_memory(ctx->ctx), true);

    llama_batch batch = llama_batch_get_one(prompt_tokens.data(), static_cast<int32_t>(prompt_tokens.size()));
    if (llama_decode(ctx->ctx, batch) != 0) {
        return SPEECHIE_ERR_INFERENCE;
    }

    auto sparams = llama_sampler_chain_default_params();
    llama_sampler* sampler = llama_sampler_chain_init(sparams);
    llama_sampler_chain_add(sampler, llama_sampler_init_temp(temperature > 0.0f ? temperature : 0.3f));
    llama_sampler_chain_add(sampler, llama_sampler_init_dist(LLAMA_DEFAULT_SEED));

    std::string output;
    const int32_t limit = max_tokens > 0 ? max_tokens : 1024;
    for (int32_t i = 0; i < limit; ++i) {
        const llama_token token = llama_sampler_sample(sampler, ctx->ctx, -1);
        if (llama_vocab_is_eog(vocab, token)) {
            break;
        }

        char piece[256];
        const int n_piece = llama_token_to_piece(vocab, token, piece, sizeof(piece), 0, true);
        if (n_piece > 0) {
            std::string tok_str(piece, static_cast<size_t>(n_piece));
            output += tok_str;
            if (token_cb && !token_cb(tok_str.c_str(), user_data)) {
                llama_sampler_free(sampler);
                *out_full_response_utf8 = alloc_cstr(output);
                return SPEECHIE_ERR_CANCELLED;
            }
        }

        llama_token next_tok = token;
        llama_batch next_batch = llama_batch_get_one(&next_tok, 1);
        if (llama_decode(ctx->ctx, next_batch) != 0) {
            break;
        }
    }

    llama_sampler_free(sampler);
    *out_full_response_utf8 = alloc_cstr(output);
    return SPEECHIE_OK;
#else
    (void)system_prompt_utf8;
    (void)max_tokens;
    (void)temperature;
    (void)token_cb;
    (void)user_data;
    return SPEECHIE_ERR_BACKEND_NOT_BUILT;
#endif
}

void speechie_llm_free(speechie_llm_ctx_t* ctx) {
    if (!ctx) {
        return;
    }
#ifdef SPEECHIE_HAS_LLAMA
    if (ctx->ctx) {
        llama_free(ctx->ctx);
    }
    if (ctx->model) {
        llama_model_free(ctx->model);
    }
#endif
    delete ctx;
}

/* ==================== MEMORY FREE HELPERS ==================== */

void speechie_free_transcript(speechie_transcript_t* transcript) {
    if (!transcript) {
        return;
    }
    if (transcript->segments) {
        for (size_t i = 0; i < transcript->segment_count; ++i) {
            std::free(transcript->segments[i].text);
        }
        std::free(transcript->segments);
    }
    std::free(transcript->detected_language);
    std::memset(transcript, 0, sizeof(*transcript));
}

void speechie_free_diarization(speechie_diarization_t* diarization) {
    if (!diarization) {
        return;
    }
    std::free(diarization->intervals);
    std::memset(diarization, 0, sizeof(*diarization));
}

void speechie_free_string(char* str) {
    std::free(str);
}

}  // extern "C"
