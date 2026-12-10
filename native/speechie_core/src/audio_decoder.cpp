#include "speechie_core.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <vector>

namespace {

uint16_t read_u16_le(const uint8_t* p) {
    return static_cast<uint16_t>(p[0]) | (static_cast<uint16_t>(p[1]) << 8);
}

uint32_t read_u32_le(const uint8_t* p) {
    return static_cast<uint32_t>(p[0]) |
           (static_cast<uint32_t>(p[1]) << 8) |
           (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}

int32_t read_i24_le(const uint8_t* p) {
    int32_t v = static_cast<int32_t>(p[0]) |
                (static_cast<int32_t>(p[1]) << 8) |
                (static_cast<int32_t>(p[2]) << 16);
    if (v & 0x800000) {
        v |= ~0xFFFFFF;
    }
    return v;
}

}  // namespace

extern "C" {

speechie_status_t speechie_resample_mono_f32(
    const float* input_samples,
    size_t input_count,
    int32_t input_rate,
    int32_t target_rate,
    speechie_audio_buffer_t* out_buffer) {
    if (!out_buffer || input_rate <= 0 || target_rate <= 0) {
        return SPEECHIE_ERR_INVALID_ARG;
    }
    std::memset(out_buffer, 0, sizeof(*out_buffer));

    if (!input_samples || input_count == 0) {
        out_buffer->sample_rate = target_rate;
        return SPEECHIE_OK;
    }

    size_t out_count = input_count;
    if (input_rate != target_rate) {
        const double ratio = static_cast<double>(target_rate) / static_cast<double>(input_rate);
        out_count = std::max<size_t>(1, static_cast<size_t>(std::llround(input_count * ratio)));
    }

    float* dst = static_cast<float*>(std::malloc(out_count * sizeof(float)));
    if (!dst) {
        return SPEECHIE_ERR_OUT_OF_MEMORY;
    }

    if (input_rate == target_rate) {
        std::memcpy(dst, input_samples, out_count * sizeof(float));
    } else {
        const double step = static_cast<double>(input_rate) / static_cast<double>(target_rate);
        for (size_t i = 0; i < out_count; ++i) {
            const double pos = static_cast<double>(i) * step;
            const size_t idx0 = std::min(static_cast<size_t>(pos), input_count - 1);
            const size_t idx1 = std::min(idx0 + 1, input_count - 1);
            const float frac = static_cast<float>(pos - static_cast<double>(idx0));
            dst[i] = input_samples[idx0] * (1.0f - frac) + input_samples[idx1] * frac;
        }
    }

    out_buffer->samples = dst;
    out_buffer->sample_count = out_count;
    out_buffer->sample_rate = target_rate;
    out_buffer->duration_ms = static_cast<int64_t>(
        std::llround((static_cast<double>(out_count) * 1000.0) / static_cast<double>(target_rate)));
    return SPEECHIE_OK;
}

speechie_status_t speechie_decode_wav_file(
    const char* file_path,
    int32_t target_sample_rate,
    speechie_audio_buffer_t* out_buffer) {
    if (!file_path || !out_buffer || target_sample_rate <= 0) {
        return SPEECHIE_ERR_INVALID_ARG;
    }
    std::memset(out_buffer, 0, sizeof(*out_buffer));

    std::ifstream file(file_path, std::ios::binary | std::ios::ate);
    if (!file) {
        return SPEECHIE_ERR_IO;
    }
    const std::streamsize file_size = file.tellg();
    if (file_size < 44) {
        return SPEECHIE_ERR_UNSUPPORTED_FORMAT;
    }
    file.seekg(0, std::ios::beg);

    std::vector<uint8_t> bytes(static_cast<size_t>(file_size));
    if (!file.read(reinterpret_cast<char*>(bytes.data()), file_size)) {
        return SPEECHIE_ERR_IO;
    }

    if (std::memcmp(bytes.data(), "RIFF", 4) != 0 ||
        std::memcmp(bytes.data() + 8, "WAVE", 4) != 0) {
        return SPEECHIE_ERR_UNSUPPORTED_FORMAT;
    }

    uint16_t audio_format = 0;
    uint16_t num_channels = 0;
    uint32_t sample_rate = 0;
    uint16_t bits_per_sample = 0;
    bool has_fmt = false;

    const uint8_t* data_ptr = nullptr;
    uint32_t data_size = 0;

    size_t offset = 12;
    while (offset + 8 <= bytes.size()) {
        const uint8_t* chunk = bytes.data() + offset;
        const uint32_t chunk_size = read_u32_le(chunk + 4);
        const size_t payload_offset = offset + 8;
        if (payload_offset + chunk_size > bytes.size()) {
            break;
        }

        if (std::memcmp(chunk, "fmt ", 4) == 0 && chunk_size >= 16) {
            const uint8_t* fmt = bytes.data() + payload_offset;
            audio_format = read_u16_le(fmt + 0);
            num_channels = read_u16_le(fmt + 2);
            sample_rate = read_u32_le(fmt + 4);
            bits_per_sample = read_u16_le(fmt + 14);
            has_fmt = true;
        } else if (std::memcmp(chunk, "data", 4) == 0) {
            data_ptr = bytes.data() + payload_offset;
            data_size = chunk_size;
        }

        offset = payload_offset + chunk_size + (chunk_size & 1u);
    }

    if (!has_fmt || !data_ptr || num_channels == 0 || sample_rate == 0) {
        return SPEECHIE_ERR_UNSUPPORTED_FORMAT;
    }

    // 1 = PCM integer, 3 = IEEE 754 float
    const bool is_pcm = (audio_format == 1);
    const bool is_float = (audio_format == 3 && bits_per_sample == 32);
    if (!is_pcm && !is_float) {
        return SPEECHIE_ERR_UNSUPPORTED_FORMAT;
    }
    if (is_pcm && bits_per_sample != 8 && bits_per_sample != 16 &&
        bits_per_sample != 24 && bits_per_sample != 32) {
        return SPEECHIE_ERR_UNSUPPORTED_FORMAT;
    }

    const size_t bytes_per_sample = bits_per_sample / 8;
    const size_t frame_size = bytes_per_sample * num_channels;
    if (frame_size == 0) {
        return SPEECHIE_ERR_UNSUPPORTED_FORMAT;
    }
    const size_t frame_count = data_size / frame_size;

    std::vector<float> mono(frame_count, 0.0f);
    for (size_t f = 0; f < frame_count; ++f) {
        float acc = 0.0f;
        for (uint16_t c = 0; c < num_channels; ++c) {
            const uint8_t* sp = data_ptr + f * frame_size + c * bytes_per_sample;
            float sample = 0.0f;
            if (is_float) {
                std::memcpy(&sample, sp, sizeof(float));
            } else if (bits_per_sample == 8) {
                sample = (static_cast<float>(sp[0]) - 128.0f) / 128.0f;
            } else if (bits_per_sample == 16) {
                const int16_t v = static_cast<int16_t>(read_u16_le(sp));
                sample = static_cast<float>(v) / 32768.0f;
            } else if (bits_per_sample == 24) {
                const int32_t v = read_i24_le(sp);
                sample = static_cast<float>(v) / 8388608.0f;
            } else if (bits_per_sample == 32) {
                const int32_t v = static_cast<int32_t>(read_u32_le(sp));
                sample = static_cast<float>(static_cast<double>(v) / 2147483648.0);
            }
            acc += std::clamp(sample, -1.0f, 1.0f);
        }
        mono[f] = acc / static_cast<float>(num_channels);
    }

    return speechie_resample_mono_f32(
        mono.data(),
        mono.size(),
        static_cast<int32_t>(sample_rate),
        target_sample_rate,
        out_buffer);
}

void speechie_free_audio_buffer(speechie_audio_buffer_t* buffer) {
    if (!buffer) {
        return;
    }
    std::free(buffer->samples);
    buffer->samples = nullptr;
    buffer->sample_count = 0;
    buffer->sample_rate = 0;
    buffer->duration_ms = 0;
}

}  // extern "C"
