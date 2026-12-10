import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:ffi/ffi.dart';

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

typedef _FreeTranscriptNative = ffi.Void Function(
  ffi.Pointer<NativeTranscript> transcript,
);
typedef _FreeTranscriptDart = void Function(
  ffi.Pointer<NativeTranscript> transcript,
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
      _decodeWav =
          lib.lookupFunction<_DecodeWavNative, _DecodeWavDart>(
        'speechie_decode_wav_file',
      );
      _freeAudioBuffer =
          lib.lookupFunction<_FreeAudioBufferNative, _FreeAudioBufferDart>(
        'speechie_free_audio_buffer',
      );
      _alignSpeakers =
          lib.lookupFunction<_AlignSpeakersNative, _AlignSpeakersDart>(
        'speechie_align_speakers',
      );
      _freeTranscript =
          lib.lookupFunction<_FreeTranscriptNative, _FreeTranscriptDart>(
        'speechie_free_transcript',
      );
    }
  }

  final ffi.DynamicLibrary? _lib;
  _GetCapabilitiesDart? _getCapabilities;
  _DecodeWavDart? _decodeWav;
  _FreeAudioBufferDart? _freeAudioBuffer;
  _AlignSpeakersDart? _alignSpeakers;
  _FreeTranscriptDart? _freeTranscript;

  bool get isAvailable => _lib != null;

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
        '${Directory.current.path}/build/speechie_core/libspeechie_core.so',
        '${File(Platform.resolvedExecutable).parent.path}/lib/libspeechie_core.so',
      ];
    }
    if (Platform.isMacOS) {
      return [
        'libspeechie_core.dylib',
        '${Directory.current.path}/build/speechie_core/libspeechie_core.dylib',
      ];
    }
    if (Platform.isWindows) {
      return [
        'speechie_core.dll',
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
      version: raw.version == ffi.nullptr ? 'unknown' : raw.version.toDartString(),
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
      if (rc != 0) return null;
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
      if (rc != 0) return null;

      final results = <AlignedSegmentResult>[];
      final count = outTranscript.ref.segmentCount;
      for (var i = 0; i < count; i++) {
        final item = outTranscript.ref.segments[i];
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
}
