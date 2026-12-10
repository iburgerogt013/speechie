#include "loopback_channel.h"

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif

#include <windows.h>
#include <audioclient.h>
#include <mmdeviceapi.h>
#include <ksmedia.h>
#include <objbase.h>

#ifdef _MSC_VER
#pragma comment(lib, "ole32.lib")
#endif

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace {

constexpr char kDesktopAudioChannelName[] = "org.speechie.speechie/desktop_audio";
constexpr uint32_t kDefaultSampleRate = 16000;
constexpr uint16_t kDefaultChannels = 1;
constexpr uint16_t kBitsPerSample = 16;

// Lightweight RAII smart pointer for COM interfaces.
template <typename T>
class ScopedComPtr {
 public:
  ScopedComPtr() = default;
  ~ScopedComPtr() { Reset(); }

  ScopedComPtr(const ScopedComPtr&) = delete;
  ScopedComPtr& operator=(const ScopedComPtr&) = delete;

  T** Put() {
    Reset();
    return &ptr_;
  }

  void** PutVoid() {
    Reset();
    return reinterpret_cast<void**>(&ptr_);
  }

  T* Get() const { return ptr_; }
  T* operator->() const { return ptr_; }
  explicit operator bool() const { return ptr_ != nullptr; }

  void Reset() {
    if (ptr_ != nullptr) {
      ptr_->Release();
      ptr_ = nullptr;
    }
  }

 private:
  T* ptr_ = nullptr;
};

struct ScopedCoTaskMemWaveFormat {
  WAVEFORMATEX* ptr = nullptr;
  ~ScopedCoTaskMemWaveFormat() {
    if (ptr != nullptr) {
      CoTaskMemFree(ptr);
    }
  }
};

struct ScopedComInit {
  HRESULT hr = E_FAIL;
  explicit ScopedComInit(DWORD coinit = COINIT_MULTITHREADED) {
    hr = CoInitializeEx(nullptr, coinit);
  }
  ~ScopedComInit() {
    if (SUCCEEDED(hr)) {
      CoUninitialize();
    }
  }
  bool Ok() const { return SUCCEEDED(hr) || hr == RPC_E_CHANGED_MODE; }
};

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return {};
  const int needed = MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  if (needed <= 0) return {};
  std::wstring wide(static_cast<size_t>(needed), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                      wide.data(), needed);
  return wide;
}

void WriteLe16(uint8_t* dst, uint16_t v) {
  dst[0] = static_cast<uint8_t>(v & 0xFF);
  dst[1] = static_cast<uint8_t>((v >> 8) & 0xFF);
}

void WriteLe32(uint8_t* dst, uint32_t v) {
  dst[0] = static_cast<uint8_t>(v & 0xFF);
  dst[1] = static_cast<uint8_t>((v >> 8) & 0xFF);
  dst[2] = static_cast<uint8_t>((v >> 16) & 0xFF);
  dst[3] = static_cast<uint8_t>((v >> 24) & 0xFF);
}

void BuildWavHeader(uint8_t header[44], uint32_t sample_rate, uint16_t channels,
                    uint32_t data_bytes) {
  const uint16_t block_align =
      static_cast<uint16_t>(channels * (kBitsPerSample / 8));
  const uint32_t byte_rate = sample_rate * block_align;
  const uint32_t riff_size = 36 + data_bytes;

  std::memcpy(header + 0, "RIFF", 4);
  WriteLe32(header + 4, riff_size);
  std::memcpy(header + 8, "WAVE", 4);
  std::memcpy(header + 12, "fmt ", 4);
  WriteLe32(header + 16, 16);  // PCM fmt chunk size
  WriteLe16(header + 20, 1);   // AudioFormat = 1 (PCM)
  WriteLe16(header + 22, channels);
  WriteLe32(header + 24, sample_rate);
  WriteLe32(header + 28, byte_rate);
  WriteLe16(header + 32, block_align);
  WriteLe16(header + 34, kBitsPerSample);
  std::memcpy(header + 36, "data", 4);
  WriteLe32(header + 40, data_bytes);
}

enum class InputSampleEncoding {
  kFloat32,
  kInt16,
  kInt32,
  kUnsupported,
};

InputSampleEncoding DetectEncoding(const WAVEFORMATEX* fmt) {
  if (fmt == nullptr) return InputSampleEncoding::kUnsupported;
  if (fmt->wFormatTag == WAVE_FORMAT_IEEE_FLOAT && fmt->wBitsPerSample == 32) {
    return InputSampleEncoding::kFloat32;
  }
  if (fmt->wFormatTag == WAVE_FORMAT_PCM) {
    if (fmt->wBitsPerSample == 16) return InputSampleEncoding::kInt16;
    if (fmt->wBitsPerSample == 32) return InputSampleEncoding::kInt32;
  }
  if (fmt->wFormatTag == WAVE_FORMAT_EXTENSIBLE &&
      fmt->cbSize >= (sizeof(WAVEFORMATEXTENSIBLE) - sizeof(WAVEFORMATEX))) {
    const auto* ext = reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(fmt);
    if (IsEqualGUID(ext->SubFormat, KSDATAFORMAT_SUBTYPE_IEEE_FLOAT) &&
        fmt->wBitsPerSample == 32) {
      return InputSampleEncoding::kFloat32;
    }
    if (IsEqualGUID(ext->SubFormat, KSDATAFORMAT_SUBTYPE_PCM)) {
      if (fmt->wBitsPerSample == 16) return InputSampleEncoding::kInt16;
      if (fmt->wBitsPerSample == 32) return InputSampleEncoding::kInt32;
    }
  }
  return InputSampleEncoding::kUnsupported;
}

inline int16_t FloatToInt16(float sample) {
  const float clamped = std::clamp(sample, -1.0f, 1.0f);
  const float scaled = clamped >= 0.0f ? clamped * 32767.0f : clamped * 32768.0f;
  return static_cast<int16_t>(std::lround(scaled));
}

// Streaming linear resampler from WASAPI mix sample rate to 16 kHz mono PCM16.
class StreamingLinearResampler {
 public:
  StreamingLinearResampler(uint32_t source_rate, uint32_t target_rate)
      : step_(static_cast<double>(source_rate) /
              static_cast<double>(target_rate)) {}

  void Process(const std::vector<float>& mono_in,
               std::vector<int16_t>* pcm_out) {
    pcm_out->clear();
    if (mono_in.empty()) return;

    if (!has_prev_) {
      prev_sample_ = mono_in[0];
      has_prev_ = true;
    }

    const size_t n = mono_in.size();
    while (phase_ < static_cast<double>(n)) {
      float s0 = 0.0f;
      float s1 = 0.0f;
      double frac = 0.0;

      if (phase_ < 0.0) {
        s0 = prev_sample_;
        s1 = mono_in[0];
        frac = phase_ + 1.0;
      } else {
        const size_t idx0 = static_cast<size_t>(phase_);
        const size_t idx1 = std::min(idx0 + 1, n - 1);
        s0 = mono_in[idx0];
        s1 = mono_in[idx1];
        frac = phase_ - static_cast<double>(idx0);
      }

      const float interp =
          static_cast<float>(s0 * (1.0 - frac) + s1 * frac);
      pcm_out->push_back(FloatToInt16(interp));
      phase_ += step_;
    }

    prev_sample_ = mono_in.back();
    phase_ -= static_cast<double>(n);
  }

 private:
  double step_ = 1.0;
  double phase_ = 0.0;
  float prev_sample_ = 0.0f;
  bool has_prev_ = false;
};

class WasapiLoopbackRecorder {
 public:
  WasapiLoopbackRecorder() = default;
  ~WasapiLoopbackRecorder() { StopInternal(/*delete_file=*/false); }

  bool IsSupported() const {
    ScopedComInit com(COINIT_MULTITHREADED);
    if (!com.Ok()) return false;

    ScopedComPtr<IMMDeviceEnumerator> enumerator;
    HRESULT hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                  CLSCTX_ALL, __uuidof(IMMDeviceEnumerator),
                                  enumerator.PutVoid());
    if (FAILED(hr) || !enumerator) return false;

    ScopedComPtr<IMMDevice> device;
    hr = enumerator->GetDefaultAudioEndpoint(eRender, eConsole, device.Put());
    return SUCCEEDED(hr) && static_cast<bool>(device);
  }

  bool Start(const std::string& output_path, uint32_t target_sample_rate,
             std::string* out_error) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (is_capturing_) {
      if (out_error) *out_error = "WASAPI loopback capture is already active.";
      return false;
    }

    output_path_ = output_path;
    target_sample_rate_ =
        target_sample_rate > 0 ? target_sample_rate : kDefaultSampleRate;
    stop_requested_.store(false);
    capture_error_.clear();

    std::atomic<bool> init_done{false};
    std::atomic<bool> init_ok{false};

    worker_ = std::thread([this, &init_done, &init_ok]() {
      CaptureLoop(&init_done, &init_ok);
    });

    while (!init_done.load()) {
      std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }

    if (!init_ok.load()) {
      if (worker_.joinable()) {
        worker_.join();
      }
      if (out_error) {
        *out_error = capture_error_.empty()
                         ? "Failed to initialize WASAPI loopback."
                         : capture_error_;
      }
      output_path_.clear();
      return false;
    }

    is_capturing_ = true;
    return true;
  }

  std::string Stop() { return StopInternal(/*delete_file=*/false); }

  void Cancel() { StopInternal(/*delete_file=*/true); }

 private:
  std::string StopInternal(bool delete_file) {
    std::string finished_path;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      stop_requested_.store(true);
      if (worker_.joinable()) {
        worker_.join();
      }
      finished_path = output_path_;
      output_path_.clear();
      is_capturing_ = false;
    }

    if (delete_file && !finished_path.empty()) {
      std::error_code ec;
      std::filesystem::remove(std::filesystem::path(Utf8ToWide(finished_path)),
                              ec);
      return {};
    }
    return finished_path;
  }

  void CaptureLoop(std::atomic<bool>* init_done, std::atomic<bool>* init_ok) {
    ScopedComInit com(COINIT_MULTITHREADED);
    if (!com.Ok()) {
      capture_error_ = "CoInitializeEx failed for WASAPI capture thread.";
      init_done->store(true);
      return;
    }

    ScopedComPtr<IMMDeviceEnumerator> enumerator;
    HRESULT hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                  CLSCTX_ALL, __uuidof(IMMDeviceEnumerator),
                                  enumerator.PutVoid());
    if (FAILED(hr) || !enumerator) {
      capture_error_ = "Could not create IMMDeviceEnumerator.";
      init_done->store(true);
      return;
    }

    ScopedComPtr<IMMDevice> device;
    hr = enumerator->GetDefaultAudioEndpoint(eRender, eConsole, device.Put());
    if (FAILED(hr) || !device) {
      capture_error_ = "No default Windows audio render device found.";
      init_done->store(true);
      return;
    }

    ScopedComPtr<IAudioClient> audio_client;
    hr = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                          audio_client.PutVoid());
    if (FAILED(hr) || !audio_client) {
      capture_error_ = "Failed to activate IAudioClient.";
      init_done->store(true);
      return;
    }

    ScopedCoTaskMemWaveFormat mix_format;
    hr = audio_client->GetMixFormat(&mix_format.ptr);
    if (FAILED(hr) || mix_format.ptr == nullptr) {
      capture_error_ = "Failed to query WASAPI mix format.";
      init_done->store(true);
      return;
    }

    const InputSampleEncoding encoding = DetectEncoding(mix_format.ptr);
    if (encoding == InputSampleEncoding::kUnsupported ||
        mix_format.ptr->nChannels == 0 ||
        mix_format.ptr->nSamplesPerSec == 0) {
      capture_error_ = "Unsupported WASAPI mix format.";
      init_done->store(true);
      return;
    }

    // 200 ms shared-mode loopback buffer (in 100-nanosecond units).
    constexpr REFERENCE_TIME kBufferDuration = 2000000;
    hr = audio_client->Initialize(AUDCLNT_SHAREMODE_SHARED,
                                  AUDCLNT_STREAMFLAGS_LOOPBACK, kBufferDuration,
                                  0, mix_format.ptr, nullptr);
    if (FAILED(hr)) {
      capture_error_ = "IAudioClient::Initialize(LOOPBACK) failed.";
      init_done->store(true);
      return;
    }

    ScopedComPtr<IAudioCaptureClient> capture_client;
    hr = audio_client->GetService(__uuidof(IAudioCaptureClient),
                                  capture_client.PutVoid());
    if (FAILED(hr) || !capture_client) {
      capture_error_ = "Failed to acquire IAudioCaptureClient.";
      init_done->store(true);
      return;
    }

    const std::filesystem::path fs_path(Utf8ToWide(output_path_));
    if (fs_path.has_parent_path()) {
      std::error_code ec;
      std::filesystem::create_directories(fs_path.parent_path(), ec);
    }

    std::ofstream wav_file(fs_path, std::ios::binary | std::ios::trunc);
    if (!wav_file.is_open()) {
      capture_error_ = "Unable to open output WAV file for writing.";
      init_done->store(true);
      return;
    }

    uint8_t header[44];
    BuildWavHeader(header, target_sample_rate_, kDefaultChannels, 0);
    wav_file.write(reinterpret_cast<const char*>(header), sizeof(header));

    hr = audio_client->Start();
    if (FAILED(hr)) {
      capture_error_ = "IAudioClient::Start() failed.";
      wav_file.close();
      init_done->store(true);
      return;
    }

    init_ok->store(true);
    init_done->store(true);

    const uint16_t src_channels = mix_format.ptr->nChannels;
    const uint32_t src_rate = mix_format.ptr->nSamplesPerSec;
    StreamingLinearResampler resampler(src_rate, target_sample_rate_);

    std::vector<float> mono_buffer;
    std::vector<int16_t> pcm_out;
    uint32_t total_data_bytes = 0;

    auto last_packet_time = std::chrono::steady_clock::now();

    while (!stop_requested_.load()) {
      UINT32 packet_frames = 0;
      hr = capture_client->GetNextPacketSize(&packet_frames);
      if (FAILED(hr)) break;

      if (packet_frames == 0) {
        // In WASAPI loopback, Windows stops delivering packets while no audio
        // is playing. Emit silent frames periodically so wall-clock duration
        // stays aligned when mixed with a local microphone recording.
        const auto now = std::chrono::steady_clock::now();
        const auto elapsed_ms =
            std::chrono::duration_cast<std::chrono::milliseconds>(
                now - last_packet_time)
                .count();
        if (elapsed_ms >= 40) {
          const size_t silent_samples = static_cast<size_t>(
              (static_cast<uint64_t>(elapsed_ms) * target_sample_rate_) / 1000);
          if (silent_samples > 0) {
            pcm_out.assign(silent_samples, 0);
            const size_t byte_count = pcm_out.size() * sizeof(int16_t);
            wav_file.write(reinterpret_cast<const char*>(pcm_out.data()),
                           static_cast<std::streamsize>(byte_count));
            total_data_bytes += static_cast<uint32_t>(byte_count);
          }
          last_packet_time = now;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(10));
        continue;
      }

      while (packet_frames > 0 && !stop_requested_.load()) {
        BYTE* data = nullptr;
        UINT32 num_frames = 0;
        DWORD flags = 0;
        hr = capture_client->GetBuffer(&data, &num_frames, &flags, nullptr,
                                       nullptr);
        if (FAILED(hr)) break;

        mono_buffer.resize(num_frames);
        if ((flags & AUDCLNT_BUFFERFLAGS_SILENT) != 0 || data == nullptr) {
          std::fill(mono_buffer.begin(), mono_buffer.end(), 0.0f);
        } else {
          ConvertToMonoFloat(data, num_frames, src_channels, encoding,
                             &mono_buffer);
        }

        capture_client->ReleaseBuffer(num_frames);

        resampler.Process(mono_buffer, &pcm_out);
        if (!pcm_out.empty()) {
          const size_t byte_count = pcm_out.size() * sizeof(int16_t);
          wav_file.write(reinterpret_cast<const char*>(pcm_out.data()),
                         static_cast<std::streamsize>(byte_count));
          total_data_bytes += static_cast<uint32_t>(byte_count);
        }

        last_packet_time = std::chrono::steady_clock::now();
        hr = capture_client->GetNextPacketSize(&packet_frames);
        if (FAILED(hr)) break;
      }
    }

    audio_client->Stop();

    // Finalize RIFF/WAVE header with exact captured byte count.
    BuildWavHeader(header, target_sample_rate_, kDefaultChannels,
                   total_data_bytes);
    wav_file.seekp(0, std::ios::beg);
    wav_file.write(reinterpret_cast<const char*>(header), sizeof(header));
    wav_file.flush();
    wav_file.close();
  }

  static void ConvertToMonoFloat(const BYTE* data, UINT32 num_frames,
                                 uint16_t channels,
                                 InputSampleEncoding encoding,
                                 std::vector<float>* out) {
    const float inv_ch = 1.0f / static_cast<float>(channels);
    switch (encoding) {
      case InputSampleEncoding::kFloat32: {
        const auto* samples = reinterpret_cast<const float*>(data);
        for (UINT32 f = 0; f < num_frames; ++f) {
          float sum = 0.0f;
          for (uint16_t c = 0; c < channels; ++c) {
            sum += samples[f * channels + c];
          }
          (*out)[f] = sum * inv_ch;
        }
        break;
      }
      case InputSampleEncoding::kInt16: {
        const auto* samples = reinterpret_cast<const int16_t*>(data);
        for (UINT32 f = 0; f < num_frames; ++f) {
          float sum = 0.0f;
          for (uint16_t c = 0; c < channels; ++c) {
            sum += static_cast<float>(samples[f * channels + c]) / 32768.0f;
          }
          (*out)[f] = sum * inv_ch;
        }
        break;
      }
      case InputSampleEncoding::kInt32: {
        const auto* samples = reinterpret_cast<const int32_t*>(data);
        for (UINT32 f = 0; f < num_frames; ++f) {
          float sum = 0.0f;
          for (uint16_t c = 0; c < channels; ++c) {
            sum += static_cast<float>(samples[f * channels + c]) /
                   2147483648.0f;
          }
          (*out)[f] = sum * inv_ch;
        }
        break;
      }
      case InputSampleEncoding::kUnsupported:
        std::fill(out->begin(), out->end(), 0.0f);
        break;
    }
  }

  std::mutex mutex_;
  std::thread worker_;
  std::atomic<bool> stop_requested_{false};
  bool is_capturing_ = false;
  std::string output_path_;
  uint32_t target_sample_rate_ = kDefaultSampleRate;
  std::string capture_error_;
};

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> g_channel;
std::unique_ptr<WasapiLoopbackRecorder> g_recorder;

}  // namespace

void RegisterSpeechieDesktopAudioChannel(flutter::BinaryMessenger* messenger) {
  if (messenger == nullptr) return;

  UnregisterSpeechieDesktopAudioChannel();

  g_recorder = std::make_unique<WasapiLoopbackRecorder>();
  g_channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, kDesktopAudioChannelName,
          &flutter::StandardMethodCodec::GetInstance());

  g_channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        if (!g_recorder) {
          result->Error("UNAVAILABLE", "WASAPI loopback recorder not initialized.");
          return;
        }

        const std::string& method = call.method_name();
        if (method == "isSystemCaptureSupported") {
          result->Success(flutter::EncodableValue(g_recorder->IsSupported()));
          return;
        }

        if (method == "startSystemCapture") {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (args == nullptr) {
            result->Error("INVALID_ARGS", "Expected argument map.");
            return;
          }

          auto path_it = args->find(flutter::EncodableValue("outputPath"));
          if (path_it == args->end() ||
              !std::holds_alternative<std::string>(path_it->second)) {
            result->Error("INVALID_ARGS", "Missing required 'outputPath'.");
            return;
          }
          const std::string output_path =
              std::get<std::string>(path_it->second);

          uint32_t sample_rate = kDefaultSampleRate;
          auto rate_it = args->find(flutter::EncodableValue("sampleRate"));
          if (rate_it != args->end()) {
            if (const auto* v32 = std::get_if<int32_t>(&rate_it->second)) {
              if (*v32 > 0) sample_rate = static_cast<uint32_t>(*v32);
            } else if (const auto* v64 =
                           std::get_if<int64_t>(&rate_it->second)) {
              if (*v64 > 0) sample_rate = static_cast<uint32_t>(*v64);
            }
          }

          std::string error_msg;
          if (!g_recorder->Start(output_path, sample_rate, &error_msg)) {
            result->Error("CAPTURE_START_FAILED", error_msg);
            return;
          }
          result->Success(flutter::EncodableValue(output_path));
          return;
        }

        if (method == "stopSystemCapture") {
          const std::string path = g_recorder->Stop();
          if (path.empty()) {
            result->Success();
          } else {
            result->Success(flutter::EncodableValue(path));
          }
          return;
        }

        if (method == "cancelSystemCapture") {
          g_recorder->Cancel();
          result->Success(flutter::EncodableValue(true));
          return;
        }

        result->NotImplemented();
      });
}

void UnregisterSpeechieDesktopAudioChannel() {
  if (g_channel) {
    g_channel->SetMethodCallHandler(nullptr);
    g_channel.reset();
  }
  if (g_recorder) {
    g_recorder->Stop();
    g_recorder.reset();
  }
}
