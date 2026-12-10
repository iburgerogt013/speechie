#include "speechie_core.h"

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <string>
#include <unordered_map>
#include <vector>

namespace {

char* dup_cstr(const std::string& s) {
    char* out = static_cast<char*>(std::malloc(s.size() + 1));
    if (out) {
        std::memcpy(out, s.c_str(), s.size() + 1);
    }
    return out;
}

int64_t interval_overlap(int64_t a_start, int64_t a_end, int64_t b_start, int64_t b_end) {
    const int64_t start = std::max(a_start, b_start);
    const int64_t end = std::min(a_end, b_end);
    return end > start ? (end - start) : 0;
}

int64_t interval_distance(int64_t a_start, int64_t a_end, int64_t b_start, int64_t b_end) {
    if (a_end < b_start) {
        return b_start - a_end;
    }
    if (b_end < a_start) {
        return a_start - b_end;
    }
    return 0;
}

}  // namespace

extern "C" {

speechie_status_t speechie_align_speakers(
    const speechie_segment_t* input_segments,
    size_t input_segment_count,
    const speechie_speaker_interval_t* speaker_intervals,
    size_t speaker_interval_count,
    int64_t max_merge_gap_ms,
    speechie_transcript_t* out_aligned) {
    if (!out_aligned) {
        return SPEECHIE_ERR_INVALID_ARG;
    }
    std::memset(out_aligned, 0, sizeof(*out_aligned));

    if (!input_segments || input_segment_count == 0) {
        return SPEECHIE_OK;
    }

    struct WorkSeg {
        int64_t start_ms;
        int64_t end_ms;
        int32_t speaker_index;
        std::string text;
    };

    std::unordered_map<int32_t, int32_t> speaker_remap;
    int32_t next_speaker_id = 0;

    auto normalize_speaker = [&](int32_t raw_id) -> int32_t {
        if (raw_id < 0) {
            return -1;
        }
        auto it = speaker_remap.find(raw_id);
        if (it != speaker_remap.end()) {
            return it->second;
        }
        const int32_t assigned = next_speaker_id++;
        speaker_remap.emplace(raw_id, assigned);
        return assigned;
    };

    std::vector<WorkSeg> merged;
    merged.reserve(input_segment_count);

    for (size_t i = 0; i < input_segment_count; ++i) {
        const auto& seg = input_segments[i];
        int32_t raw_speaker = seg.speaker_index;

        if (speaker_intervals && speaker_interval_count > 0) {
            std::unordered_map<int32_t, int64_t> overlap_by_speaker;
            for (size_t j = 0; j < speaker_interval_count; ++j) {
                const auto& iv = speaker_intervals[j];
                const int64_t ov = interval_overlap(seg.start_ms, seg.end_ms, iv.start_ms, iv.end_ms);
                if (ov > 0) {
                    overlap_by_speaker[iv.speaker_index] += ov;
                }
            }

            if (!overlap_by_speaker.empty()) {
                int64_t best_ov = -1;
                int32_t best_spk = -1;
                for (const auto& kv : overlap_by_speaker) {
                    if (kv.second > best_ov || (kv.second == best_ov && kv.first < best_spk)) {
                        best_ov = kv.second;
                        best_spk = kv.first;
                    }
                }
                raw_speaker = best_spk;
            } else {
                // Fallback to nearest speaker interval if short utterance falls in a small gap.
                int64_t min_dist = std::numeric_limits<int64_t>::max();
                int32_t nearest_spk = -1;
                for (size_t j = 0; j < speaker_interval_count; ++j) {
                    const auto& iv = speaker_intervals[j];
                    const int64_t d = interval_distance(seg.start_ms, seg.end_ms, iv.start_ms, iv.end_ms);
                    if (d < min_dist) {
                        min_dist = d;
                        nearest_spk = iv.speaker_index;
                    }
                }
                raw_speaker = nearest_spk;
            }
        }

        const int32_t norm_speaker = normalize_speaker(raw_speaker);
        std::string text = seg.text ? seg.text : "";

        if (!merged.empty() &&
            max_merge_gap_ms >= 0 &&
            merged.back().speaker_index == norm_speaker &&
            (seg.start_ms - merged.back().end_ms) <= max_merge_gap_ms) {
            merged.back().end_ms = std::max(merged.back().end_ms, seg.end_ms);
            if (!text.empty()) {
                if (!merged.back().text.empty() && merged.back().text.back() != ' ' && text.front() != ' ') {
                    merged.back().text.push_back(' ');
                }
                merged.back().text += text;
            }
        } else {
            merged.push_back(WorkSeg{seg.start_ms, seg.end_ms, norm_speaker, std::move(text)});
        }
    }

    auto* out_segs = static_cast<speechie_segment_t*>(
        std::calloc(merged.size(), sizeof(speechie_segment_t)));
    if (!out_segs) {
        return SPEECHIE_ERR_OUT_OF_MEMORY;
    }

    for (size_t i = 0; i < merged.size(); ++i) {
        out_segs[i].start_ms = merged[i].start_ms;
        out_segs[i].end_ms = merged[i].end_ms;
        out_segs[i].speaker_index = merged[i].speaker_index;
        out_segs[i].text = dup_cstr(merged[i].text);
        if (!out_segs[i].text) {
            out_aligned->segments = out_segs;
            out_aligned->segment_count = i;
            speechie_free_transcript(out_aligned);
            return SPEECHIE_ERR_OUT_OF_MEMORY;
        }
    }

    out_aligned->segments = out_segs;
    out_aligned->segment_count = merged.size();
    return SPEECHIE_OK;
}

}  // extern "C"
