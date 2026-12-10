#ifndef SPEECHIE_LLAMA_BACKEND_H
#define SPEECHIE_LLAMA_BACKEND_H

#include "speechie_core.h"

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32) || defined(__CYGWIN__)
#  ifdef SPEECHIE_LLAMA_BACKEND_BUILDING
#    define SPEECHIE_LLAMA_BACKEND_API __declspec(dllexport)
#  else
#    define SPEECHIE_LLAMA_BACKEND_API __declspec(dllimport)
#  endif
#else
#  define SPEECHIE_LLAMA_BACKEND_API __attribute__((visibility("default")))
#endif

typedef struct speechie_llama_backend_ctx speechie_llama_backend_ctx_t;
typedef void* (*speechie_llama_alloc_fn)(size_t size);

SPEECHIE_LLAMA_BACKEND_API speechie_status_t speechie_llama_backend_init(
    const char* model_path,
    int32_t n_ctx,
    int32_t n_gpu_layers,
    speechie_llama_backend_ctx_t** out_ctx);

SPEECHIE_LLAMA_BACKEND_API speechie_status_t speechie_llama_backend_generate(
    speechie_llama_backend_ctx_t* ctx,
    const char* system_prompt_utf8,
    const char* user_prompt_utf8,
    int32_t max_tokens,
    float temperature,
    speechie_token_cb token_cb,
    void* user_data,
    speechie_llama_alloc_fn alloc_fn,
    char** out_full_response_utf8);

SPEECHIE_LLAMA_BACKEND_API void speechie_llama_backend_free(
    speechie_llama_backend_ctx_t* ctx);

#ifdef __cplusplus
}
#endif

#endif /* SPEECHIE_LLAMA_BACKEND_H */
