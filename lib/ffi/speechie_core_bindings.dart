import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Status codes matching `speechie_status_t` in `native/speechie_core/include/speechie_core.h`.
abstract final class SpeechieStatus {
  static const int ok = 0;
  static const int invalidArg = -1;
  static const int io = -2;
  static const int unsupportedFormat = -3;
  static const int modelLoad = -4;
  static const int inference = -5;
  static const int cancelled = -6;
  static const int backendNotBuilt = -7;
  static const int outOfMemory = -8;
}

/// Mirror of `speechie_capabilities_t` in `native/speechie_core/include/speechie_core.h`.
final class NativeCapabilities extends ffi.Struct {
  external ffi.Pointer<Utf8> version;

  @ffi.Bool()
  external bool whisperEnabled;

  @ffi.Bool()
  external bool sherpaEnabled;

  @ffi.Bool()
  external bool llamaEnabled;

  @ffi.Bool()
  external bool metalEnabled;

  @ffi.Bool()
  external bool vulkanEnabled;

  @ffi.Bool()
  external bool cudaEnabled;
}

final class NativeAudioBuffer extends ffi.Struct {
  external ffi.Pointer<ffi.Float> samples;

  @ffi.Size()
  external int sampleCount;

  @ffi.Int32()
  external int sampleRate;

  @ffi.Int64()
  external int durationMs;
}

final class NativeSegment extends ffi.Struct {
  @ffi.Int64()
  external int startMs;

  @ffi.Int64()
  external int endMs;

  @ffi.Int32()
  external int speakerIndex;

  external ffi.Pointer<Utf8> text;
}

final class NativeTranscript extends ffi.Struct {
  external ffi.Pointer<NativeSegment> segments;

  @ffi.Size()
  external int segmentCount;

  external ffi.Pointer<Utf8> detectedLanguage;
}

final class NativeSpeakerInterval extends ffi.Struct {
  @ffi.Int64()
  external int startMs;

  @ffi.Int64()
  external int endMs;

  @ffi.Int32()
  external int speakerIndex;
}

final class NativeDiarization extends ffi.Struct {
  external ffi.Pointer<NativeSpeakerInterval> intervals;

  @ffi.Size()
  external int intervalCount;

  @ffi.Int32()
  external int speakerCount;
}

final class NativeWhisperCtx extends ffi.Opaque {}

final class NativeDiarizerCtx extends ffi.Opaque {}

final class NativeLlmCtx extends ffi.Opaque {}

class NativeCoreCapabilities {
  const NativeCoreCapabilities({
    required this.libraryLoaded,
    required this.version,
    required this.whisperEnabled,
    required this.sherpaEnabled,
    required this.llamaEnabled,
    required this.metalEnabled,
    required this.vulkanEnabled,
    required this.cudaEnabled,
  });

  const NativeCoreCapabilities.unavailable()
      : libraryLoaded = false,
        version = 'unavailable',
        whisperEnabled = false,
        sherpaEnabled = false,
        llamaEnabled = false,
        metalEnabled = false,
        vulkanEnabled = false,
        cudaEnabled = false;

  final bool libraryLoaded;
  final String version;
  final bool whisperEnabled;
  final bool sherpaEnabled;
  final bool llamaEnabled;
  final bool metalEnabled;
  final bool vulkanEnabled;
  final bool cudaEnabled;

  String get gpuSummary {
    final backends = <String>[];
    if (metalEnabled) backends.add('Metal');
    if (vulkanEnabled) backends.add('Vulkan');
    if (cudaEnabled) backends.add('CUDA');
    return backends.isEmpty ? 'CPU' : '${backends.join(' / ')} (+ CPU fallback)';
  }
}

class AlignedSegmentResult {
  const AlignedSegmentResult({
    required this.startMs,
    required this.endMs,
    required this.speakerIndex,
    required this.text,
  });

  final int startMs;
  final int endMs;
  final int speakerIndex;
  final String text;
}

class DecodedAudioInfo {
  const DecodedAudioInfo({
    required this.sampleCount,
    required this.sampleRate,
    required this.durationMs,
  });

  final int sampleCount;
  final int sampleRate;
  final int durationMs;
}

class DecodedAudioBuffer {
  const DecodedAudioBuffer({
    required this.samples,
    required this.sampleRate,
    required this.durationMs,
  });

  final Float32List samples;
  final int sampleRate;
  final int durationMs;

  int get sampleCount => samples.length;
}

class SpeakerIntervalResult {
  const SpeakerIntervalResult({
    required this.startMs,
    required this.endMs,
    required this.speakerIndex,
  });

  final int startMs;
  final int endMs;
  final int speakerIndex;
}

class NativeDiarizationResult {
  const NativeDiarizationResult({
    required this.intervals,
    required this.speakerCount,
  });

  final List<SpeakerIntervalResult> intervals;
  final int speakerCount;
}

class NativeTranscriptResult {
  const NativeTranscriptResult({
    required this.segments,
    required this.detectedLanguage,
    this.durationMs = 0,
  });

  final List<AlignedSegmentResult> segments;
  final String detectedLanguage;
  final int durationMs;

  String get fullText => segments
      .map((s) => s.text.trim())
      .where((t) => t.isNotEmpty)
      .join(' ');
}

/// Opaque handle to a native whisper.cpp context. Free via [SpeechieCoreBridge.whisperFree].
class WhisperContextHandle {
  WhisperContextHandle._(this._ptr);

  ffi.Pointer<NativeWhisperCtx> _ptr;

  bool get isDisposed => _ptr == ffi.nullptr;
}

/// Opaque handle to a native sherpa-onnx diarizer context. Free via [SpeechieCoreBridge.diarizerFree].
class DiarizerContextHandle {
  DiarizerContextHandle._(this._ptr);

  ffi.Pointer<NativeDiarizerCtx> _ptr;

  bool get isDisposed => _ptr == ffi.nullptr;
}

/// Opaque handle to a native llama.cpp LLM context. Free via [SpeechieCoreBridge.llmFree].
class LlmContextHandle {
  LlmContextHandle._(this._ptr);

  ffi.Pointer<NativeLlmCtx> _ptr;

  bool get isDisposed => _ptr == ffi.nullptr;
}

typedef _ProgressCbNative = ffi.Bool Function(
  ffi.Float progress,
  ffi.Pointer<ffi.Void> userData,
);

typedef _TokenCbNative = ffi.Bool Function(
  ffi.Pointer<Utf8> tokenUtf8,
  ffi.Pointer<ffi.Void> userData,
);

typedef _GetCapabilitiesNative = NativeCapabilities Function();
typedef _GetCapabilitiesDart = NativeCapabilities Function();

typedef _DecodeWavNative = ffi.Int32 Function(
  ffi.Pointer<Utf8> filePath,
  ffi.Int32 targetSampleRate,
  ffi.Pointer<NativeAudioBuffer> outBuffer,
);
typedef _DecodeWavDart = int Function(
  ffi.Pointer<Utf8> filePath,
  int targetSampleRate,
  ffi.Pointer<NativeAudioBuffer> outBuffer,
);

typedef _ResampleMonoF32Native = ffi.Int32 Function(
  ffi.Pointer<ffi.Float> inputSamples,
  ffi.Size inputCount,
  ffi.Int32 inputRate,
  ffi.Int32 targetRate,
  ffi.Pointer<NativeAudioBuffer> outBuffer,
);
typedef _ResampleMonoF32Dart = int Function(
  ffi.Pointer<ffi.Float> inputSamples,
  int inputCount,
  int inputRate,
  int targetRate,
  ffi.Pointer<NativeAudioBuffer> outBuffer,
);

typedef _FreeAudioBufferNative = ffi.Void Function(
  ffi.Pointer<NativeAudioBuffer> buffer,
);
typedef _FreeAudioBufferDart = void Function(
  ffi.Pointer<NativeAudioBuffer> buffer,
);

typedef _AlignSpeakersNative = ffi.Int32 Function(
  ffi.Pointer<NativeSegment> inputSegments,
  ffi.Size inputSegmentCount,
  ffi.Pointer<NativeSpeakerInterval> speakerIntervals,
  ffi.Size speakerIntervalCount,
  ffi.Int64 maxMergeGapMs,
  ffi.Pointer<NativeTranscript> outAligned,
);
typedef _AlignSpeakersDart = int Function(
  ffi.Pointer<NativeSegment> inputSegments,
  int inputSegmentCount,
  ffi.Pointer<NativeSpeakerInterval> speakerIntervals,
  int speakerIntervalCount,
  int maxMergeGapMs,
  ffi.Pointer<NativeTranscript> outAligned,
);

typedef _WhisperInitNative = ffi.Int32 Function(
  ffi.Pointer<Utf8> modelPath,
  ffi.Bool useGpu,
  ffi.Pointer<ffi.Pointer<NativeWhisperCtx>> outCtx,
);
typedef _WhisperInitDart = int Function(
  ffi.Pointer<Utf8> modelPath,
  bool useGpu,
  ffi.Pointer<ffi.Pointer<NativeWhisperCtx>> outCtx,
);

typedef _WhisperTranscribeNative = ffi.Int32 Function(
  ffi.Pointer<NativeWhisperCtx> ctx,
  ffi.Pointer<ffi.Float> pcm16kMono,
  ffi.Size sampleCount,
  ffi.Pointer<Utf8> languageHintOrNull,
  ffi.Int32 nThreads,
  ffi.Pointer<ffi.NativeFunction<_ProgressCbNative>> progressCb,
  ffi.Pointer<ffi.Void> userData,
  ffi.Pointer<NativeTranscript> outTranscript,
);
typedef _WhisperTranscribeDart = int Function(
  ffi.Pointer<NativeWhisperCtx> ctx,
  ffi.Pointer<ffi.Float> pcm16kMono,
  int sampleCount,
  ffi.Pointer<Utf8> languageHintOrNull,
  int nThreads,
  ffi.Pointer<ffi.NativeFunction<_ProgressCbNative>> progressCb,
  ffi.Pointer<ffi.Void> userData,
  ffi.Pointer<NativeTranscript> outTranscript,
);

typedef _WhisperFreeNative = ffi.Void Function(
  ffi.Pointer<NativeWhisperCtx> ctx,
);
typedef _WhisperFreeDart = void Function(
  ffi.Pointer<NativeWhisperCtx> ctx,
);

typedef _DiarizerInitNative = ffi.Int32 Function(
  ffi.Pointer<Utf8> segmentationModelPath,
  ffi.Pointer<Utf8> embeddingModelPath,
  ffi.Int32 numThreads,
  ffi.Pointer<ffi.Pointer<NativeDiarizerCtx>> outCtx,
);
typedef _DiarizerInitDart = int Function(
  ffi.Pointer<Utf8> segmentationModelPath,
  ffi.Pointer<Utf8> embeddingModelPath,
  int numThreads,
  ffi.Pointer<ffi.Pointer<NativeDiarizerCtx>> outCtx,
);

typedef _DiarizerRunNative = ffi.Int32 Function(
  ffi.Pointer<NativeDiarizerCtx> ctx,
  ffi.Pointer<ffi.Float> pcm16kMono,
  ffi.Size sampleCount,
  ffi.Int32 numSpeakersHintOrZero,
  ffi.Float clusterThreshold,
  ffi.Pointer<NativeDiarization> outDiarization,
);
typedef _DiarizerRunDart = int Function(
  ffi.Pointer<NativeDiarizerCtx> ctx,
  ffi.Pointer<ffi.Float> pcm16kMono,
  int sampleCount,
  int numSpeakersHintOrZero,
  double clusterThreshold,
  ffi.Pointer<NativeDiarization> outDiarization,
);

typedef _DiarizerFreeNative = ffi.Void Function(
  ffi.Pointer<NativeDiarizerCtx> ctx,
);
typedef _DiarizerFreeDart = void Function(
  ffi.Pointer<NativeDiarizerCtx> ctx,
);

typedef _LlmInitNative = ffi.Int32 Function(
  ffi.Pointer<Utf8> modelPath,
  ffi.Int32 nCtx,
  ffi.Int32 nGpuLayers,
  ffi.Pointer<ffi.Pointer<NativeLlmCtx>> outCtx,
);
typedef _LlmInitDart = int Function(
  ffi.Pointer<Utf8> modelPath,
  int nCtx,
  int nGpuLayers,
  ffi.Pointer<ffi.Pointer<NativeLlmCtx>> outCtx,
);

typedef _LlmGenerateNative = ffi.Int32 Function(
  ffi.Pointer<NativeLlmCtx> ctx,
  ffi.Pointer<Utf8> systemPromptUtf8,
  ffi.Pointer<Utf8> userPromptUtf8,
  ffi.Int32 maxTokens,
  ffi.Float temperature,
  ffi.Pointer<ffi.NativeFunction<_TokenCbNative>> tokenCb,
  ffi.Pointer<ffi.Void> userData,
  ffi.Pointer<ffi.Pointer<Utf8>> outFullResponseUtf8,
);
typedef _LlmGenerateDart = int Function(
  ffi.Pointer<NativeLlmCtx> ctx,
  ffi.Pointer<Utf8> systemPromptUtf8,
  ffi.Pointer<Utf8> userPromptUtf8,
  int maxTokens,
  double temperature,
  ffi.Pointer<ffi.NativeFunction<_TokenCbNative>> tokenCb,
  ffi.Pointer<ffi.Void> userData,
  ffi.Pointer<ffi.Pointer<Utf8>> outFullResponseUtf8,
);

typedef _LlmFreeNative = ffi.Void Function(
  ffi.Pointer<NativeLlmCtx> ctx,
);
typedef _LlmFreeDart = void Function(
  ffi.Pointer<NativeLlmCtx> ctx,
);

typedef _FreeTranscriptNative = ffi.Void Function(
  ffi.Pointer<NativeTranscript> transcript,
);
typedef _FreeTranscriptDart = void Function(
  ffi.Pointer<NativeTranscript> transcript,
);

typedef _FreeDiarizationNative = ffi.Void Function(
  ffi.Pointer<NativeDiarization> diarization,
);
typedef _FreeDiarizationDart = void Function(
  ffi.Pointer<NativeDiarization> diarization,
);

typedef _FreeStringNative = ffi.Void Function(
  ffi.Pointer<Utf8> str,
);
typedef _FreeStringDart = void Function(
  ffi.Pointer<Utf8> str,
);

/// Cross-platform Dart FFI bridge to `native/speechie_core`.
class SpeechieCoreBridge {
  SpeechieCoreBridge._(this._lib) {
    final lib = _lib;
    if (lib != null) {
      _getCapabilities = lib
          .lookupFunction<_GetCapabilitiesNative, _GetCapabilitiesDart>(
        'speechie_get_capabilities',
      );
      _decodeWav = lib.lookupFunction<_DecodeWavNative, _DecodeWavDart>(
        'speechie_decode_wav_file',
      );
      _resampleMonoF32 =
          lib.lookupFunction<_ResampleMonoF32Native, _ResampleMonoF32Dart>(
        'speechie_resample_mono_f32',
      );
      _freeAudioBuffer =
          lib.lookupFunction<_FreeAudioBufferNative, _FreeAudioBufferDart>(
        'speechie_free_audio_buffer',
      );
      _alignSpeakers =
          lib.lookupFunction<_AlignSpeakersNative, _AlignSpeakersDart>(
        'speechie_align_speakers',
      );
      _whisperInit = lib.lookupFunction<_WhisperInitNative, _WhisperInitDart>(
        'speechie_whisper_init',
      );
      _whisperTranscribe =
          lib.lookupFunction<_WhisperTranscribeNative, _WhisperTranscribeDart>(
        'speechie_whisper_transcribe',
      );
      _whisperFree = lib.lookupFunction<_WhisperFreeNative, _WhisperFreeDart>(
        'speechie_whisper_free',
      );
      _diarizerInit =
          lib.lookupFunction<_DiarizerInitNative, _DiarizerInitDart>(
        'speechie_diarizer_init',
      );
      _diarizerRun = lib.lookupFunction<_DiarizerRunNative, _DiarizerRunDart>(
        'speechie_diarizer_run',
      );
      _diarizerFree =
          lib.lookupFunction<_DiarizerFreeNative, _DiarizerFreeDart>(
        'speechie_diarizer_free',
      );
      _llmInit = lib.lookupFunction<_LlmInitNative, _LlmInitDart>(
        'speechie_llm_init',
      );
      _llmGenerate = lib.lookupFunction<_LlmGenerateNative, _LlmGenerateDart>(
        'speechie_llm_generate',
      );
      _llmFree = lib.lookupFunction<_LlmFreeNative, _LlmFreeDart>(
        'speechie_llm_free',
      );
      _freeTranscript =
          lib.lookupFunction<_FreeTranscriptNative, _FreeTranscriptDart>(
        'speechie_free_transcript',
      );
      _freeDiarization =
          lib.lookupFunction<_FreeDiarizationNative, _FreeDiarizationDart>(
        'speechie_free_diarization',
      );
      _freeString = lib.lookupFunction<_FreeStringNative, _FreeStringDart>(
        'speechie_free_string',
      );
    }
  }

  final ffi.DynamicLibrary? _lib;
  int _lastStatus = SpeechieStatus.ok;

  _GetCapabilitiesDart? _getCapabilities;
  _DecodeWavDart? _decodeWav;
  _ResampleMonoF32Dart? _resampleMonoF32;
  _FreeAudioBufferDart? _freeAudioBuffer;
  _AlignSpeakersDart? _alignSpeakers;
  _WhisperInitDart? _whisperInit;
  _WhisperTranscribeDart? _whisperTranscribe;
  _WhisperFreeDart? _whisperFree;
  _DiarizerInitDart? _diarizerInit;
  _DiarizerRunDart? _diarizerRun;
  _DiarizerFreeDart? _diarizerFree;
  _LlmInitDart? _llmInit;
  _LlmGenerateDart? _llmGenerate;
  _LlmFreeDart? _llmFree;
  _FreeTranscriptDart? _freeTranscript;
  _FreeDiarizationDart? _freeDiarization;
  _FreeStringDart? _freeString;

  bool get isAvailable => _lib != null;

  /// Status code returned by the most recent native C call.
  int get lastStatus => _lastStatus;

  static SpeechieCoreBridge tryLoad({String? explicitPath}) {
    final candidates = <String>[
      ?explicitPath,
      ..._platformLibraryCandidates(),
    ];

    for (final path in candidates) {
      try {
        final lib = ffi.DynamicLibrary.open(path);
        return SpeechieCoreBridge._(lib);
      } catch (_) {
        // Try next candidate path.
      }
    }
    return SpeechieCoreBridge._(null);
  }

  static List<String> _platformLibraryCandidates() {
    if (Platform.isAndroid) {
      return const ['libspeechie_core.so'];
    }
    if (Platform.isLinux) {
      return [
        'libspeechie_core.so',
        '${Directory.current.path}/build/speechie_core_ai/libspeechie_core.so',
        '${Directory.current.path}/build/speechie_core/libspeechie_core.so',
        '${File(Platform.resolvedExecutable).parent.path}/lib/libspeechie_core.so',
      ];
    }
    if (Platform.isMacOS) {
      return [
        '${File(Platform.resolvedExecutable).parent.parent.path}/Frameworks/libspeechie_core.dylib',
        'libspeechie_core.dylib',
        '${Directory.current.path}/build/speechie_core_ai/libspeechie_core.dylib',
        '${Directory.current.path}/build/speechie_core/libspeechie_core.dylib',
      ];
    }
    if (Platform.isWindows) {
      return [
        '${File(Platform.resolvedExecutable).parent.path}\\speechie_core.dll',
        'speechie_core.dll',
        '${Directory.current.path}\\build\\speechie_core_ai\\speechie_core.dll',
        '${Directory.current.path}\\build\\speechie_core\\speechie_core.dll',
      ];
    }
    return const [];
  }

  NativeCoreCapabilities getCapabilities() {
    if (_getCapabilities == null) {
      return const NativeCoreCapabilities.unavailable();
    }
    final raw = _getCapabilities!();
    return NativeCoreCapabilities(
      libraryLoaded: true,
      version:
          raw.version == ffi.nullptr ? 'unknown' : raw.version.toDartString(),
      whisperEnabled: raw.whisperEnabled,
      sherpaEnabled: raw.sherpaEnabled,
      llamaEnabled: raw.llamaEnabled,
      metalEnabled: raw.metalEnabled,
      vulkanEnabled: raw.vulkanEnabled,
      cudaEnabled: raw.cudaEnabled,
    );
  }

  DecodedAudioInfo? decodeWavInfo(
    String filePath, {
    int targetSampleRate = 16000,
  }) {
    if (_decodeWav == null || _freeAudioBuffer == null) return null;

    final pathPtr = filePath.toNativeUtf8();
    final outBuf = calloc<NativeAudioBuffer>();
    try {
      final rc = _decodeWav!(pathPtr, targetSampleRate, outBuf);
      _lastStatus = rc;
      if (rc != SpeechieStatus.ok) return null;
      return DecodedAudioInfo(
        sampleCount: outBuf.ref.sampleCount,
        sampleRate: outBuf.ref.sampleRate,
        durationMs: outBuf.ref.durationMs,
      );
    } finally {
      _freeAudioBuffer!(outBuf);
      calloc.free(outBuf);
      calloc.free(pathPtr);
    }
  }

  DecodedAudioBuffer? decodeWavFile(
    String filePath, {
    int targetSampleRate = 16000,
  }) {
    if (_decodeWav == null || _freeAudioBuffer == null) return null;

    final pathPtr = filePath.toNativeUtf8();
    final outBuf = calloc<NativeAudioBuffer>();
    try {
      final rc = _decodeWav!(pathPtr, targetSampleRate, outBuf);
      _lastStatus = rc;
      if (rc != SpeechieStatus.ok) return null;
      final count = outBuf.ref.sampleCount;
      final samples = Float32List(count);
      if (count > 0 && outBuf.ref.samples != ffi.nullptr) {
        samples.setAll(0, outBuf.ref.samples.asTypedList(count));
      }
      return DecodedAudioBuffer(
        samples: samples,
        sampleRate: outBuf.ref.sampleRate,
        durationMs: outBuf.ref.durationMs,
      );
    } finally {
      _freeAudioBuffer!(outBuf);
      calloc.free(outBuf);
      calloc.free(pathPtr);
    }
  }

  DecodedAudioBuffer? resampleMonoF32(
    Float32List inputSamples, {
    required int inputRate,
    int targetRate = 16000,
  }) {
    if (_resampleMonoF32 == null || _freeAudioBuffer == null) return null;

    final inPtr = inputSamples.isNotEmpty
        ? calloc<ffi.Float>(inputSamples.length)
        : ffi.nullptr;
    final outBuf = calloc<NativeAudioBuffer>();
    try {
      if (inputSamples.isNotEmpty) {
        inPtr.asTypedList(inputSamples.length).setAll(0, inputSamples);
      }
      final rc = _resampleMonoF32!(
        inPtr,
        inputSamples.length,
        inputRate,
        targetRate,
        outBuf,
      );
      _lastStatus = rc;
      if (rc != SpeechieStatus.ok) return null;
      final count = outBuf.ref.sampleCount;
      final samples = Float32List(count);
      if (count > 0 && outBuf.ref.samples != ffi.nullptr) {
        samples.setAll(0, outBuf.ref.samples.asTypedList(count));
      }
      return DecodedAudioBuffer(
        samples: samples,
        sampleRate: outBuf.ref.sampleRate,
        durationMs: outBuf.ref.durationMs,
      );
    } finally {
      _freeAudioBuffer!(outBuf);
      calloc.free(outBuf);
      if (inPtr != ffi.nullptr) {
        calloc.free(inPtr);
      }
    }
  }

  List<AlignedSegmentResult>? alignSpeakers({
    required List<({int startMs, int endMs, int speakerIndex, String text})>
        segments,
    required List<({int startMs, int endMs, int speakerIndex})> intervals,
    int maxMergeGapMs = 600,
  }) {
    if (_alignSpeakers == null || _freeTranscript == null) return null;
    if (segments.isEmpty) return const [];

    final segPtr = calloc<NativeSegment>(segments.length);
    final ivPtr = intervals.isNotEmpty
        ? calloc<NativeSpeakerInterval>(intervals.length)
        : ffi.nullptr;
    final outTranscript = calloc<NativeTranscript>();
    final allocatedStrings = <ffi.Pointer<Utf8>>[];

    try {
      for (var i = 0; i < segments.length; i++) {
        final s = segments[i];
        final strPtr = s.text.toNativeUtf8();
        allocatedStrings.add(strPtr);
        segPtr[i].startMs = s.startMs;
        segPtr[i].endMs = s.endMs;
        segPtr[i].speakerIndex = s.speakerIndex;
        segPtr[i].text = strPtr;
      }

      for (var i = 0; i < intervals.length; i++) {
        final iv = intervals[i];
        ivPtr[i].startMs = iv.startMs;
        ivPtr[i].endMs = iv.endMs;
        ivPtr[i].speakerIndex = iv.speakerIndex;
      }

      final rc = _alignSpeakers!(
        segPtr,
        segments.length,
        ivPtr,
        intervals.length,
        maxMergeGapMs,
        outTranscript,
      );
      _lastStatus = rc;
      if (rc != SpeechieStatus.ok) return null;

      return _readSegments(outTranscript.ref);
    } finally {
      _freeTranscript!(outTranscript);
      calloc.free(outTranscript);
      for (final p in allocatedStrings) {
        calloc.free(p);
      }
      calloc.free(segPtr);
      if (ivPtr != ffi.nullptr) {
        calloc.free(ivPtr);
      }
    }
  }

  /* ==================== WHISPER ASR ==================== */

  WhisperContextHandle? whisperInit(
    String modelPath, {
    bool useGpu = true,
  }) {
    if (_whisperInit == null) return null;

    final pathPtr = modelPath.toNativeUtf8();
    final outCtx = calloc<ffi.Pointer<NativeWhisperCtx>>();
    try {
      final rc = _whisperInit!(pathPtr, useGpu, outCtx);
      _lastStatus = rc;
      if (rc != SpeechieStatus.ok || outCtx.value == ffi.nullptr) {
        return null;
      }
      return WhisperContextHandle._(outCtx.value);
    } finally {
      calloc.free(outCtx);
      calloc.free(pathPtr);
    }
  }

  NativeTranscriptResult? whisperTranscribe(
    WhisperContextHandle handle,
    Float32List pcm16kMono, {
    String? languageHint,
    int nThreads = 4,
    bool Function(double progress)? onProgress,
  }) {
    if (_whisperTranscribe == null ||
        _freeTranscript == null ||
        handle.isDisposed ||
        pcm16kMono.isEmpty) {
      return null;
    }

    final samplesPtr = calloc<ffi.Float>(pcm16kMono.length);
    try {
      samplesPtr.asTypedList(pcm16kMono.length).setAll(0, pcm16kMono);
      return _whisperTranscribePtr(
        handle,
        samplesPtr,
        pcm16kMono.length,
        languageHint: languageHint,
        nThreads: nThreads,
        onProgress: onProgress,
        durationMs: (pcm16kMono.length * 1000) ~/ 16000,
      );
    } finally {
      calloc.free(samplesPtr);
    }
  }

  void whisperFree(WhisperContextHandle handle) {
    if (_whisperFree == null || handle.isDisposed) return;
    _whisperFree!(handle._ptr);
    handle._ptr = ffi.nullptr;
  }

  /* ==================== SHERPA-ONNX DIARIZATION ==================== */

  DiarizerContextHandle? diarizerInit({
    required String segmentationModelPath,
    required String embeddingModelPath,
    int numThreads = 2,
  }) {
    if (_diarizerInit == null) return null;

    final segPtr = segmentationModelPath.toNativeUtf8();
    final embPtr = embeddingModelPath.toNativeUtf8();
    final outCtx = calloc<ffi.Pointer<NativeDiarizerCtx>>();
    try {
      final rc = _diarizerInit!(segPtr, embPtr, numThreads, outCtx);
      _lastStatus = rc;
      if (rc != SpeechieStatus.ok || outCtx.value == ffi.nullptr) {
        return null;
      }
      return DiarizerContextHandle._(outCtx.value);
    } finally {
      calloc.free(outCtx);
      calloc.free(embPtr);
      calloc.free(segPtr);
    }
  }

  NativeDiarizationResult? diarizerRun(
    DiarizerContextHandle handle,
    Float32List pcm16kMono, {
    int numSpeakersHint = 0,
    double clusterThreshold = 0.5,
  }) {
    if (_diarizerRun == null ||
        _freeDiarization == null ||
        handle.isDisposed ||
        pcm16kMono.isEmpty) {
      return null;
    }

    final samplesPtr = calloc<ffi.Float>(pcm16kMono.length);
    try {
      samplesPtr.asTypedList(pcm16kMono.length).setAll(0, pcm16kMono);
      return _diarizerRunPtr(
        handle,
        samplesPtr,
        pcm16kMono.length,
        numSpeakersHint: numSpeakersHint,
        clusterThreshold: clusterThreshold,
      );
    } finally {
      calloc.free(samplesPtr);
    }
  }

  void diarizerFree(DiarizerContextHandle handle) {
    if (_diarizerFree == null || handle.isDisposed) return;
    _diarizerFree!(handle._ptr);
    handle._ptr = ffi.nullptr;
  }

  /* ==================== LLAMA.CPP LOCAL LLM ==================== */

  LlmContextHandle? llmInit(
    String modelPath, {
    int nCtx = 4096,
    int nGpuLayers = 99,
  }) {
    if (_llmInit == null) return null;

    final pathPtr = modelPath.toNativeUtf8();
    final outCtx = calloc<ffi.Pointer<NativeLlmCtx>>();
    try {
      final rc = _llmInit!(pathPtr, nCtx, nGpuLayers, outCtx);
      _lastStatus = rc;
      if (rc != SpeechieStatus.ok || outCtx.value == ffi.nullptr) {
        return null;
      }
      return LlmContextHandle._(outCtx.value);
    } finally {
      calloc.free(outCtx);
      calloc.free(pathPtr);
    }
  }

  String? llmGenerate(
    LlmContextHandle handle, {
    String? systemPrompt,
    required String userPrompt,
    int maxTokens = 1024,
    double temperature = 0.3,
    bool Function(String token)? onToken,
  }) {
    if (_llmGenerate == null || _freeString == null || handle.isDisposed) {
      return null;
    }

    final sysPtr = (systemPrompt != null && systemPrompt.isNotEmpty)
        ? systemPrompt.toNativeUtf8()
        : ffi.nullptr;
    final userPtr = userPrompt.toNativeUtf8();
    final outRespPtr = calloc<ffi.Pointer<Utf8>>();
    ffi.NativeCallable<_TokenCbNative>? callable;
    ffi.Pointer<ffi.NativeFunction<_TokenCbNative>> cbPtr = ffi.nullptr;

    try {
      if (onToken != null) {
        callable = ffi.NativeCallable<_TokenCbNative>.isolateLocal(
          (ffi.Pointer<Utf8> tokenPtr, ffi.Pointer<ffi.Void> _) {
            final token =
                tokenPtr == ffi.nullptr ? '' : tokenPtr.toDartString();
            return onToken(token);
          },
          exceptionalReturn: false,
        );
        cbPtr = callable.nativeFunction;
      }

      final rc = _llmGenerate!(
        handle._ptr,
        sysPtr,
        userPtr,
        maxTokens,
        temperature,
        cbPtr,
        ffi.nullptr,
        outRespPtr,
      );
      _lastStatus = rc;
      if (rc != SpeechieStatus.ok && rc != SpeechieStatus.cancelled) {
        return null;
      }
      final respPtr = outRespPtr.value;
      if (respPtr == ffi.nullptr) return '';
      return respPtr.toDartString();
    } finally {
      callable?.close();
      final respPtr = outRespPtr.value;
      if (respPtr != ffi.nullptr) {
        _freeString!(respPtr);
      }
      calloc.free(outRespPtr);
      calloc.free(userPtr);
      if (sysPtr != ffi.nullptr) {
        calloc.free(sysPtr);
      }
    }
  }

  void llmFree(LlmContextHandle handle) {
    if (_llmFree == null || handle.isDisposed) return;
    _llmFree!(handle._ptr);
    handle._ptr = ffi.nullptr;
  }

  /* ==================== HIGH-LEVEL PIPELINE HELPERS ==================== */

  /// Decodes [wavPath] to 16 kHz mono PCM, transcribes it via whisper.cpp,
  /// optionally runs sherpa-onnx speaker diarization + speaker turn alignment,
  /// and returns structured segments plus the detected language code.
  NativeTranscriptResult? transcribeWavFile({
    required String wavPath,
    required String whisperModelPath,
    String? languageHint,
    bool useGpu = true,
    int nThreads = 4,
    String? diarizerSegmentationModelPath,
    String? diarizerEmbeddingModelPath,
    int numSpeakersHint = 0,
    double clusterThreshold = 0.5,
    int maxMergeGapMs = 600,
    bool Function(double progress)? onProgress,
  }) {
    if (_decodeWav == null || _freeAudioBuffer == null) return null;

    final pathPtr = wavPath.toNativeUtf8();
    final audioBuf = calloc<NativeAudioBuffer>();
    WhisperContextHandle? whisperHandle;
    DiarizerContextHandle? diarizerHandle;

    try {
      final decodeRc = _decodeWav!(pathPtr, 16000, audioBuf);
      _lastStatus = decodeRc;
      if (decodeRc != SpeechieStatus.ok ||
          audioBuf.ref.samples == ffi.nullptr ||
          audioBuf.ref.sampleCount == 0) {
        return null;
      }

      whisperHandle = whisperInit(whisperModelPath, useGpu: useGpu);
      if (whisperHandle == null) return null;

      final transcript = _whisperTranscribePtr(
        whisperHandle,
        audioBuf.ref.samples,
        audioBuf.ref.sampleCount,
        languageHint: languageHint,
        nThreads: nThreads,
        onProgress: onProgress,
        durationMs: audioBuf.ref.durationMs,
      );
      if (transcript == null) return null;

      final canDiarize = diarizerSegmentationModelPath != null &&
          diarizerSegmentationModelPath.isNotEmpty &&
          diarizerEmbeddingModelPath != null &&
          diarizerEmbeddingModelPath.isNotEmpty &&
          getCapabilities().sherpaEnabled;

      if (!canDiarize || transcript.segments.isEmpty) {
        return transcript;
      }

      diarizerHandle = diarizerInit(
        segmentationModelPath: diarizerSegmentationModelPath,
        embeddingModelPath: diarizerEmbeddingModelPath,
        numThreads: nThreads > 0 ? nThreads : 2,
      );
      if (diarizerHandle == null) {
        return transcript;
      }

      final diarization = _diarizerRunPtr(
        diarizerHandle,
        audioBuf.ref.samples,
        audioBuf.ref.sampleCount,
        numSpeakersHint: numSpeakersHint,
        clusterThreshold: clusterThreshold,
      );
      if (diarization == null || diarization.intervals.isEmpty) {
        return transcript;
      }

      final aligned = alignSpeakers(
        segments: transcript.segments
            .map(
              (s) => (
                startMs: s.startMs,
                endMs: s.endMs,
                speakerIndex: s.speakerIndex,
                text: s.text,
              ),
            )
            .toList(),
        intervals: diarization.intervals
            .map(
              (iv) => (
                startMs: iv.startMs,
                endMs: iv.endMs,
                speakerIndex: iv.speakerIndex,
              ),
            )
            .toList(),
        maxMergeGapMs: maxMergeGapMs,
      );

      return NativeTranscriptResult(
        segments: aligned ?? transcript.segments,
        detectedLanguage: transcript.detectedLanguage,
        durationMs: audioBuf.ref.durationMs,
      );
    } finally {
      if (diarizerHandle != null) {
        diarizerFree(diarizerHandle);
      }
      if (whisperHandle != null) {
        whisperFree(whisperHandle);
      }
      _freeAudioBuffer!(audioBuf);
      calloc.free(audioBuf);
      calloc.free(pathPtr);
    }
  }

  /// Loads a GGUF model with llama.cpp, generates text (optionally streaming
  /// each token via [onToken]), frees the context, and returns the full output.
  String? generateSummaryText({
    required String modelPath,
    String? systemPrompt,
    required String userPrompt,
    int nCtx = 4096,
    int nGpuLayers = 99,
    int maxTokens = 512,
    double temperature = 0.3,
    bool Function(String token)? onToken,
  }) {
    final handle = llmInit(
      modelPath,
      nCtx: nCtx,
      nGpuLayers: nGpuLayers,
    );
    if (handle == null) return null;

    try {
      return llmGenerate(
        handle,
        systemPrompt: systemPrompt,
        userPrompt: userPrompt,
        maxTokens: maxTokens,
        temperature: temperature,
        onToken: onToken,
      );
    } finally {
      llmFree(handle);
    }
  }

  /* ==================== INTERNAL HELPERS ==================== */

  NativeTranscriptResult? _whisperTranscribePtr(
    WhisperContextHandle handle,
    ffi.Pointer<ffi.Float> samplesPtr,
    int sampleCount, {
    String? languageHint,
    required int nThreads,
    bool Function(double progress)? onProgress,
    required int durationMs,
  }) {
    final langPtr = (languageHint != null && languageHint.isNotEmpty)
        ? languageHint.toNativeUtf8()
        : ffi.nullptr;
    final outTranscript = calloc<NativeTranscript>();
    ffi.NativeCallable<_ProgressCbNative>? callable;
    ffi.Pointer<ffi.NativeFunction<_ProgressCbNative>> cbPtr = ffi.nullptr;

    try {
      if (onProgress != null) {
        callable = ffi.NativeCallable<_ProgressCbNative>.isolateLocal(
          (double progress, ffi.Pointer<ffi.Void> _) => onProgress(progress),
          exceptionalReturn: false,
        );
        cbPtr = callable.nativeFunction;
      }

      final rc = _whisperTranscribe!(
        handle._ptr,
        samplesPtr,
        sampleCount,
        langPtr,
        nThreads,
        cbPtr,
        ffi.nullptr,
        outTranscript,
      );
      _lastStatus = rc;
      if (rc != SpeechieStatus.ok) return null;

      final segments = _readSegments(outTranscript.ref);
      final lang = outTranscript.ref.detectedLanguage == ffi.nullptr
          ? 'und'
          : outTranscript.ref.detectedLanguage.toDartString();

      return NativeTranscriptResult(
        segments: segments,
        detectedLanguage: lang,
        durationMs: durationMs,
      );
    } finally {
      callable?.close();
      _freeTranscript!(outTranscript);
      calloc.free(outTranscript);
      if (langPtr != ffi.nullptr) {
        calloc.free(langPtr);
      }
    }
  }

  NativeDiarizationResult? _diarizerRunPtr(
    DiarizerContextHandle handle,
    ffi.Pointer<ffi.Float> samplesPtr,
    int sampleCount, {
    required int numSpeakersHint,
    required double clusterThreshold,
  }) {
    final outDiarization = calloc<NativeDiarization>();
    try {
      final rc = _diarizerRun!(
        handle._ptr,
        samplesPtr,
        sampleCount,
        numSpeakersHint,
        clusterThreshold,
        outDiarization,
      );
      _lastStatus = rc;
      if (rc != SpeechieStatus.ok) return null;

      final count = outDiarization.ref.intervalCount;
      final intervals = <SpeakerIntervalResult>[];
      for (var i = 0; i < count; i++) {
        final item = outDiarization.ref.intervals[i];
        intervals.add(
          SpeakerIntervalResult(
            startMs: item.startMs,
            endMs: item.endMs,
            speakerIndex: item.speakerIndex,
          ),
        );
      }
      return NativeDiarizationResult(
        intervals: intervals,
        speakerCount: outDiarization.ref.speakerCount,
      );
    } finally {
      _freeDiarization!(outDiarization);
      calloc.free(outDiarization);
    }
  }

  List<AlignedSegmentResult> _readSegments(NativeTranscript transcript) {
    final results = <AlignedSegmentResult>[];
    final count = transcript.segmentCount;
    for (var i = 0; i < count; i++) {
      final item = transcript.segments[i];
      results.add(
        AlignedSegmentResult(
          startMs: item.startMs,
          endMs: item.endMs,
          speakerIndex: item.speakerIndex,
          text: item.text == ffi.nullptr ? '' : item.text.toDartString(),
        ),
      );
    }
    return results;
  }
}
