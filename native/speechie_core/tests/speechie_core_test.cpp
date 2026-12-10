#include "speechie_core.h"

#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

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

void test_capabilities() {
    const auto caps = speechie_get_capabilities();
    assert(caps.version != nullptr);
    assert(std::strlen(caps.version) > 0);
}

void test_wav_decode_and_resample() {
    const std::string path = "test_tone_48k.wav";
    create_test_stereo_wav(path, 48000, 48000);  // 1 second at 48 kHz stereo

    speechie_audio_buffer_t buf{};
    const auto st = speechie_decode_wav_file(path.c_str(), 16000, &buf);
    assert(st == SPEECHIE_OK);
    assert(buf.sample_rate == 16000);
    assert(buf.sample_count == 16000);
    assert(buf.duration_ms == 1000);
    assert(buf.samples != nullptr);

    // Check amplitude is non-zero and bounded
    float max_abs = 0.0f;
    for (size_t i = 0; i < buf.sample_count; ++i) {
        const float a = std::fabs(buf.samples[i]);
        if (a > max_abs) max_abs = a;
    }
    assert(max_abs > 0.3f && max_abs <= 1.0f);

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
    assert(st == SPEECHIE_OK);
    // Segments 0 and 1 (gap 200ms <= 500ms, same speaker) must merge into 1 turn.
    assert(aligned.segment_count == 3);
    assert(aligned.segments[0].speaker_index == 0);
    assert(std::string(aligned.segments[0].text) == "Goedemorgen iedereen. Laten we beginnen.");
    assert(aligned.segments[1].speaker_index == 1);
    assert(std::string(aligned.segments[1].text) == "Prima, ik deel mijn scherm.");
    assert(aligned.segments[2].speaker_index == 0);
    assert(std::string(aligned.segments[2].text) == "Dank je wel!");

    speechie_free_transcript(&aligned);
}

}  // namespace

int main() {
    test_capabilities();
    test_wav_decode_and_resample();
    test_speaker_alignment_and_merge();
    std::cout << "All speechie_core C++ tests passed!" << std::endl;
    return 0;
}
