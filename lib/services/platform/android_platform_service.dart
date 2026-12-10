import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Result returned by native Android `MediaExtractor` + `MediaCodec` decoding
/// into a 16 kHz mono 16-bit PCM WAV file.
@immutable
class DecodedAudioWavResult {
  const DecodedAudioWavResult({
    required this.path,
    required this.durationMs,
    this.sampleRate = 16000,
    this.channelCount = 1,
    this.sampleCount = 0,
  });

  factory DecodedAudioWavResult.fromMap(Map<Object?, Object?> map) {
    final path = map['path'];
    if (path is! String || path.isEmpty) {
      throw const FormatException('Missing or invalid "path" in decode result.');
    }
    return DecodedAudioWavResult(
      path: path,
      durationMs: _asInt(map['durationMs']),
      sampleRate: _asInt(map['sampleRate'], fallback: 16000),
      channelCount: _asInt(map['channelCount'], fallback: 1),
      sampleCount: _asInt(map['sampleCount']),
    );
  }

  final String path;
  final int durationMs;
  final int sampleRate;
  final int channelCount;
  final int sampleCount;

  static int _asInt(Object? value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return fallback;
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is DecodedAudioWavResult &&
            other.path == path &&
            other.durationMs == durationMs &&
            other.sampleRate == sampleRate &&
            other.channelCount == channelCount &&
            other.sampleCount == sampleCount;
  }

  @override
  int get hashCode =>
      Object.hash(path, durationMs, sampleRate, channelCount, sampleCount);

  @override
  String toString() {
    return 'DecodedAudioWavResult(path: $path, durationMs: $durationMs, '
        'sampleRate: $sampleRate, channelCount: $channelCount, '
        'sampleCount: $sampleCount)';
  }
}

/// Bridges Dart to Speechie's Android platform capabilities:
/// - Microphone Foreground Service (`RecordingForegroundService`)
/// - Cold-start and warm-start `ACTION_SEND` / `ACTION_SEND_MULTIPLE` media
///   share intents (`audio/*` and `video/*`)
/// - Native `MediaExtractor` + `MediaCodec` decoding to 16 kHz mono PCM WAV
///
/// Gracefully no-ops on all non-Android platforms (Windows, macOS, Linux, iOS,
/// Web) so callers can invoke it unconditionally.
class AndroidPlatformService {
  AndroidPlatformService({
    MethodChannel? methodChannel,
    EventChannel? shareEventChannel,
    this.isAndroidOverride,
  })  : _methodChannel =
            methodChannel ?? const MethodChannel(methodChannelName),
        _shareEventChannel =
            shareEventChannel ?? const EventChannel(shareEventChannelName);

  static const String methodChannelName = 'org.speechie.speechie/platform';
  static const String shareEventChannelName =
      'org.speechie.speechie/share_events';

  final MethodChannel _methodChannel;
  final EventChannel _shareEventChannel;

  /// Optional platform override for deterministic unit testing.
  @visibleForTesting
  final bool? isAndroidOverride;

  Stream<List<String>>? _cachedShareStream;

  /// Whether Android platform channels are active on the current platform.
  bool get isSupported =>
      isAndroidOverride ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  /// Starts the Android microphone foreground service to keep long recordings
  /// running reliably when the screen locks or the user switches apps.
  ///
  /// Returns `false` on non-Android platforms or if the platform channel is
  /// unavailable.
  Future<bool> startForegroundRecording({String? title}) async {
    if (!isSupported) return false;
    try {
      final started = await _methodChannel.invokeMethod<bool>(
        'startForegroundRecording',
        <String, Object?>{'title': title},
      );
      return started ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Updates the ongoing foreground recording notification metadata.
  ///
  /// Returns `false` on non-Android platforms or if the platform channel is
  /// unavailable.
  Future<bool> updateForegroundRecording({
    String? title,
    int? elapsedMs,
    bool? isPaused,
  }) async {
    if (!isSupported) return false;
    try {
      final updated = await _methodChannel.invokeMethod<bool>(
        'updateForegroundRecording',
        <String, Object?>{
          'title': ?title,
          'elapsedMs': ?elapsedMs,
          'isPaused': ?isPaused,
        },
      );
      return updated ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Stops the Android microphone foreground service and removes its ongoing
  /// notification.
  ///
  /// Returns `false` on non-Android platforms or if the platform channel is
  /// unavailable.
  Future<bool> stopForegroundRecording() async {
    if (!isSupported) return false;
    try {
      final stopped = await _methodChannel.invokeMethod<bool>(
        'stopForegroundRecording',
      );
      return stopped ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Returns and consumes any local cache paths copied from a cold-start
  /// `ACTION_SEND` / `ACTION_SEND_MULTIPLE` share intent.
  ///
  /// Returns an empty list on non-Android platforms.
  Future<List<String>> getInitialSharedAudioPaths() async {
    if (!isSupported) return const <String>[];
    try {
      final raw = await _methodChannel.invokeMethod<List<Object?>>(
        'getInitialSharedAudioPaths',
      );
      return _normalizePathBatch(raw);
    } on MissingPluginException {
      return const <String>[];
    }
  }

  /// Emits batches of local cache file paths whenever the user shares audio or
  /// video files into Speechie while the app is already running (`onNewIntent`).
  ///
  /// Returns an empty stream on non-Android platforms.
  Stream<List<String>> get sharedAudioPathsStream {
    if (!isSupported) return const Stream<List<String>>.empty();
    return _cachedShareStream ??= _shareEventChannel
        .receiveBroadcastStream()
        .map(_normalizePathBatch)
        .where((batch) => batch.isNotEmpty);
  }

  /// Decodes an audio or video file (M4A, AAC, MP3, OGG, MP4, etc.) on a
  /// native Android background thread into a 16 kHz mono 16-bit PCM WAV file.
  ///
  /// Returns `null` on non-Android platforms or when the platform channel is
  /// unavailable. Re-throws [PlatformException] if native decoding fails.
  Future<DecodedAudioWavResult?> decodeAudioToWav16k({
    required String inputPath,
    required String outputPath,
  }) async {
    if (!isSupported) return null;
    if (inputPath.trim().isEmpty) {
      throw ArgumentError.value(inputPath, 'inputPath', 'Must not be empty');
    }
    if (outputPath.trim().isEmpty) {
      throw ArgumentError.value(outputPath, 'outputPath', 'Must not be empty');
    }

    try {
      final raw = await _methodChannel.invokeMethod<Map<Object?, Object?>>(
        'decodeAudioToWav16k',
        <String, Object>{
          'inputPath': inputPath,
          'outputPath': outputPath,
        },
      );
      if (raw == null) return null;
      return DecodedAudioWavResult.fromMap(raw);
    } on MissingPluginException {
      return null;
    }
  }

  static List<String> _normalizePathBatch(Object? event) {
    if (event is String) {
      final trimmed = event.trim();
      return trimmed.isEmpty ? const <String>[] : <String>[trimmed];
    }
    if (event is Iterable<Object?>) {
      return event
          .whereType<String>()
          .map((path) => path.trim())
          .where((path) => path.isNotEmpty)
          .toList(growable: false);
    }
    return const <String>[];
  }
}
