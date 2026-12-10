#include "speechie_core.h"

#include <cstdlib>
#include <cstring>
#include <new>

#ifdef SPEECHIE_HAS_WHISPER
#include "whisper_backend.h"
#endif

#ifdef SPEECHIE_HAS_SHERPA
#include "sherpa-onnx/c-api/c-api.h"
#endif

#ifdef SPEECHIE_HAS_LLAMA
#include "llama_backend.h"
#endif

namespace {

void* speechie_core_alloc(size_t size) {
    return std::malloc(size);
}

}  // namespace

struct speechie_whisper_ctx {
#ifdef SPEECHIE_HAS_WHISPER
    speechie_whisper_backend_ctx_t* raw = nullptr;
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
    speechie_llama_backend_ctx_t* raw = nullptr;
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
    speechie_whisper_backend_ctx_t* raw = nullptr;
    const speechie_status_t st = speechie_whisper_backend_init(model_path, use_gpu, &raw);
    if (st != SPEECHIE_OK) {
        return st;
    }
    auto* wrapper = new (std::nothrow) speechie_whisper_ctx();
    if (!wrapper) {
        speechie_whisper_backend_free(raw);
        return SPEECHIE_ERR_OUT_OF_MEMORY;
    }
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
    return speechie_whisper_backend_transcribe(
        ctx->raw,
        pcm_16k_mono,
        sample_count,
        language_hint_or_null,
        n_threads,
        progress_cb,
        user_data,
        speechie_core_alloc,
        out_transcript);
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
        speechie_whisper_backend_free(ctx->raw);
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
    auto* wrapper = new (std::nothrow) speechie_diarizer_ctx();
    if (!wrapper) {
        SherpaOnnxDestroyOfflineSpeakerDiarization(raw);
        return SPEECHIE_ERR_OUT_OF_MEMORY;
    }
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
    SherpaOnnxOfflineSpeakerDiarizationConfig runtime_cfg{};
    runtime_cfg.clustering.num_clusters =
        num_speakers_hint_or_zero > 0 ? num_speakers_hint_or_zero : -1;
    runtime_cfg.clustering.threshold =
        cluster_threshold > 0.0f ? cluster_threshold : 0.5f;
    SherpaOnnxOfflineSpeakerDiarizationSetConfig(ctx->raw, &runtime_cfg);

    const SherpaOnnxOfflineSpeakerDiarizationResult* result =
        SherpaOnnxOfflineSpeakerDiarizationProcess(
            ctx->raw, pcm_16k_mono, static_cast<int32_t>(sample_count));
    if (!result) {
        return SPEECHIE_ERR_INFERENCE;
    }
    const int32_t n = SherpaOnnxOfflineSpeakerDiarizationResultGetNumSegments(result);
    const int32_t reported_speakers =
        SherpaOnnxOfflineSpeakerDiarizationResultGetNumSpeakers(result);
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
    out_diarization->speaker_count = reported_speakers > 0 ? reported_speakers : (max_spk + 1);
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
    speechie_llama_backend_ctx_t* raw = nullptr;
    const speechie_status_t st = speechie_llama_backend_init(
        model_path, n_ctx, n_gpu_layers, &raw);
    if (st != SPEECHIE_OK) {
        return st;
    }
    auto* wrapper = new (std::nothrow) speechie_llm_ctx();
    if (!wrapper) {
        speechie_llama_backend_free(raw);
        return SPEECHIE_ERR_OUT_OF_MEMORY;
    }
    wrapper->raw = raw;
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
    return speechie_llama_backend_generate(
        ctx->raw,
        system_prompt_utf8,
        user_prompt_utf8,
        max_tokens,
        temperature,
        token_cb,
        user_data,
        speechie_core_alloc,
        out_full_response_utf8);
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
    if (ctx->raw) {
        speechie_llama_backend_free(ctx->raw);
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
