import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../data/repositories/recording_repository.dart';

/// Retention policy governing automatic or manual cleanup of local audio files
/// while keeping transcripts, speakers, and summaries permanently intact.
enum AudioRetentionPolicy {
  keepForever(null),
  deleteAfter7Days(7),
  deleteAfter30Days(30),
  deleteAfter90Days(90);

  const AudioRetentionPolicy(this.days);

  /// Maximum age in days before an audio file becomes eligible for pruning, or
  /// `null` when audio files should be kept indefinitely.
  final int? days;

  /// Resolves a stored policy name back to an [AudioRetentionPolicy], falling
  /// back to [keepForever].
  static AudioRetentionPolicy fromName(String? value) {
    if (value == null || value.isEmpty) return AudioRetentionPolicy.keepForever;
    return AudioRetentionPolicy.values.firstWhere(
      (p) => p.name == value,
      orElse: () => AudioRetentionPolicy.keepForever,
    );
  }
}

/// Snapshot of disk usage across local recording audio files and how much space
/// can be reclaimed under a given [AudioRetentionPolicy].
@immutable
class AudioStorageReport {
  const AudioStorageReport({
    required this.totalBytes,
    required this.fileCount,
    required this.prunableCount,
    required this.prunableBytes,
  });

  final int totalBytes;
  final int fileCount;
  final int prunableCount;
  final int prunableBytes;

  String get formattedTotalSize => formatBytes(totalBytes);
  String get formattedPrunableSize => formatBytes(prunableBytes);

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}

/// Outcome of pruning expired or all local audio files.
@immutable
class AudioPruneResult {
  const AudioPruneResult({
    required this.prunedCount,
    required this.freedBytes,
  });

  final int prunedCount;
  final int freedBytes;

  String get formattedFreedSize => AudioStorageReport.formatBytes(freedBytes);
}

/// Measures and prunes local audio files on disk while preserving transcripts,
/// speakers, summaries, and action items in SQLite.
class AudioRetentionService {
  /// Inspects all recordings in [repo] and computes current audio disk usage as
  /// well as how many files/bytes exceed [policy].
  static Future<AudioStorageReport> inspectStorage(
    RecordingRepository repo, {
    AudioRetentionPolicy policy = AudioRetentionPolicy.keepForever,
    DateTime? now,
  }) async {
    final recordings = await repo.listRecordings();
    final referenceNow = now ?? DateTime.now();
    final cutoff = policy.days != null
        ? referenceNow.subtract(Duration(days: policy.days!))
        : null;

    var totalBytes = 0;
    var fileCount = 0;
    var prunableCount = 0;
    var prunableBytes = 0;

    for (final rec in recordings) {
      if (rec.audioDeleted || rec.audioPath == null || rec.audioPath!.isEmpty) {
        continue;
      }
      final file = File(rec.audioPath!);
      if (!await file.exists()) {
        continue;
      }
      final size = await file.length();
      fileCount++;
      totalBytes += size;

      if (cutoff != null && rec.createdAt.isBefore(cutoff)) {
        prunableCount++;
        prunableBytes += size;
      }
    }

    return AudioStorageReport(
      totalBytes: totalBytes,
      fileCount: fileCount,
      prunableCount: prunableCount,
      prunableBytes: prunableBytes,
    );
  }

  /// Deletes ONLY the audio files of recordings older than [policy.days] via
  /// [RecordingRepository.deleteAudioOnly], keeping all transcripts, speakers,
  /// summaries, and action items intact.
  static Future<AudioPruneResult> pruneExpiredAudio({
    required RecordingRepository repo,
    required AudioRetentionPolicy policy,
    DateTime? now,
  }) async {
    if (policy.days == null) {
      return const AudioPruneResult(prunedCount: 0, freedBytes: 0);
    }

    final recordings = await repo.listRecordings();
    final referenceNow = now ?? DateTime.now();
    final cutoff = referenceNow.subtract(Duration(days: policy.days!));

    var prunedCount = 0;
    var freedBytes = 0;

    for (final rec in recordings) {
      if (rec.audioDeleted || rec.audioPath == null || rec.audioPath!.isEmpty) {
        continue;
      }
      if (!rec.createdAt.isBefore(cutoff)) {
        continue;
      }

      final file = File(rec.audioPath!);
      final existed = await file.exists();
      final size = existed ? await file.length() : 0;

      await repo.deleteAudioOnly(rec.id);

      if (existed) {
        prunedCount++;
        freedBytes += size;
      }
    }

    return AudioPruneResult(
      prunedCount: prunedCount,
      freedBytes: freedBytes,
    );
  }

  /// Deletes all local audio files across the library while preserving every
  /// transcript, speaker, summary, and action item.
  static Future<AudioPruneResult> pruneAllAudio({
    required RecordingRepository repo,
  }) async {
    final recordings = await repo.listRecordings();

    var prunedCount = 0;
    var freedBytes = 0;

    for (final rec in recordings) {
      if (rec.audioDeleted || rec.audioPath == null || rec.audioPath!.isEmpty) {
        continue;
      }

      final file = File(rec.audioPath!);
      final existed = await file.exists();
      final size = existed ? await file.length() : 0;

      await repo.deleteAudioOnly(rec.id);

      if (existed) {
        prunedCount++;
        freedBytes += size;
      }
    }

    return AudioPruneResult(
      prunedCount: prunedCount,
      freedBytes: freedBytes,
    );
  }
}
