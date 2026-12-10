#ifndef SPEECHIE_WHISPER_BACKEND_H
#define SPEECHIE_WHISPER_BACKEND_H

#include "speechie_core.h"

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32) || defined(__CYGWIN__)
#  ifdef SPEECHIE_WHISPER_BACKEND_BUILDING
#    define SPEECHIE_WHISPER_BACKEND_API __declspec(dllexport)
#  else
#    define SPEECHIE_WHISPER_BACKEND_API __declspec(dllimport)
#  endif
#else
#  define SPEECHIE_WHISPER_BACKEND_API __attribute__((visibility("default")))
#endif

typedef struct speechie_whisper_backend_ctx speechie_whisper_backend_ctx_t;
typedef void* (*speechie_alloc_fn)(size_t size);

SPEECHIE_WHISPER_BACKEND_API speechie_status_t speechie_whisper_backend_init(
    const char* model_path,
    bool use_gpu,
    speechie_whisper_backend_ctx_t** out_ctx);

SPEECHIE_WHISPER_BACKEND_API speechie_status_t speechie_whisper_backend_transcribe(
    speechie_whisper_backend_ctx_t* ctx,
    const float* pcm_16k_mono,
    size_t sample_count,
    const char* language_hint_or_null,
    int32_t n_threads,
    speechie_progress_cb progress_cb,
    void* user_data,
    speechie_alloc_fn alloc_fn,
    speechie_transcript_t* out_transcript);

SPEECHIE_WHISPER_BACKEND_API void speechie_whisper_backend_free(
    speechie_whisper_backend_ctx_t* ctx);

#ifdef __cplusplus
}
#endif

#endif /* SPEECHIE_WHISPER_BACKEND_H */
