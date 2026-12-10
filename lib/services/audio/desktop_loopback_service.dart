import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'audio_recorder_service.dart';

/// Shared MethodChannel name for native desktop system-audio capture and
/// platform audio decoding (Windows WASAPI Loopback, macOS ScreenCaptureKit +
/// AVAssetReader).
const String kDesktopAudioChannelName = 'org.speechie.speechie/desktop_audio';

/// Canonical sample rate expected by whisper.cpp and sherpa-onnx.
const int kSpeechieSampleRate = 16000;

/// Available desktop loopback audio backends.
enum DesktopAudioBackend {
  pipeWire,
  pulseAudio,
  wasapiLoopback,
  screenCaptureKit,
  unsupported,
}

/// Capabilities discovered for the current host OS.
@immutable
class DesktopAudioCapabilities {
  const DesktopAudioCapabilities({
    required this.backend,
    required this.systemAudioSupported,
    required this.canMixMicrophone,
    required this.nativeDecodeSupported,
    required this.description,
    this.defaultMonitorSource,
  });

  const DesktopAudioCapabilities.unsupported({
    this.description = 'System audio capture is not supported on this device.',
  })  : backend = DesktopAudioBackend.unsupported,
        systemAudioSupported = false,
        canMixMicrophone = false,
        nativeDecodeSupported = false,
        defaultMonitorSource = null;

  final DesktopAudioBackend backend;
  final bool systemAudioSupported;
  final bool canMixMicrophone;
  final bool nativeDecodeSupported;
  final String description;
  final String? defaultMonitorSource;

  bool get isSupported => systemAudioSupported;
}

/// Parsed RIFF/WAVE PCM header metadata.
@immutable
class WavHeaderInfo {
  const WavHeaderInfo({
    required this.sampleRate,
    required this.numChannels,
    required this.bitsPerSample,
    required this.dataOffset,
    required this.dataLength,
  });

  final int sampleRate;
  final int numChannels;
  final int bitsPerSample;
  final int dataOffset;
  final int dataLength;

  int get bytesPerSample => bitsPerSample ~/ 8;
  int get blockAlign => numChannels * bytesPerSample;
  int get byteRate => sampleRate * blockAlign;

  int get frameCount => blockAlign <= 0 ? 0 : dataLength ~/ blockAlign;

  int get durationMs =>
      sampleRate <= 0 ? 0 : (frameCount * 1000) ~/ sampleRate;
}

/// Builds a standard 44-byte RIFF/WAVE PCM16 little-endian header.
Uint8List buildPcm16WavHeader({
  required int dataByteLength,
  int sampleRate = kSpeechieSampleRate,
  int numChannels = 1,
}) {
  const bitsPerSample = 16;
  final blockAlign = numChannels * (bitsPerSample ~/ 8);
  final byteRate = sampleRate * blockAlign;
  final safeDataLen = math.max(0, dataByteLength);
  final riffChunkSize = 36 + safeDataLen;

  final header = Uint8List(44);
  final view = ByteData.sublistView(header);

  // "RIFF"
  header[0] = 0x52;
  header[1] = 0x49;
  header[2] = 0x46;
  header[3] = 0x46;
  view.setUint32(4, riffChunkSize, Endian.little);

  // "WAVE"
  header[8] = 0x57;
  header[9] = 0x41;
  header[10] = 0x56;
  header[11] = 0x45;

  // "fmt "
  header[12] = 0x66;
  header[13] = 0x6D;
  header[14] = 0x74;
  header[15] = 0x20;
  view.setUint32(16, 16, Endian.little); // PCM fmt chunk size
  view.setUint16(20, 1, Endian.little); // AudioFormat = 1 (PCM)
  view.setUint16(22, numChannels, Endian.little);
  view.setUint32(24, sampleRate, Endian.little);
  view.setUint32(28, byteRate, Endian.little);
  view.setUint16(32, blockAlign, Endian.little);
  view.setUint16(34, bitsPerSample, Endian.little);

  // "data"
  header[36] = 0x64;
  header[37] = 0x61;
  header[38] = 0x74;
  header[39] = 0x61;
  view.setUint32(40, safeDataLen, Endian.little);

  return header;
}

/// Encodes signed 16-bit PCM samples into a complete RIFF/WAVE byte buffer.
Uint8List encodePcm16Wav(
  Int16List samples, {
  int sampleRate = kSpeechieSampleRate,
  int numChannels = 1,
}) {
  final dataLength = samples.length * 2;
  final out = Uint8List(44 + dataLength);
  out.setRange(
    0,
    44,
    buildPcm16WavHeader(
      dataByteLength: dataLength,
      sampleRate: sampleRate,
      numChannels: numChannels,
    ),
  );
  final view = ByteData.sublistView(out, 44);
  for (var i = 0; i < samples.length; i++) {
    view.setInt16(i * 2, samples[i], Endian.little);
  }
  return out;
}

/// Parses a RIFF/WAVE header, walking subchunks (`fmt `, `data`, etc.) and
/// tolerating streaming/incomplete chunk sizes (0 or 0xFFFFFFFF) when reading
/// actively growing recordings.
WavHeaderInfo? parseWavHeader(Uint8List bytes) {
  if (bytes.length < 44) return null;

  // Verify "RIFF" and "WAVE"
  if (bytes[0] != 0x52 ||
      bytes[1] != 0x49 ||
      bytes[2] != 0x46 ||
      bytes[3] != 0x46 ||
      bytes[8] != 0x57 ||
      bytes[9] != 0x41 ||
      bytes[10] != 0x56 ||
      bytes[11] != 0x45) {
    return null;
  }

  final view = ByteData.sublistView(bytes);
  var offset = 12;

  int? audioFormat;
  int? numChannels;
  int? sampleRate;
  int? bitsPerSample;
  int? dataOffset;
  int? dataLength;

  while (offset + 8 <= bytes.length) {
    final c0 = bytes[offset];
    final c1 = bytes[offset + 1];
    final c2 = bytes[offset + 2];
    final c3 = bytes[offset + 3];
    final chunkSize = view.getUint32(offset + 4, Endian.little);
    final payloadStart = offset + 8;

    // "fmt "
    if (c0 == 0x66 && c1 == 0x6D && c2 == 0x74 && c3 == 0x20) {
      if (payloadStart + 16 > bytes.length) return null;
      audioFormat = view.getUint16(payloadStart, Endian.little);
      numChannels = view.getUint16(payloadStart + 2, Endian.little);
      sampleRate = view.getUint32(payloadStart + 4, Endian.little);
      bitsPerSample = view.getUint16(payloadStart + 14, Endian.little);
    } else if (c0 == 0x64 && c1 == 0x61 && c2 == 0x74 && c3 == 0x61) {
      // "data"
      dataOffset = payloadStart;
      final remaining = bytes.length - payloadStart;
      if (chunkSize == 0 ||
          chunkSize == 0xFFFFFFFF ||
          chunkSize > remaining) {
        dataLength = remaining;
      } else {
        dataLength = chunkSize;
      }
      break;
    }

    // Advance to next chunk (RIFF chunks are word-aligned).
    final paddedSize = chunkSize + (chunkSize.isOdd ? 1 : 0);
    if (chunkSize == 0xFFFFFFFF || payloadStart + paddedSize > bytes.length) {
      break;
    }
    offset = payloadStart + paddedSize;
  }

  if (audioFormat != 1 ||
      numChannels == null ||
      numChannels <= 0 ||
      sampleRate == null ||
      sampleRate <= 0 ||
      bitsPerSample == null ||
      bitsPerSample != 16 ||
      dataOffset == null ||
      dataLength == null) {
    return null;
  }

  return WavHeaderInfo(
    sampleRate: sampleRate,
    numChannels: numChannels,
    bitsPerSample: bitsPerSample,
    dataOffset: dataOffset,
    dataLength: dataLength,
  );
}

/// Decodes PCM16 WAV bytes into a mono [Int16List] at [targetSampleRate].
/// Multi-channel inputs are averaged to mono and linearly resampled if needed.
Int16List decodePcm16WavToMono(
  Uint8List wavBytes, {
  int targetSampleRate = kSpeechieSampleRate,
}) {
  final info = parseWavHeader(wavBytes);
  if (info == null) {
    throw const FormatException('Invalid or unsupported PCM16 WAV buffer.');
  }

  final frameCount = info.frameCount;
  if (frameCount <= 0) {
    return Int16List(0);
  }

  final view = ByteData.sublistView(wavBytes, info.dataOffset);
  final mono = Int16List(frameCount);

  if (info.numChannels == 1) {
    for (var i = 0; i < frameCount; i++) {
      mono[i] = view.getInt16(i * 2, Endian.little);
    }
  } else {
    final channels = info.numChannels;
    for (var frame = 0; frame < frameCount; frame++) {
      var sum = 0;
      final base = frame * channels * 2;
      for (var ch = 0; ch < channels; ch++) {
        sum += view.getInt16(base + ch * 2, Endian.little);
      }
      mono[frame] = (sum / channels).round().clamp(-32768, 32767);
    }
  }

  if (info.sampleRate == targetSampleRate || targetSampleRate <= 0) {
    return mono;
  }

  return _resampleLinearInt16(
    mono,
    sourceRate: info.sampleRate,
    targetRate: targetSampleRate,
  );
}

Int16List _resampleLinearInt16(
  Int16List input, {
  required int sourceRate,
  required int targetRate,
}) {
  if (input.isEmpty || sourceRate == targetRate) return input;
  final outLength = math.max(
    1,
    (input.length * targetRate / sourceRate).round(),
  );
  final output = Int16List(outLength);
  final ratio = sourceRate / targetRate;

  for (var i = 0; i < outLength; i++) {
    final srcPos = i * ratio;
    final idx0 = srcPos.floor().clamp(0, input.length - 1);
    final idx1 = math.min(idx0 + 1, input.length - 1);
    final frac = srcPos - idx0;
    final sample = input[idx0] * (1.0 - frac) + input[idx1] * frac;
    output[i] = sample.round().clamp(-32768, 32767);
  }
  return output;
}

/// Mixes two mono PCM16 sample buffers with configurable gains and strict
/// signed 16-bit clamping (`[-32768, 32767]`).
Int16List mixPcm16Samples(
  Int16List primary,
  Int16List secondary, {
  double primaryGain = 0.85,
  double secondaryGain = 0.85,
}) {
  final outLength = math.max(primary.length, secondary.length);
  final mixed = Int16List(outLength);

  for (var i = 0; i < outLength; i++) {
    final s1 = i < primary.length ? primary[i] : 0;
    final s2 = i < secondary.length ? secondary[i] : 0;
    final combined = (s1 * primaryGain + s2 * secondaryGain).round();
    mixed[i] = combined.clamp(-32768, 32767);
  }

  return mixed;
}

/// Pure-Dart PCM16 WAV mixer combining two WAV byte buffers into a single
/// 16 kHz mono PCM16 WAV byte buffer. Zero native or GPL dependencies.
Uint8List mixPcm16WavBytes(
  Uint8List primaryWavBytes,
  Uint8List secondaryWavBytes, {
  double primaryGain = 0.85,
  double secondaryGain = 0.85,
  int targetSampleRate = kSpeechieSampleRate,
}) {
  final primary = decodePcm16WavToMono(
    primaryWavBytes,
    targetSampleRate: targetSampleRate,
  );
  final secondary = decodePcm16WavToMono(
    secondaryWavBytes,
    targetSampleRate: targetSampleRate,
  );
  final mixed = mixPcm16Samples(
    primary,
    secondary,
    primaryGain: primaryGain,
    secondaryGain: secondaryGain,
  );
  return encodePcm16Wav(
    mixed,
    sampleRate: targetSampleRate,
    numChannels: 1,
  );
}

/// Pure-Dart PCM16 WAV file mixer for dual-stream recordings (e.g., desktop
/// system loopback + local microphone) producing a clean 16 kHz mono WAV file
/// with zero GPL dependencies.
Future<String> mixPcm16WavFiles({
  required String primaryPath,
  required String secondaryPath,
  required String outputPath,
  double primaryGain = 0.85,
  double secondaryGain = 0.85,
  int targetSampleRate = kSpeechieSampleRate,
}) async {
  final primaryBytes = await File(primaryPath).readAsBytes();
  final secondaryBytes = await File(secondaryPath).readAsBytes();

  final mixedBytes = mixPcm16WavBytes(
    primaryBytes,
    secondaryBytes,
    primaryGain: primaryGain,
    secondaryGain: secondaryGain,
    targetSampleRate: targetSampleRate,
  );

  final outFile = File(outputPath);
  await outFile.parent.create(recursive: true);
  await outFile.writeAsBytes(mixedBytes, flush: true);
  return outputPath;
}

/// Repairs RIFF/data chunk size headers on a WAV file that may have been
/// terminated abruptly (such as SIGINT on `pw-record` or `parec`).
Future<void> finalizeWavHeaderInPlace(String filePath) async {
  final file = File(filePath);
  if (!await file.exists()) return;
  final totalLen = await file.length();
  if (totalLen < 44) return;

  final raf = await file.open(mode: FileMode.append);
  try {
    final headerProbeLen = math.min(totalLen, 512);
    await raf.setPosition(0);
    final headerBytes = await raf.read(headerProbeLen);
    final info = parseWavHeader(headerBytes);
    if (info == null) return;

    final dataSize = math.max(0, totalLen - info.dataOffset);
    final riffSize = math.max(36, totalLen - 8);

    final sizeBuf = ByteData(4);
    sizeBuf.setUint32(0, riffSize, Endian.little);
    await raf.setPosition(4);
    await raf.writeFrom(sizeBuf.buffer.asUint8List());

    sizeBuf.setUint32(0, dataSize, Endian.little);
    await raf.setPosition(info.dataOffset - 4);
    await raf.writeFrom(sizeBuf.buffer.asUint8List());
    await raf.flush();
  } finally {
    await raf.close();
  }
}

typedef DesktopProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

typedef DesktopProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments,
);

typedef RecordingsDirectoryProvider = Future<Directory> Function();

/// Unified desktop system-audio (+ optional microphone) capture service for
/// meetings (Teams, Zoom, Meet, browser audio).
///
/// - **Linux:** Detects PipeWire (`pw-record`) or PulseAudio (`parec` + `pactl`
///   `.monitor` source) and captures 16 kHz mono WAV, optionally mixing
///   microphone input via the pure-Dart [mixPcm16WavFiles] mixer.
/// - **Windows:** Uses MethodChannel `org.speechie.speechie/desktop_audio`
///   backed by WASAPI loopback (`windows/runner/loopback_channel.*`).
/// - **macOS:** Uses MethodChannel `org.speechie.speechie/desktop_audio`
///   backed by ScreenCaptureKit (`macos/Runner/ScreenAudioCapturePlugin.swift`)
///   plus `AVAssetReader` decoding (`decodeAudioToWav16k`).
class DesktopLoopbackService {
  DesktopLoopbackService({
    MethodChannel? channel,
    DesktopProcessRunner? processRunner,
    DesktopProcessStarter? processStarter,
    RecordingsDirectoryProvider? recordingsDirectoryProvider,
    this._micRecorder,
    String? platformOverride,
  })  : _channel = channel ?? const MethodChannel(kDesktopAudioChannelName),
        _processRunner = processRunner ?? Process.run,
        _processStarter = processStarter ?? Process.start,
        _recordingsDirectoryProvider =
            recordingsDirectoryProvider ?? _defaultRecordingsDir,
        _platform = platformOverride ?? Platform.operatingSystem;

  final MethodChannel _channel;
  final DesktopProcessRunner _processRunner;
  final DesktopProcessStarter _processStarter;
  final RecordingsDirectoryProvider _recordingsDirectoryProvider;
  final LocalAudioRecorderService? _micRecorder;
  final String _platform;
  final _uuid = const Uuid();

  bool _isCapturing = false;
  DesktopAudioBackend? _activeBackend;
  String? _finalOutputPath;
  String? _systemTrackPath;
  String? _micTrackPath;
  bool _micUsesExternalRecorder = false;

  Process? _linuxSystemProcess;
  Process? _linuxMicProcess;

  bool get isCapturing => _isCapturing;

  /// Final destination WAV path once capture completes.
  String? get activeOutputPath => _finalOutputPath;

  /// Active file currently growing on disk (useful for optional live preview).
  String? get activeLiveAudioPath => _systemTrackPath ?? _finalOutputPath;

  static Future<Directory> _defaultRecordingsDir() async {
    final supportDir = await getApplicationSupportDirectory();
    final dir = Directory(p.join(supportDir.path, 'recordings'));
    await dir.create(recursive: true);
    return dir;
  }

  /// Probes the host operating system for available desktop loopback backends.
  Future<DesktopAudioCapabilities> probeCapabilities() async {
    switch (_platform) {
      case 'linux':
        return _probeLinuxCapabilities();
      case 'windows':
        return _probeChannelCapabilities(
          backend: DesktopAudioBackend.wasapiLoopback,
          nativeDecodeSupported: false,
          description: 'Windows WASAPI Loopback (system audio)',
        );
      case 'macos':
        return _probeChannelCapabilities(
          backend: DesktopAudioBackend.screenCaptureKit,
          nativeDecodeSupported: true,
          description: 'macOS ScreenCaptureKit (system audio + AVAssetReader)',
        );
      default:
        return const DesktopAudioCapabilities.unsupported();
    }
  }

  Future<DesktopAudioCapabilities> _probeLinuxCapabilities() async {
    final hasPwRecord = await _commandExists('pw-record');
    final monitorSource = await _resolveDefaultPulseMonitor();

    if (hasPwRecord) {
      return DesktopAudioCapabilities(
        backend: DesktopAudioBackend.pipeWire,
        systemAudioSupported: true,
        canMixMicrophone: true,
        nativeDecodeSupported: false,
        description: 'Linux PipeWire (pw-record loopback)',
        defaultMonitorSource: monitorSource,
      );
    }

    final hasParec = await _commandExists('parec');
    final hasPactl = await _commandExists('pactl');
    if (hasParec && hasPactl) {
      return DesktopAudioCapabilities(
        backend: DesktopAudioBackend.pulseAudio,
        systemAudioSupported: true,
        canMixMicrophone: true,
        nativeDecodeSupported: false,
        description: 'Linux PulseAudio (parec monitor loopback)',
        defaultMonitorSource: monitorSource ?? '@DEFAULT_MONITOR@',
      );
    }

    return const DesktopAudioCapabilities.unsupported(
      description:
          'Install PipeWire (pw-record) or PulseAudio (parec & pactl) to capture desktop audio on Linux.',
    );
  }

  Future<DesktopAudioCapabilities> _probeChannelCapabilities({
    required DesktopAudioBackend backend,
    required bool nativeDecodeSupported,
    required String description,
  }) async {
    try {
      final supported = await _channel.invokeMethod<bool>(
            'isSystemCaptureSupported',
          ) ??
          false;
      if (!supported) {
        return DesktopAudioCapabilities.unsupported(
          description: '$description is unavailable on this OS version.',
        );
      }
      return DesktopAudioCapabilities(
        backend: backend,
        systemAudioSupported: true,
        canMixMicrophone: true,
        nativeDecodeSupported: nativeDecodeSupported,
        description: description,
      );
    } on MissingPluginException {
      return DesktopAudioCapabilities.unsupported(
        description: '$description native channel is not registered.',
      );
    } on PlatformException catch (e) {
      return DesktopAudioCapabilities.unsupported(
        description: e.message ?? '$description probe failed.',
      );
    }
  }

  Future<bool> _commandExists(String command) async {
    try {
      final result = await _processRunner('which', [command]);
      return result.exitCode == 0 &&
          result.stdout.toString().trim().isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<String?> _resolveDefaultPulseMonitor() async {
    try {
      final result = await _processRunner('pactl', ['get-default-sink']);
      if (result.exitCode != 0) return null;
      final sink = result.stdout.toString().trim();
      if (sink.isEmpty) return null;
      return '$sink.monitor';
    } catch (_) {
      return null;
    }
  }

  /// Starts capturing desktop system audio (and optionally microphone input
  /// mixed into a single 16 kHz mono WAV upon [stopCapture]).
  ///
  /// Returns the target final output WAV path.
  Future<String> startCapture({
    bool includeMicrophone = true,
    String? outputPath,
  }) async {
    if (_isCapturing) {
      throw StateError('Desktop loopback capture is already running.');
    }

    final caps = await probeCapabilities();
    if (!caps.systemAudioSupported) {
      throw UnsupportedError(caps.description);
    }

    final targetPath = outputPath ?? await _allocateRecordingPath();
    await File(targetPath).parent.create(recursive: true);

    final baseNoExt = p.withoutExtension(targetPath);
    final needsDualTrackMix = includeMicrophone &&
        (_micRecorder != null ||
            caps.backend == DesktopAudioBackend.pipeWire ||
            caps.backend == DesktopAudioBackend.pulseAudio);

    final sysPath = needsDualTrackMix ? '${baseNoExt}_sys.wav' : targetPath;
    final micPath = needsDualTrackMix ? '${baseNoExt}_mic.wav' : null;

    _finalOutputPath = targetPath;
    _systemTrackPath = sysPath;
    _micTrackPath = micPath;
    _activeBackend = caps.backend;
    _micUsesExternalRecorder = false;

    try {
      switch (caps.backend) {
        case DesktopAudioBackend.pipeWire:
          await _startLinuxPipeWire(sysPath: sysPath, micPath: micPath);
          break;
        case DesktopAudioBackend.pulseAudio:
          await _startLinuxPulseAudio(
            sysPath: sysPath,
            micPath: micPath,
            monitorSource: caps.defaultMonitorSource ?? '@DEFAULT_MONITOR@',
          );
          break;
        case DesktopAudioBackend.wasapiLoopback:
        case DesktopAudioBackend.screenCaptureKit:
          await _channel.invokeMethod<dynamic>(
            'startSystemCapture',
            <String, Object?>{
              'outputPath': sysPath,
              'sampleRate': kSpeechieSampleRate,
              'channels': 1,
              'includeMicrophone': includeMicrophone,
            },
          );
          if (micPath != null && _micRecorder != null) {
            final actualMic = await _micRecorder.startRecording();
            _micTrackPath = actualMic;
            _micUsesExternalRecorder = true;
          }
          break;
        case DesktopAudioBackend.unsupported:
          throw UnsupportedError(caps.description);
      }

      _isCapturing = true;
      return targetPath;
    } catch (_) {
      await _cleanupOnFailure();
      rethrow;
    }
  }

  Future<void> _startLinuxPipeWire({
    required String sysPath,
    required String? micPath,
  }) async {
    _linuxSystemProcess = await _processStarter('pw-record', [
      '--rate',
      '$kSpeechieSampleRate',
      '--channels',
      '1',
      '--format',
      's16',
      '-P',
      'stream.capture.sink=true',
      sysPath,
    ]);

    if (micPath != null) {
      if (_micRecorder != null) {
        _micTrackPath = await _micRecorder.startRecording();
        _micUsesExternalRecorder = true;
      } else {
        _linuxMicProcess = await _processStarter('pw-record', [
          '--rate',
          '$kSpeechieSampleRate',
          '--channels',
          '1',
          '--format',
          's16',
          micPath,
        ]);
      }
    }
  }

  Future<void> _startLinuxPulseAudio({
    required String sysPath,
    required String? micPath,
    required String monitorSource,
  }) async {
    _linuxSystemProcess = await _processStarter('parec', [
      '--format=s16le',
      '--rate=$kSpeechieSampleRate',
      '--channels=1',
      '--file-format=wav',
      '--device=$monitorSource',
      sysPath,
    ]);

    if (micPath != null) {
      if (_micRecorder != null) {
        _micTrackPath = await _micRecorder.startRecording();
        _micUsesExternalRecorder = true;
      } else {
        _linuxMicProcess = await _processStarter('parec', [
          '--format=s16le',
          '--rate=$kSpeechieSampleRate',
          '--channels=1',
          '--file-format=wav',
          micPath,
        ]);
      }
    }
  }

  /// Stops active capture, finalizes WAV headers, mixes microphone and system
  /// tracks if both were recorded, and returns the final 16 kHz mono WAV path.
  Future<String?> stopCapture({
    double systemGain = 0.85,
    double microphoneGain = 0.85,
  }) async {
    if (!_isCapturing) return null;

    final backend = _activeBackend;
    final finalPath = _finalOutputPath;
    var sysPath = _systemTrackPath;
    var micPath = _micTrackPath;
    final usedExternalMic = _micUsesExternalRecorder;

    _isCapturing = false;
    _activeBackend = null;
    _finalOutputPath = null;
    _systemTrackPath = null;
    _micTrackPath = null;
    _micUsesExternalRecorder = false;

    // 1. Stop native/process streams cleanly.
    if (backend == DesktopAudioBackend.pipeWire ||
        backend == DesktopAudioBackend.pulseAudio) {
      await _stopProcess(_linuxSystemProcess);
      _linuxSystemProcess = null;
      await _stopProcess(_linuxMicProcess);
      _linuxMicProcess = null;
    } else if (backend == DesktopAudioBackend.wasapiLoopback ||
        backend == DesktopAudioBackend.screenCaptureKit) {
      final nativePath =
          await _channel.invokeMethod<String>('stopSystemCapture');
      if (nativePath != null && nativePath.isNotEmpty) {
        sysPath = nativePath;
      }
    }

    if (usedExternalMic && _micRecorder != null) {
      final stoppedMic = await _micRecorder.stop();
      if (stoppedMic != null && stoppedMic.isNotEmpty) {
        micPath = stoppedMic;
      }
    }

    if (finalPath == null) return sysPath;

    // 2. Ensure WAV headers are valid even after SIGINT.
    if (sysPath != null) {
      await finalizeWavHeaderInPlace(sysPath);
    }
    if (micPath != null) {
      await finalizeWavHeaderInPlace(micPath);
    }

    // 3. Mix dual streams if both exist and contain valid WAV payloads.
    final hasSys = sysPath != null && await _isValidNonEmptyWav(sysPath);
    final hasMic = micPath != null && await _isValidNonEmptyWav(micPath);

    if (hasSys && hasMic && sysPath != finalPath) {
      await mixPcm16WavFiles(
        primaryPath: sysPath,
        secondaryPath: micPath,
        outputPath: finalPath,
        primaryGain: systemGain,
        secondaryGain: microphoneGain,
        targetSampleRate: kSpeechieSampleRate,
      );
      await _safeDelete(sysPath);
      await _safeDelete(micPath);
      return finalPath;
    }

    if (hasSys) {
      if (sysPath != finalPath) {
        await File(sysPath).rename(finalPath);
      }
      if (micPath != null && micPath != finalPath) {
        await _safeDelete(micPath);
      }
      return finalPath;
    }

    if (hasMic) {
      if (micPath != finalPath) {
        await File(micPath).rename(finalPath);
      }
      if (sysPath != null && sysPath != finalPath) {
        await _safeDelete(sysPath);
      }
      return finalPath;
    }

    return sysPath ?? finalPath;
  }

  /// Cancels an in-progress capture and removes any temporary files.
  Future<void> cancelCapture() async {
    final backend = _activeBackend;
    final paths = <String?>[_systemTrackPath, _micTrackPath, _finalOutputPath];
    final usedExternalMic = _micUsesExternalRecorder;

    _isCapturing = false;
    _activeBackend = null;
    _finalOutputPath = null;
    _systemTrackPath = null;
    _micTrackPath = null;
    _micUsesExternalRecorder = false;

    if (backend == DesktopAudioBackend.pipeWire ||
        backend == DesktopAudioBackend.pulseAudio) {
      await _stopProcess(_linuxSystemProcess);
      _linuxSystemProcess = null;
      await _stopProcess(_linuxMicProcess);
      _linuxMicProcess = null;
    } else if (backend == DesktopAudioBackend.wasapiLoopback ||
        backend == DesktopAudioBackend.screenCaptureKit) {
      try {
        await _channel.invokeMethod<dynamic>('cancelSystemCapture');
      } catch (_) {
        try {
          await _channel.invokeMethod<dynamic>('stopSystemCapture');
        } catch (_) {}
      }
    }

    if (usedExternalMic && _micRecorder != null) {
      try {
        await _micRecorder.cancel();
      } catch (_) {}
    }

    for (final path in paths) {
      if (path != null) {
        await _safeDelete(path);
      }
    }
  }

  /// Decodes an imported audio/video file (M4A, MP4, MP3, AAC, etc.) into a
  /// 16 kHz mono PCM16 WAV file using the platform's native decoder
  /// (`AVAssetReader` on macOS). Returns `null` if native decoding is not
  /// available on this platform.
  Future<String?> decodeAudioToWav16k({
    required String inputPath,
    required String outputPath,
  }) async {
    if (_platform != 'macos' && _platform != 'windows') {
      return null;
    }
    try {
      return await _channel.invokeMethod<String>(
        'decodeAudioToWav16k',
        <String, Object?>{
          'inputPath': inputPath,
          'outputPath': outputPath,
        },
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<void> dispose() async {
    if (_isCapturing) {
      await cancelCapture();
    }
  }

  Future<String> _allocateRecordingPath() async {
    final dir = await _recordingsDirectoryProvider();
    await dir.create(recursive: true);
    return p.join(dir.path, 'meeting_${_uuid.v4()}.wav');
  }

  Future<void> _cleanupOnFailure() async {
    await _stopProcess(_linuxSystemProcess);
    _linuxSystemProcess = null;
    await _stopProcess(_linuxMicProcess);
    _linuxMicProcess = null;
    if (_micUsesExternalRecorder && _micRecorder != null) {
      try {
        await _micRecorder.cancel();
      } catch (_) {}
    }
    _isCapturing = false;
    _activeBackend = null;
    _finalOutputPath = null;
    _systemTrackPath = null;
    _micTrackPath = null;
    _micUsesExternalRecorder = false;
  }

  Future<void> _stopProcess(Process? process) async {
    if (process == null) return;
    try {
      process.kill(ProcessSignal.sigint);
      await process.exitCode.timeout(
        const Duration(seconds: 2),
        onTimeout: () {
          process.kill(ProcessSignal.sigterm);
          return process.exitCode.timeout(
            const Duration(seconds: 1),
            onTimeout: () {
              process.kill(ProcessSignal.sigkill);
              return -1;
            },
          );
        },
      );
    } catch (_) {
      // Process may have already exited.
    }
  }

  Future<bool> _isValidNonEmptyWav(String path) async {
    final file = File(path);
    if (!await file.exists()) return false;
    final len = await file.length();
    if (len <= 44) return false;
    final headerLen = math.min(len, 512);
    final raf = await file.open();
    try {
      final probe = await raf.read(headerLen);
      return parseWavHeader(probe) != null;
    } finally {
      await raf.close();
    }
  }

  Future<void> _safeDelete(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) {
        await f.delete();
      }
    } catch (_) {}
  }
}
