#ifndef SPEECHIE_CORE_H
#define SPEECHIE_CORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32) || defined(__CYGWIN__)
#  ifdef SPEECHIE_CORE_BUILDING
#    define SPEECHIE_API __declspec(dllexport)
#  else
#    define SPEECHIE_API __declspec(dllimport)
#  endif
#else
#  define SPEECHIE_API __attribute__((visibility("default")))
#endif

/* Status codes */
typedef enum speechie_status_t {
    SPEECHIE_OK = 0,
    SPEECHIE_ERR_INVALID_ARG = -1,
    SPEECHIE_ERR_IO = -2,
    SPEECHIE_ERR_UNSUPPORTED_FORMAT = -3,
    SPEECHIE_ERR_MODEL_LOAD = -4,
    SPEECHIE_ERR_INFERENCE = -5,
    SPEECHIE_ERR_CANCELLED = -6,
    SPEECHIE_ERR_BACKEND_NOT_BUILT = -7,
    SPEECHIE_ERR_OUT_OF_MEMORY = -8
} speechie_status_t;

/* Compiled capabilities */
typedef struct speechie_capabilities_t {
    const char* version;
    bool whisper_enabled;
    bool sherpa_enabled;
    bool llama_enabled;
    bool metal_enabled;
    bool vulkan_enabled;
    bool cuda_enabled;
} speechie_capabilities_t;

/* Decoded 16 kHz mono float32 PCM buffer */
typedef struct speechie_audio_buffer_t {
    float* samples;
    size_t sample_count;
    int32_t sample_rate;
    int64_t duration_ms;
} speechie_audio_buffer_t;

/* Transcript segment with optional speaker index (-1 if unassigned) */
typedef struct speechie_segment_t {
    int64_t start_ms;
    int64_t end_ms;
    int32_t speaker_index;
    char* text;
} speechie_segment_t;

typedef struct speechie_transcript_t {
    speechie_segment_t* segments;
    size_t segment_count;
    char* detected_language;
} speechie_transcript_t;

/* Speaker diarization interval */
typedef struct speechie_speaker_interval_t {
    int64_t start_ms;
    int64_t end_ms;
    int32_t speaker_index;
} speechie_speaker_interval_t;

typedef struct speechie_diarization_t {
    speechie_speaker_interval_t* intervals;
    size_t interval_count;
    int32_t speaker_count;
} speechie_diarization_t;

/* Opaque engine handles */
typedef struct speechie_whisper_ctx speechie_whisper_ctx_t;
typedef struct speechie_diarizer_ctx speechie_diarizer_ctx_t;
typedef struct speechie_llm_ctx speechie_llm_ctx_t;

/* Progress and streaming callbacks */
typedef bool (*speechie_progress_cb)(float progress_0_to_1, void* user_data);
typedef bool (*speechie_token_cb)(const char* token_utf8, void* user_data);

/* --- Capabilities & Error --- */
SPEECHIE_API speechie_capabilities_t speechie_get_capabilities(void);

/* --- Audio Decoding & Resampling --- */
SPEECHIE_API speechie_status_t speechie_decode_wav_file(
    const char* file_path,
    int32_t target_sample_rate,
    speechie_audio_buffer_t* out_buffer);

SPEECHIE_API speechie_status_t speechie_resample_mono_f32(
    const float* input_samples,
    size_t input_count,
    int32_t input_rate,
    int32_t target_rate,
    speechie_audio_buffer_t* out_buffer);

SPEECHIE_API void speechie_free_audio_buffer(speechie_audio_buffer_t* buffer);

/* --- Speaker Turn Alignment --- */
/* Assigns each transcript segment to the speaker with the highest temporal
 * overlap, normalizes speaker indices to 0..N-1 in order of first appearance,
 * and optionally merges adjacent segments belonging to the same speaker when
 * separated by <= max_merge_gap_ms. */
SPEECHIE_API speechie_status_t speechie_align_speakers(
    const speechie_segment_t* input_segments,
    size_t input_segment_count,
    const speechie_speaker_interval_t* speaker_intervals,
    size_t speaker_interval_count,
    int64_t max_merge_gap_ms,
    speechie_transcript_t* out_aligned);

/* --- Whisper ASR --- */
SPEECHIE_API speechie_status_t speechie_whisper_init(
    const char* model_path,
    bool use_gpu,
    speechie_whisper_ctx_t** out_ctx);

SPEECHIE_API speechie_status_t speechie_whisper_transcribe(
    speechie_whisper_ctx_t* ctx,
    const float* pcm_16k_mono,
    size_t sample_count,
    const char* language_hint_or_null,
    int32_t n_threads,
    speechie_progress_cb progress_cb,
    void* user_data,
    speechie_transcript_t* out_transcript);

SPEECHIE_API void speechie_whisper_free(speechie_whisper_ctx_t* ctx);

/* --- Sherpa-ONNX Speaker Diarization --- */
SPEECHIE_API speechie_status_t speechie_diarizer_init(
    const char* segmentation_model_path,
    const char* embedding_model_path,
    int32_t num_threads,
    speechie_diarizer_ctx_t** out_ctx);

SPEECHIE_API speechie_status_t speechie_diarizer_run(
    speechie_diarizer_ctx_t* ctx,
    const float* pcm_16k_mono,
    size_t sample_count,
    int32_t num_speakers_hint_or_zero,
    float cluster_threshold,
    speechie_diarization_t* out_diarization);

SPEECHIE_API void speechie_diarizer_free(speechie_diarizer_ctx_t* ctx);

/* --- Llama.cpp Local LLM --- */
SPEECHIE_API speechie_status_t speechie_llm_init(
    const char* model_path,
    int32_t n_ctx,
    int32_t n_gpu_layers,
    speechie_llm_ctx_t** out_ctx);

SPEECHIE_API speechie_status_t speechie_llm_generate(
    speechie_llm_ctx_t* ctx,
    const char* system_prompt_utf8,
    const char* user_prompt_utf8,
    int32_t max_tokens,
    float temperature,
    speechie_token_cb token_cb,
    void* user_data,
    char** out_full_response_utf8);

SPEECHIE_API void speechie_llm_free(speechie_llm_ctx_t* ctx);

/* --- Memory Management --- */
SPEECHIE_API void speechie_free_transcript(speechie_transcript_t* transcript);
SPEECHIE_API void speechie_free_diarization(speechie_diarization_t* diarization);
SPEECHIE_API void speechie_free_string(char* str);

#ifdef __cplusplus
}
#endif

#endif /* SPEECHIE_CORE_H */
