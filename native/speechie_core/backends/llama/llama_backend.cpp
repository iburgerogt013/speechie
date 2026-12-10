#include "llama_backend.h"
#include "llama.h"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

namespace {

void quiet_llama_log(enum ggml_log_level level, const char* text, void* /*user_data*/) {
    if (level >= GGML_LOG_LEVEL_ERROR && text) {
        std::fputs(text, stderr);
    }
}

void ensure_llama_backend_initialized() {
    static std::once_flag once;
    std::call_once(once, []() {
        llama_log_set(quiet_llama_log, nullptr);
        llama_backend_init();
    });
}

char* alloc_cstr(const std::string& s, speechie_llama_alloc_fn alloc_fn) {
    void* raw = alloc_fn ? alloc_fn(s.size() + 1) : std::malloc(s.size() + 1);
    char* out = static_cast<char*>(raw);
    if (out) {
        std::memcpy(out, s.c_str(), s.size() + 1);
    }
    return out;
}

std::string format_chat_prompt(
    const llama_model* model,
    const char* system_prompt_utf8,
    const char* user_prompt_utf8) {
    std::vector<llama_chat_message> messages;
    if (system_prompt_utf8 && std::strlen(system_prompt_utf8) > 0) {
        messages.push_back({"system", system_prompt_utf8});
    }
    messages.push_back({"user", user_prompt_utf8});

    const char* tmpl = llama_model_chat_template(model, nullptr);
    if (tmpl && std::strlen(tmpl) > 0) {
        int32_t needed = llama_chat_apply_template(
            tmpl, messages.data(), messages.size(), true, nullptr, 0);
        if (needed > 0) {
            std::string formatted(static_cast<size_t>(needed) + 1, '\0');
            int32_t written = llama_chat_apply_template(
                tmpl, messages.data(), messages.size(), true, formatted.data(),
                static_cast<int32_t>(formatted.size()));
            if (written > 0) {
                formatted.resize(static_cast<size_t>(written));
                return formatted;
            }
        }
    }

    // Fallback ChatML format for models without an embedded template.
    std::string prompt;
    if (system_prompt_utf8 && std::strlen(system_prompt_utf8) > 0) {
        prompt += "<|im_start|>system\n";
        prompt += system_prompt_utf8;
        prompt += "<|im_end|>\n";
    }
    prompt += "<|im_start|>user\n";
    prompt += user_prompt_utf8;
    prompt += "<|im_end|>\n<|im_start|>assistant\n";
    return prompt;
}

}  // namespace

struct speechie_llama_backend_ctx {
    llama_model* model = nullptr;
    llama_context* ctx = nullptr;
    int32_t n_ctx = 4096;
};

extern "C" {

speechie_status_t speechie_llama_backend_init(
    const char* model_path,
    int32_t n_ctx,
    int32_t n_gpu_layers,
    speechie_llama_backend_ctx_t** out_ctx) {
    if (!model_path || !out_ctx) {
        return SPEECHIE_ERR_INVALID_ARG;
    }
    *out_ctx = nullptr;
    ensure_llama_backend_initialized();

    llama_model_params mparams = llama_model_default_params();
    mparams.n_gpu_layers = n_gpu_layers;

    llama_model* model = llama_model_load_from_file(model_path, mparams);
    if (!model && n_gpu_layers != 0) {
        // Automatic graceful fallback to CPU if GPU offload fails.
        mparams.n_gpu_layers = 0;
        model = llama_model_load_from_file(model_path, mparams);
    }
    if (!model) {
        return SPEECHIE_ERR_MODEL_LOAD;
    }

    llama_context_params cparams = llama_context_default_params();
    cparams.n_ctx = n_ctx > 0 ? static_cast<uint32_t>(n_ctx) : 4096u;
    cparams.n_batch = std::min<uint32_t>(cparams.n_ctx, 512u);

    llama_context* ctx = llama_init_from_model(model, cparams);
    if (!ctx) {
        llama_model_free(model);
        return SPEECHIE_ERR_MODEL_LOAD;
    }

    auto* wrapper = new (std::nothrow) speechie_llama_backend_ctx();
    if (!wrapper) {
        llama_free(ctx);
        llama_model_free(model);
        return SPEECHIE_ERR_OUT_OF_MEMORY;
    }
    wrapper->model = model;
    wrapper->ctx = ctx;
    wrapper->n_ctx = static_cast<int32_t>(cparams.n_ctx);
    *out_ctx = wrapper;
    return SPEECHIE_OK;
}

speechie_status_t speechie_llama_backend_generate(
    speechie_llama_backend_ctx_t* ctx,
    const char* system_prompt_utf8,
    const char* user_prompt_utf8,
    int32_t max_tokens,
    float temperature,
    speechie_token_cb token_cb,
    void* user_data,
    speechie_llama_alloc_fn alloc_fn,
    char** out_full_response_utf8) {
    if (!ctx || !ctx->model || !ctx->ctx || !user_prompt_utf8 || !out_full_response_utf8) {
        return SPEECHIE_ERR_INVALID_ARG;
    }
    *out_full_response_utf8 = nullptr;

    const llama_vocab* vocab = llama_model_get_vocab(ctx->model);
    const std::string prompt = format_chat_prompt(ctx->model, system_prompt_utf8, user_prompt_utf8);

    const bool add_special = llama_vocab_get_add_bos(vocab);
    const int n_prompt = -llama_tokenize(
        vocab, prompt.c_str(), static_cast<int32_t>(prompt.size()), nullptr, 0, add_special, true);
    if (n_prompt <= 0) {
        return SPEECHIE_ERR_INFERENCE;
    }

    std::vector<llama_token> prompt_tokens(static_cast<size_t>(n_prompt));
    if (llama_tokenize(
            vocab, prompt.c_str(), static_cast<int32_t>(prompt.size()),
            prompt_tokens.data(), n_prompt, add_special, true) < 0) {
        return SPEECHIE_ERR_INFERENCE;
    }

    // Ensure prompt fits within context window leaving room for generation.
    if (static_cast<int32_t>(prompt_tokens.size()) >= ctx->n_ctx) {
        prompt_tokens.resize(static_cast<size_t>(std::max<int32_t>(1, ctx->n_ctx - 16)));
    }

    llama_memory_clear(llama_get_memory(ctx->ctx), true);

    // Decode prompt in n_batch-sized chunks so long prompts never overflow batch capacity.
    const size_t batch_cap = std::max<size_t>(1, static_cast<size_t>(llama_n_batch(ctx->ctx)));
    for (size_t offset = 0; offset < prompt_tokens.size(); offset += batch_cap) {
        const int32_t chunk = static_cast<int32_t>(std::min(batch_cap, prompt_tokens.size() - offset));
        llama_batch batch = llama_batch_get_one(prompt_tokens.data() + offset, chunk);
        if (llama_decode(ctx->ctx, batch) != 0) {
            return SPEECHIE_ERR_INFERENCE;
        }
    }

    auto sparams = llama_sampler_chain_default_params();
    llama_sampler* sampler = llama_sampler_chain_init(sparams);
    if (temperature <= 0.0f) {
        llama_sampler_chain_add(sampler, llama_sampler_init_greedy());
    } else {
        llama_sampler_chain_add(sampler, llama_sampler_init_top_p(0.9f, 1));
        llama_sampler_chain_add(sampler, llama_sampler_init_temp(temperature));
        llama_sampler_chain_add(sampler, llama_sampler_init_dist(LLAMA_DEFAULT_SEED));
    }

    std::string output;
    const int32_t remaining_ctx = std::max<int32_t>(
        1, ctx->n_ctx - static_cast<int32_t>(prompt_tokens.size()));
    const int32_t requested = max_tokens > 0 ? max_tokens : 1024;
    const int32_t limit = std::min(requested, remaining_ctx);

    for (int32_t i = 0; i < limit; ++i) {
        const llama_token token = llama_sampler_sample(sampler, ctx->ctx, -1);
        if (llama_vocab_is_eog(vocab, token)) {
            break;
        }

        char piece[256];
        int32_t n_piece = llama_token_to_piece(vocab, token, piece, sizeof(piece), 0, false);
        std::string tok_str;
        if (n_piece > 0) {
            tok_str.assign(piece, static_cast<size_t>(n_piece));
        } else if (n_piece < 0) {
            std::vector<char> big(static_cast<size_t>(-n_piece));
            n_piece = llama_token_to_piece(
                vocab, token, big.data(), static_cast<int32_t>(big.size()), 0, false);
            if (n_piece > 0) {
                tok_str.assign(big.data(), static_cast<size_t>(n_piece));
            }
        }

        if (!tok_str.empty()) {
            output += tok_str;
            if (token_cb && !token_cb(tok_str.c_str(), user_data)) {
                llama_sampler_free(sampler);
                *out_full_response_utf8 = alloc_cstr(output, alloc_fn);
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
    *out_full_response_utf8 = alloc_cstr(output, alloc_fn);
    return SPEECHIE_OK;
}

void speechie_llama_backend_free(speechie_llama_backend_ctx_t* ctx) {
    if (!ctx) {
        return;
    }
    if (ctx->ctx) {
        llama_free(ctx->ctx);
    }
    if (ctx->model) {
        llama_model_free(ctx->model);
    }
    delete ctx;
}

}  // extern "C"
