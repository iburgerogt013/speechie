import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../audio/desktop_loopback_service.dart';

/// A single interim transcript segment emitted while recording is in progress.
@immutable
class LiveTranscriptSegment {
  const LiveTranscriptSegment({
    required this.startMs,
    required this.endMs,
    required this.text,
    this.isInterim = true,
  });

  final int startMs;
  final int endMs;
  final String text;
  final bool isInterim;

  LiveTranscriptSegment copyWith({
    int? startMs,
    int? endMs,
    String? text,
    bool? isInterim,
  }) {
    return LiveTranscriptSegment(
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      text: text ?? this.text,
      isInterim: isInterim ?? this.isInterim,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is LiveTranscriptSegment &&
            other.startMs == startMs &&
            other.endMs == endMs &&
            other.text == text &&
            other.isInterim == isInterim);
  }

  @override
  int get hashCode => Object.hash(startMs, endMs, text, isInterim);

  @override
  String toString() =>
      'LiveTranscriptSegment($startMs..${endMs}ms, interim=$isInterim, "$text")';
}

/// A valid standalone WAV slice extracted from a growing recording file for
/// rolling-window live transcription.
@immutable
class LiveTranscriptionChunk {
  const LiveTranscriptionChunk({
    required this.chunkWavPath,
    required this.wavBytes,
    required this.windowStartMs,
    required this.windowEndMs,
    required this.overlapMs,
    required this.chunkIndex,
  });

  /// Path to a temporary valid RIFF/WAVE file containing this chunk's audio.
  /// Automatically deleted after the [ChunkTranscriber] Future completes.
  final String chunkWavPath;

  /// Complete valid RIFF/WAVE byte buffer for this chunk.
  final Uint8List wavBytes;

  /// Start offset of this chunk relative to the beginning of the recording.
  final int windowStartMs;

  /// End offset of this chunk relative to the beginning of the recording.
  final int windowEndMs;

  /// Overlap duration included from the end of the previous window.
  final int overlapMs;

  /// Zero-based sequential chunk number within the live session.
  final int chunkIndex;

  int get durationMs => math.max(0, windowEndMs - windowStartMs);
}

/// Callback invoked for each rolling audio window.
///
/// Implementations (such as a `SpeechieCoreBridge` / whisper.cpp adapter)
/// should return [LiveTranscriptSegment]s whose `startMs`/`endMs` are relative
/// to the start of [chunk] (`0..chunk.durationMs`); [LiveTranscriptionService]
/// shifts them into recording-absolute timestamps automatically.
typedef ChunkTranscriber = Future<List<LiveTranscriptSegment>> Function(
  LiveTranscriptionChunk chunk,
);

/// Lifecycle states for [LiveTranscriptionService].
enum LiveTranscriptionState {
  idle,
  running,
  paused,
  stopping,
  readyForRefinement,
  disposed,
}

/// Result returned by [LiveTranscriptionService.stop], exposing the complete
/// interim preview and signaling readiness for the final full-file accuracy +
/// speaker diarization refinement pass.
@immutable
class LiveTranscriptionSummary {
  const LiveTranscriptionSummary({
    required this.audioPath,
    required this.interimSegments,
    required this.fullInterimText,
    required this.processedAudioMs,
    required this.readyForFinalRefinement,
  });

  final String audioPath;
  final List<LiveTranscriptSegment> interimSegments;
  final String fullInterimText;
  final int processedAudioMs;
  final bool readyForFinalRefinement;
}

/// Optional real-time rolling-window transcription controller for capable
/// devices when the user enables "Live-transcriptie tijdens opnemen" in
/// Settings.
///
/// Periodically slices newly recorded PCM data from a growing WAV file into
/// valid standalone WAV chunks (e.g., every 4.5 seconds with 0.5s overlap),
/// invokes an injectable [ChunkTranscriber], deduplicates boundary words
/// across overlapping windows, and emits live preview updates on
/// [segmentsStream]. Upon [stop], it flushes any remaining audio and signals
/// readiness for the final full-file transcription + speaker diarization pass.
class LiveTranscriptionService {
  LiveTranscriptionService({
    required this._transcriber,
    this.pollInterval = const Duration(milliseconds: 4500),
    this.overlapDuration = const Duration(milliseconds: 500),
    this.minNewAudioDuration = const Duration(milliseconds: 1000),
    this.maxChunkWindowDuration = const Duration(seconds: 15),
    this.maxOverlapWords = 8,
    this.autoStartTimer = true,
    this.onError,
    this._tempDirectory,
  });

  final ChunkTranscriber _transcriber;
  final Duration pollInterval;
  final Duration overlapDuration;
  final Duration minNewAudioDuration;
  final Duration maxChunkWindowDuration;
  final int maxOverlapWords;
  final bool autoStartTimer;
  final void Function(Object error, StackTrace stackTrace)? onError;
  final Directory? _tempDirectory;

  final _segmentsController =
      StreamController<List<LiveTranscriptSegment>>.broadcast();
  final _stateController =
      StreamController<LiveTranscriptionState>.broadcast();

  final List<LiveTranscriptSegment> _segments = <LiveTranscriptSegment>[];

  Timer? _timer;
  String? _audioPath;
  Directory? _sessionTempDir;
  LiveTranscriptionState _state = LiveTranscriptionState.idle;
  int _processedPcmBytes = 0;
  int _processedAudioMs = 0;
  int _chunkIndex = 0;
  Future<bool>? _inFlightChunk;
  Object? _lastError;

  static final RegExp _edgePunctuation = RegExp(
    r'^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$',
    unicode: true,
  );
  static final RegExp _whitespace = RegExp(r'\s+');

  /// Emits an immutable snapshot of all interim segments whenever new text is
  /// recognized during recording.
  Stream<List<LiveTranscriptSegment>> get segmentsStream =>
      _segmentsController.stream;

  /// Emits lifecycle transitions (`running`, `paused`, `readyForRefinement`, etc.).
  Stream<LiveTranscriptionState> get stateStream => _stateController.stream;

  LiveTranscriptionState get state => _state;

  bool get isRunning => _state == LiveTranscriptionState.running;

  bool get isReadyForFinalRefinement =>
      _state == LiveTranscriptionState.readyForRefinement;

  List<LiveTranscriptSegment> get currentSegments =>
      List<LiveTranscriptSegment>.unmodifiable(_segments);

  String get currentTranscriptText => _segments
      .map((s) => s.text.trim())
      .where((t) => t.isNotEmpty)
      .join(' ');

  int get processedAudioMs => _processedAudioMs;

  Object? get lastError => _lastError;

  /// Extracts a frame-aligned PCM16 slice from [fullWavBytes] and wraps it in
  /// a valid 44-byte RIFF/WAVE header.
  static Uint8List? extractWavChunkBytes({
    required Uint8List fullWavBytes,
    required int startPcmByteOffset,
    required int endPcmByteOffset,
    WavHeaderInfo? headerInfo,
  }) {
    final info = headerInfo ?? parseWavHeader(fullWavBytes);
    if (info == null || info.blockAlign <= 0) return null;

    final availablePcm = math.max(0, fullWavBytes.length - info.dataOffset);
    final alignedAvail = availablePcm - (availablePcm % info.blockAlign);
    if (alignedAvail <= 0) return null;

    final clampedStart = startPcmByteOffset.clamp(0, alignedAvail);
    final clampedEnd = endPcmByteOffset.clamp(0, alignedAvail);

    final alignedStart = clampedStart - (clampedStart % info.blockAlign);
    final alignedEnd = clampedEnd - (clampedEnd % info.blockAlign);
    final sliceLength = alignedEnd - alignedStart;
    if (sliceLength <= 0) return null;

    final out = Uint8List(44 + sliceLength);
    out.setRange(
      0,
      44,
      buildPcm16WavHeader(
        dataByteLength: sliceLength,
        sampleRate: info.sampleRate,
        numChannels: info.numChannels,
      ),
    );
    out.setRange(
      44,
      44 + sliceLength,
      fullWavBytes,
      info.dataOffset + alignedStart,
    );
    return out;
  }

  /// Removes overlapping boundary words shared between the end of
  /// [existingText] and the start of [incomingText].
  ///
  /// Matching is case- and edge-punctuation-insensitive while preserving the
  /// original casing and punctuation of the non-overlapping remainder of
  /// [incomingText].
  static String deduplicateBoundaryText(
    String existingText,
    String incomingText, {
    int maxOverlapWords = 8,
  }) {
    final cleanIncoming = incomingText.trim();
    if (cleanIncoming.isEmpty) return '';

    final cleanExisting = existingText.trim();
    if (cleanExisting.isEmpty) return cleanIncoming;

    final existingWords = cleanExisting.split(_whitespace);
    final incomingWords = cleanIncoming.split(_whitespace);

    final existingNorm = existingWords.map(_normalizeToken).toList();
    final incomingNorm = incomingWords.map(_normalizeToken).toList();

    final maxK = math.min(
      maxOverlapWords,
      math.min(existingNorm.length, incomingNorm.length),
    );

    var overlapLen = 0;
    for (var k = maxK; k >= 1; k--) {
      var matches = true;
      var hasNonEmptyToken = false;
      for (var i = 0; i < k; i++) {
        final e = existingNorm[existingNorm.length - k + i];
        final inc = incomingNorm[i];
        if (e.isEmpty || inc.isEmpty) {
          matches = false;
          break;
        }
        hasNonEmptyToken = true;
        if (e != inc) {
          matches = false;
          break;
        }
      }
      if (matches && hasNonEmptyToken) {
        overlapLen = k;
        break;
      }
    }

    if (overlapLen == 0) return cleanIncoming;
    if (overlapLen >= incomingWords.length) return '';
    return incomingWords.sublist(overlapLen).join(' ').trim();
  }

  static String _normalizeToken(String token) {
    return token.toLowerCase().replaceAll(_edgePunctuation, '').trim();
  }

  /// Begins watching [growingWavPath] and transcribing rolling audio windows.
  Future<void> start(String growingWavPath) async {
    if (_state == LiveTranscriptionState.disposed) {
      throw StateError('Cannot start a disposed LiveTranscriptionService.');
    }
    if (_state == LiveTranscriptionState.running ||
        _state == LiveTranscriptionState.paused) {
      throw StateError('LiveTranscriptionService is already active.');
    }

    _audioPath = growingWavPath;
    _segments.clear();
    _processedPcmBytes = 0;
    _processedAudioMs = 0;
    _chunkIndex = 0;
    _lastError = null;

    final baseTemp = _tempDirectory ?? Directory.systemTemp;
    _sessionTempDir = await baseTemp.createTemp('speechie_live_');

    _setState(LiveTranscriptionState.running);
    _emitSegments();

    if (autoStartTimer) {
      _timer?.cancel();
      _timer = Timer.periodic(pollInterval, (_) {
        if (_state == LiveTranscriptionState.running) {
          unawaited(processAvailableAudio());
        }
      });
    }
  }

  /// Temporarily pauses periodic polling while keeping accumulated preview text.
  void pause() {
    if (_state != LiveTranscriptionState.running) return;
    _setState(LiveTranscriptionState.paused);
  }

  /// Resumes periodic polling after [pause].
  void resume() {
    if (_state != LiveTranscriptionState.paused) return;
    _setState(LiveTranscriptionState.running);
  }

  /// Reads newly recorded audio bytes from the growing WAV file, slices a valid
  /// rolling window with overlap, transcribes it, and emits updated segments.
  ///
  /// Returns `true` if a new chunk was processed, or `false` if skipped (e.g.,
  /// insufficient new audio, paused, or another chunk is already in flight).
  Future<bool> processAvailableAudio({bool isFinalFlush = false}) {
    if (_state == LiveTranscriptionState.disposed || _audioPath == null) {
      return Future<bool>.value(false);
    }
    if (!isFinalFlush && _state != LiveTranscriptionState.running) {
      return Future<bool>.value(false);
    }
    if (_inFlightChunk != null) {
      return Future<bool>.value(false);
    }

    final future = _runChunkPass(isFinalFlush: isFinalFlush);
    _inFlightChunk = future;
    future.whenComplete(() {
      if (identical(_inFlightChunk, future)) {
        _inFlightChunk = null;
      }
    });
    return future;
  }

  Future<bool> _runChunkPass({required bool isFinalFlush}) async {
    final path = _audioPath;
    if (path == null) return false;

    final file = File(path);
    if (!await file.exists()) return false;

    Uint8List fullBytes;
    try {
      fullBytes = await file.readAsBytes();
    } catch (_) {
      return false;
    }

    final header = parseWavHeader(fullBytes);
    if (header == null || header.byteRate <= 0 || header.blockAlign <= 0) {
      return false;
    }

    final rawAvail = math.max(0, fullBytes.length - header.dataOffset);
    final availablePcmBytes = rawAvail - (rawAvail % header.blockAlign);
    final newBytes = availablePcmBytes - _processedPcmBytes;
    if (newBytes <= 0) return false;

    final minDuration = isFinalFlush
        ? const Duration(milliseconds: 250)
        : minNewAudioDuration;
    final minNewBytes = _durationToAlignedBytes(minDuration, header);
    if (newBytes < minNewBytes) return false;

    final overlapBytes = _processedPcmBytes == 0
        ? 0
        : _durationToAlignedBytes(overlapDuration, header);
    final maxWindowBytes =
        _durationToAlignedBytes(maxChunkWindowDuration, header);

    final windowStartByte = math.max(0, _processedPcmBytes - overlapBytes);
    final uncappedEndByte = availablePcmBytes;
    final windowEndByte = maxWindowBytes > 0
        ? math.min(uncappedEndByte, windowStartByte + maxWindowBytes)
        : uncappedEndByte;

    if (windowEndByte <= _processedPcmBytes) return false;

    final wavBytes = extractWavChunkBytes(
      fullWavBytes: fullBytes,
      startPcmByteOffset: windowStartByte,
      endPcmByteOffset: windowEndByte,
      headerInfo: header,
    );
    if (wavBytes == null) return false;

    final windowStartMs = (windowStartByte * 1000) ~/ header.byteRate;
    final windowEndMs = (windowEndByte * 1000) ~/ header.byteRate;
    final actualOverlapMs = _processedPcmBytes > windowStartByte
        ? ((_processedPcmBytes - windowStartByte) * 1000) ~/ header.byteRate
        : 0;

    final chunkIdx = _chunkIndex++;
    final tempDir = _sessionTempDir ?? (_tempDirectory ?? Directory.systemTemp);
    await tempDir.create(recursive: true);
    final chunkPath = p.join(tempDir.path, 'chunk_$chunkIdx.wav');
    await File(chunkPath).writeAsBytes(wavBytes, flush: true);

    final chunk = LiveTranscriptionChunk(
      chunkWavPath: chunkPath,
      wavBytes: wavBytes,
      windowStartMs: windowStartMs,
      windowEndMs: windowEndMs,
      overlapMs: actualOverlapMs,
      chunkIndex: chunkIdx,
    );

    try {
      final rawSegments = await _transcriber(chunk);
      if (_state == LiveTranscriptionState.disposed) return false;

      _processedPcmBytes = windowEndByte;
      _processedAudioMs = windowEndMs;

      final added = _mergeChunkSegments(
        rawSegments,
        windowStartMs: windowStartMs,
        windowEndMs: windowEndMs,
      );
      if (added) {
        _emitSegments();
      }
      return true;
    } catch (error, stackTrace) {
      _lastError = error;
      onError?.call(error, stackTrace);
      return false;
    } finally {
      try {
        final f = File(chunkPath);
        if (await f.exists()) {
          await f.delete();
        }
      } catch (_) {}
    }
  }

  bool _mergeChunkSegments(
    List<LiveTranscriptSegment> incoming, {
    required int windowStartMs,
    required int windowEndMs,
  }) {
    if (incoming.isEmpty) return false;

    var addedAny = false;
    var atBoundary = _segments.isNotEmpty;

    for (final raw in incoming) {
      var text = raw.text.trim();
      if (text.isEmpty) continue;

      if (atBoundary) {
        text = deduplicateBoundaryText(
          _trailingContextText(),
          text,
          maxOverlapWords: maxOverlapWords,
        );
        if (text.isEmpty) {
          // Entire segment fell within the overlap; stay at boundary for next.
          continue;
        }
        atBoundary = false;
      }

      final absStart = windowStartMs + math.max<int>(0, raw.startMs);
      final rawEnd =
          raw.endMs > raw.startMs ? raw.endMs : (windowEndMs - windowStartMs);
      final absEnd = math.max<int>(absStart, windowStartMs + rawEnd);

      _segments.add(
        LiveTranscriptSegment(
          startMs: absStart,
          endMs: absEnd,
          text: text,
          isInterim: true,
        ),
      );
      addedAny = true;
    }

    return addedAny;
  }

  String _trailingContextText() {
    if (_segments.isEmpty) return '';
    final tailWords = <String>[];
    final targetWords = maxOverlapWords + 4;
    for (var i = _segments.length - 1; i >= 0 && tailWords.length < targetWords; i--) {
      final words = _segments[i].text.trim().split(_whitespace);
      for (var j = words.length - 1; j >= 0 && tailWords.length < targetWords; j--) {
        if (words[j].isNotEmpty) {
          tailWords.add(words[j]);
        }
      }
    }
    return tailWords.reversed.join(' ');
  }

  int _durationToAlignedBytes(Duration duration, WavHeaderInfo header) {
    final raw = (duration.inMilliseconds * header.byteRate) ~/ 1000;
    return math.max(0, raw - (raw % header.blockAlign));
  }

  /// Stops rolling live transcription, waits for any in-flight chunk, flushes
  /// trailing audio, and returns a [LiveTranscriptionSummary] signaling that
  /// the recording is ready for the final full-file accuracy + speaker
  /// diarization refinement pass.
  Future<LiveTranscriptionSummary> stop({bool flushRemaining = true}) async {
    _timer?.cancel();
    _timer = null;

    final path = _audioPath ?? '';

    if (_state != LiveTranscriptionState.disposed) {
      _setState(LiveTranscriptionState.stopping);
    }

    final inFlight = _inFlightChunk;
    if (inFlight != null) {
      try {
        await inFlight;
      } catch (_) {}
    }

    if (flushRemaining && _state != LiveTranscriptionState.disposed) {
      // Drain remaining chunks up to end of file (bounded loop for safety).
      for (var pass = 0; pass < 8; pass++) {
        final didProcess = await processAvailableAudio(isFinalFlush: true);
        if (!didProcess) break;
      }
    }

    await _cleanupTempDir();

    if (_state != LiveTranscriptionState.disposed) {
      _setState(LiveTranscriptionState.readyForRefinement);
    }

    return LiveTranscriptionSummary(
      audioPath: path,
      interimSegments: List<LiveTranscriptSegment>.unmodifiable(_segments),
      fullInterimText: currentTranscriptText,
      processedAudioMs: _processedAudioMs,
      readyForFinalRefinement: _state == LiveTranscriptionState.readyForRefinement,
    );
  }

  /// Permanently shuts down this service and closes all streams.
  Future<void> dispose() async {
    if (_state == LiveTranscriptionState.disposed) return;

    _timer?.cancel();
    _timer = null;
    _setState(LiveTranscriptionState.disposed);

    final inFlight = _inFlightChunk;
    if (inFlight != null) {
      try {
        await inFlight;
      } catch (_) {}
    }

    await _cleanupTempDir();
    await _segmentsController.close();
    await _stateController.close();
  }

  void _setState(LiveTranscriptionState next) {
    _state = next;
    if (!_stateController.isClosed) {
      _stateController.add(next);
    }
  }

  void _emitSegments() {
    if (!_segmentsController.isClosed) {
      _segmentsController.add(
        List<LiveTranscriptSegment>.unmodifiable(_segments),
      );
    }
  }

  Future<void> _cleanupTempDir() async {
    final dir = _sessionTempDir;
    _sessionTempDir = null;
    if (dir != null) {
      try {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      } catch (_) {}
    }
  }
}
