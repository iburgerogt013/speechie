#include "speechie_core.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

#define SPEECHIE_CHECK(expr)                                                   \
    do {                                                                       \
        if (!(expr)) {                                                         \
            std::cerr << "CHECK FAILED at " << __FILE__ << ":" << __LINE__     \
                      << ": " << #expr << std::endl;                           \
            std::exit(1);                                                      \
        }                                                                      \
    } while (0)

namespace {

void write_u16(std::ofstream& out, uint16_t v) {
    char b[2] = {static_cast<char>(v & 0xFF), static_cast<char>((v >> 8) & 0xFF)};
    out.write(b, 2);
}

void write_u32(std::ofstream& out, uint32_t v) {
    char b[4] = {
        static_cast<char>(v & 0xFF),
        static_cast<char>((v >> 8) & 0xFF),
        static_cast<char>((v >> 16) & 0xFF),
        static_cast<char>((v >> 24) & 0xFF),
    };
    out.write(b, 4);
}

void create_test_stereo_wav(const std::string& path, uint32_t sample_rate, uint32_t num_frames) {
    const uint16_t channels = 2;
    const uint16_t bits_per_sample = 16;
    const uint32_t data_size = num_frames * channels * (bits_per_sample / 8);

    std::ofstream out(path, std::ios::binary);
    out.write("RIFF", 4);
    write_u32(out, 36 + data_size);
    out.write("WAVE", 4);
    out.write("fmt ", 4);
    write_u32(out, 16);
    write_u16(out, 1);  // PCM
    write_u16(out, channels);
    write_u32(out, sample_rate);
    write_u32(out, sample_rate * channels * (bits_per_sample / 8));
    write_u16(out, channels * (bits_per_sample / 8));
    write_u16(out, bits_per_sample);
    out.write("data", 4);
    write_u32(out, data_size);

    for (uint32_t i = 0; i < num_frames; ++i) {
        const double t = static_cast<double>(i) / static_cast<double>(sample_rate);
        const int16_t sample = static_cast<int16_t>(std::sin(2.0 * 3.1415926535 * 440.0 * t) * 16000.0);
        write_u16(out, static_cast<uint16_t>(sample));
        write_u16(out, static_cast<uint16_t>(sample));
    }
}

bool file_exists(const std::string& path) {
    std::ifstream f(path, std::ios::binary);
    return f.good();
}

std::string to_lower_ascii(std::string s) {
    std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c) {
        return static_cast<char>(std::tolower(c));
    });
    return s;
}

std::string find_test_models_dir() {
    if (const char* env_dir = std::getenv("SPEECHIE_TEST_MODELS_DIR")) {
        if (std::strlen(env_dir) > 0) {
            return std::string(env_dir);
        }
    }
    const char* candidates[] = {
        "../test_models",
        "../../build/test_models",
        "build/test_models",
    };
    for (const char* c : candidates) {
        if (file_exists(std::string(c) + "/ggml-tiny-q5_1.bin") ||
            file_exists(std::string(c) + "/SmolLM2-135M-Instruct-Q4_K_M.gguf")) {
            return std::string(c);
        }
    }
    return "";
}

void test_capabilities() {
    const auto caps = speechie_get_capabilities();
    SPEECHIE_CHECK(caps.version != nullptr);
    SPEECHIE_CHECK(std::strlen(caps.version) > 0);
    std::cout << "[caps] version=" << caps.version
              << " whisper=" << caps.whisper_enabled
              << " sherpa=" << caps.sherpa_enabled
              << " llama=" << caps.llama_enabled
              << " metal=" << caps.metal_enabled
              << " vulkan=" << caps.vulkan_enabled
              << " cuda=" << caps.cuda_enabled << std::endl;
}

void test_wav_decode_and_resample() {
    const std::string path = "test_tone_48k.wav";
    create_test_stereo_wav(path, 48000, 48000);  // 1 second at 48 kHz stereo

    speechie_audio_buffer_t buf{};
    const auto st = speechie_decode_wav_file(path.c_str(), 16000, &buf);
    SPEECHIE_CHECK(st == SPEECHIE_OK);
    SPEECHIE_CHECK(buf.sample_rate == 16000);
    SPEECHIE_CHECK(buf.sample_count == 16000);
    SPEECHIE_CHECK(buf.duration_ms == 1000);
    SPEECHIE_CHECK(buf.samples != nullptr);

    // Check amplitude is non-zero and bounded
    float max_abs = 0.0f;
    for (size_t i = 0; i < buf.sample_count; ++i) {
        const float a = std::fabs(buf.samples[i]);
        if (a > max_abs) max_abs = a;
    }
    SPEECHIE_CHECK(max_abs > 0.3f && max_abs <= 1.0f);

    speechie_free_audio_buffer(&buf);
    std::remove(path.c_str());
}

void test_speaker_alignment_and_merge() {
    char t0[] = "Goedemorgen iedereen.";
    char t1[] = "Laten we beginnen.";
    char t2[] = "Prima, ik deel mijn scherm.";
    char t3[] = "Dank je wel!";

    speechie_segment_t inputs[4] = {
        {0, 1800, -1, t0},
        {2000, 3500, -1, t1},
        {3800, 6200, -1, t2},
        {6500, 7400, -1, t3},
    };

    // Raw cluster IDs intentionally non-sequential (5 and 2) to verify normalization to 0 and 1.
    speechie_speaker_interval_t ivs[3] = {
        {0, 3600, 5},
        {3700, 6300, 2},
        {6400, 7500, 5},
    };

    speechie_transcript_t aligned{};
    const auto st = speechie_align_speakers(inputs, 4, ivs, 3, 500, &aligned);
    SPEECHIE_CHECK(st == SPEECHIE_OK);
    // Segments 0 and 1 (gap 200ms <= 500ms, same speaker) must merge into 1 turn.
    SPEECHIE_CHECK(aligned.segment_count == 3);
    SPEECHIE_CHECK(aligned.segments[0].speaker_index == 0);
    SPEECHIE_CHECK(std::string(aligned.segments[0].text) == "Goedemorgen iedereen. Laten we beginnen.");
    SPEECHIE_CHECK(aligned.segments[1].speaker_index == 1);
    SPEECHIE_CHECK(std::string(aligned.segments[1].text) == "Prima, ik deel mijn scherm.");
    SPEECHIE_CHECK(aligned.segments[2].speaker_index == 0);
    SPEECHIE_CHECK(std::string(aligned.segments[2].text) == "Dank je wel!");

    speechie_free_transcript(&aligned);
}

void test_backend_error_handling() {
    const auto caps = speechie_get_capabilities();

    speechie_whisper_ctx_t* wctx = nullptr;
    const auto wst = speechie_whisper_init("/nonexistent_whisper_model.bin", false, &wctx);
    SPEECHIE_CHECK(wctx == nullptr);
    SPEECHIE_CHECK(wst == (caps.whisper_enabled ? SPEECHIE_ERR_MODEL_LOAD : SPEECHIE_ERR_BACKEND_NOT_BUILT));

    speechie_diarizer_ctx_t* dctx = nullptr;
    const auto dst = speechie_diarizer_init("/nonexistent_seg.onnx", "/nonexistent_emb.onnx", 2, &dctx);
    SPEECHIE_CHECK(dctx == nullptr);
    SPEECHIE_CHECK(dst == (caps.sherpa_enabled ? SPEECHIE_ERR_MODEL_LOAD : SPEECHIE_ERR_BACKEND_NOT_BUILT));

    speechie_llm_ctx_t* lctx = nullptr;
    const auto lst = speechie_llm_init("/nonexistent_llm.gguf", 512, 0, &lctx);
    SPEECHIE_CHECK(lctx == nullptr);
    SPEECHIE_CHECK(lst == (caps.llama_enabled ? SPEECHIE_ERR_MODEL_LOAD : SPEECHIE_ERR_BACKEND_NOT_BUILT));
}

void test_real_ai_inference_if_available() {
    const auto caps = speechie_get_capabilities();
    const std::string models_dir = find_test_models_dir();
    if (models_dir.empty()) {
        std::cout << "[ai] Test models directory not present; skipping real inference tests." << std::endl;
        return;
    }

    if (caps.whisper_enabled) {
        const std::string model_path = models_dir + "/ggml-tiny-q5_1.bin";
        const std::string wav_path = models_dir + "/jfk.wav";
        if (file_exists(model_path) && file_exists(wav_path)) {
            speechie_audio_buffer_t audio{};
            const auto dst = speechie_decode_wav_file(wav_path.c_str(), 16000, &audio);
            SPEECHIE_CHECK(dst == SPEECHIE_OK);
            SPEECHIE_CHECK(audio.sample_count > 16000);

            speechie_whisper_ctx_t* wctx = nullptr;
            const auto ist = speechie_whisper_init(model_path.c_str(), false, &wctx);
            SPEECHIE_CHECK(ist == SPEECHIE_OK);
            SPEECHIE_CHECK(wctx != nullptr);

            int progress_calls = 0;
            auto progress_cb = [](float /*p*/, void* ud) -> bool {
                ++(*static_cast<int*>(ud));
                return true;
            };

            speechie_transcript_t tr{};
            const auto tst = speechie_whisper_transcribe(
                wctx, audio.samples, audio.sample_count, "en", 2, progress_cb, &progress_calls, &tr);
            SPEECHIE_CHECK(tst == SPEECHIE_OK);
            SPEECHIE_CHECK(tr.segment_count > 0);
            SPEECHIE_CHECK(tr.detected_language != nullptr);

            std::string full_text;
            for (size_t i = 0; i < tr.segment_count; ++i) {
                if (tr.segments[i].text) {
                    if (!full_text.empty()) full_text += " ";
                    full_text += tr.segments[i].text;
                }
            }
            std::cout << "[whisper] lang=" << tr.detected_language
                      << " segments=" << tr.segment_count
                      << " progress_calls=" << progress_calls
                      << " text=\"" << full_text << "\"" << std::endl;

            const std::string lower = to_lower_ascii(full_text);
            SPEECHIE_CHECK(lower.find("country") != std::string::npos ||
                           lower.find("americans") != std::string::npos);

            speechie_free_transcript(&tr);
            speechie_whisper_free(wctx);
            speechie_free_audio_buffer(&audio);
        }
    }

    if (caps.llama_enabled) {
        std::string gguf_path = models_dir + "/SmolLM2-135M-Instruct-Q4_K_M.gguf";
        if (!file_exists(gguf_path)) {
            gguf_path = models_dir + "/qwen2.5-0.5b-instruct-q4_k_m.gguf";
        }
        if (file_exists(gguf_path)) {
            speechie_llm_ctx_t* lctx = nullptr;
            const auto ist = speechie_llm_init(gguf_path.c_str(), 1024, 0, &lctx);
            SPEECHIE_CHECK(ist == SPEECHIE_OK);
            SPEECHIE_CHECK(lctx != nullptr);

            int token_calls = 0;
            auto token_cb = [](const char* /*tok*/, void* ud) -> bool {
                ++(*static_cast<int*>(ud));
                return true;
            };

            char* response = nullptr;
            const auto gst = speechie_llm_generate(
                lctx,
                "You are a concise assistant. Reply in one short sentence.",
                "Summarize: Alice and Bob agreed to ship the offline speech app on Friday.",
                48,
                0.0f,
                token_cb,
                &token_calls,
                &response);
            SPEECHIE_CHECK(gst == SPEECHIE_OK);
            SPEECHIE_CHECK(response != nullptr);
            SPEECHIE_CHECK(std::strlen(response) > 0);
            SPEECHIE_CHECK(token_calls > 0);
            std::cout << "[llama] tokens=" << token_calls
                      << " response=\"" << response << "\"" << std::endl;

            speechie_free_string(response);
            speechie_llm_free(lctx);
        }
    }
}

}  // namespace

int main() {
    test_capabilities();
    test_wav_decode_and_resample();
    test_speaker_alignment_and_merge();
    test_backend_error_handling();
    test_real_ai_inference_if_available();
    std::cout << "All speechie_core C++ tests passed!" << std::endl;
    return 0;
}
