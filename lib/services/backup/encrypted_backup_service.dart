import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../data/repositories/recording_repository.dart';
import '../../domain/models/recording.dart';

/// Thrown when decrypting or authenticating an encrypted Speechie backup fails
/// (for example due to an incorrect passphrase or tampered ciphertext/MAC).
class BackupDecryptionException implements Exception {
  const BackupDecryptionException(this.message);

  final String message;

  @override
  String toString() => 'BackupDecryptionException: $message';
}

/// Metadata inspected from a `.speechie-backup.zip` archive without decrypting
/// its payload.
@immutable
class BackupArchiveInfo {
  const BackupArchiveInfo({
    required this.isEncrypted,
    required this.schemaVersion,
    required this.format,
    required this.recordingCount,
    required this.includesAudio,
    this.exportedAt,
    this.kdf,
    this.iterations,
  });

  final bool isEncrypted;
  final int schemaVersion;
  final String format;
  final int recordingCount;
  final bool includesAudio;
  final DateTime? exportedAt;
  final String? kdf;
  final int? iterations;
}

/// Summary of entities restored by [EncryptedBackupService.importEncryptedBackup].
@immutable
class BackupImportResult {
  const BackupImportResult({
    required this.importedRecordings,
    required this.skippedDuplicates,
    required this.importedFolders,
    required this.importedCustomStyles,
    required this.restoredAudioFiles,
    this.warnings = const [],
  });

  final int importedRecordings;
  final int skippedDuplicates;
  final int importedFolders;
  final int importedCustomStyles;
  final int restoredAudioFiles;
  final List<String> warnings;
}

/// Password-encrypted local backup and restore engine for Speechie libraries.
///
/// Encrypted `.speechie-backup.zip` archives use PBKDF2-HMAC-SHA256 key
/// derivation and AES-256-GCM authenticated encryption:
/// - Outer ZIP:
///   - `manifest.json`: KDF parameters, salt, nonce, format & recording counts.
///   - `payload.enc`: AES-256-GCM ciphertext concatenated with its 16-byte MAC.
/// - Inner ZIP (decrypted from `payload.enc`):
///   - `library.json`: Full structured export of folders, custom styles,
///     recordings, speakers, transcript segments, summaries, and action items.
///   - `audio/<recording_id><ext>`: Optional original audio files.
class EncryptedBackupService {
  static const int currentSchemaVersion = 1;
  static const String encryptedFormatV1 = 'speechie-encrypted-backup-v1';
  static const String legacyFormatV1 = 'speechie-legacy-backup-v1';
  static const String kdfName = 'pbkdf2-hmac-sha256';
  static const int defaultPbkdf2Iterations = 120000;
  static const int _saltLengthBytes = 16;
  static const int _nonceLengthBytes = 12;
  static const int _gcmMacLengthBytes = 16;
  static const int _maxPbkdf2Iterations = 10000000;

  static const _manifestFileName = 'manifest.json';
  static const _payloadFileName = 'payload.enc';
  static const _libraryFileName = 'library.json';
  static const _legacyRecordingFileName = 'recording.json';

  static final AesGcm _aesGcm = AesGcm.with256bits();
  static const _uuid = Uuid();

  /// Exports either the entire Speechie library or a single recording (when
  /// [singleRecordingId] is provided) into a password-encrypted
  /// `.speechie-backup.zip` archive.
  static Future<Uint8List> exportEncryptedBackup({
    required RecordingRepository repo,
    required String passphrase,
    bool includeAudio = false,
    String? singleRecordingId,
    int pbkdf2Iterations = defaultPbkdf2Iterations,
  }) async {
    if (passphrase.trim().isEmpty) {
      throw ArgumentError.value(
        passphrase,
        'passphrase',
        'Passphrase must not be empty.',
      );
    }
    if (pbkdf2Iterations < 1 || pbkdf2Iterations > _maxPbkdf2Iterations) {
      throw ArgumentError.value(
        pbkdf2Iterations,
        'pbkdf2Iterations',
        'PBKDF2 iterations must be between 1 and $_maxPbkdf2Iterations.',
      );
    }

    final allFolders = await repo.listFolders();
    final List<Folder> exportedFolders;
    final List<CustomSummaryStyle> exportedStyles;
    final List<RecordingDetail> details = [];

    if (singleRecordingId != null) {
      final detail = await repo.getRecordingDetail(singleRecordingId);
      if (detail == null) {
        throw StateError('Recording not found: $singleRecordingId');
      }
      details.add(detail);
      final targetFolderId = detail.recording.folderId;
      exportedFolders = targetFolderId == null
          ? const []
          : allFolders.where((f) => f.id == targetFolderId).toList();
      exportedStyles = const [];
    } else {
      exportedFolders = allFolders;
      exportedStyles = await repo.listCustomStyles();
      final recordings = await repo.listRecordings();
      for (final rec in recordings) {
        final detail = await repo.getRecordingDetail(rec.id);
        if (detail != null) {
          details.add(detail);
        }
      }
    }

    final innerArchive = Archive();
    final recordingEntries = <Map<String, Object?>>[];
    final speakerEntries = <Map<String, Object?>>[];
    final segmentEntries = <Map<String, Object?>>[];
    final summaryEntries = <Map<String, Object?>>[];
    final actionItemEntries = <Map<String, Object?>>[];
    var bundledAudioCount = 0;

    for (final detail in details) {
      final rec = detail.recording;
      String? audioArchiveEntry;
      String? audioExtension;

      if (includeAudio &&
          !rec.audioDeleted &&
          rec.audioPath != null &&
          rec.audioPath!.isNotEmpty) {
        final audioFile = File(rec.audioPath!);
        if (await audioFile.exists()) {
          final rawExt = p.extension(rec.audioPath!);
          audioExtension = rawExt.isNotEmpty ? rawExt : '.wav';
          audioArchiveEntry = 'audio/${rec.id}$audioExtension';
          final audioBytes = await audioFile.readAsBytes();
          innerArchive.addFile(
            ArchiveFile(audioArchiveEntry, audioBytes.length, audioBytes),
          );
          bundledAudioCount++;
        }
      }

      recordingEntries.add({
        'id': rec.id,
        'title': rec.title,
        'folder_id': rec.folderId,
        'audio_path': rec.audioPath,
        'audio_archive_entry': audioArchiveEntry,
        'audio_extension': audioExtension,
        'audio_deleted': rec.audioDeleted,
        'duration_ms': rec.durationMs,
        'language_code': rec.languageCode,
        'source_type': rec.source.name,
        'status': rec.status.name,
        'diarization_enabled': rec.diarizationEnabled,
        'created_at': rec.createdAt.toUtc().toIso8601String(),
        'updated_at': rec.updatedAt.toUtc().toIso8601String(),
        'tags': rec.tags,
      });

      for (final spk in detail.speakers) {
        speakerEntries.add({
          'id': spk.id,
          'recording_id': spk.recordingId,
          'speaker_index': spk.speakerIndex,
          'default_label': spk.defaultLabel,
          'custom_name': spk.customName,
          'color_index': spk.colorIndex,
        });
      }

      for (final seg in detail.segments) {
        segmentEntries.add({
          'id': seg.id,
          'recording_id': seg.recordingId,
          'speaker_id': seg.speakerId,
          'start_ms': seg.startMs,
          'end_ms': seg.endMs,
          'text': seg.text,
          'is_edited': seg.isEdited,
          'sort_order': seg.sortOrder,
        });
      }

      for (final sum in detail.summaries) {
        summaryEntries.add({
          'id': sum.id,
          'recording_id': sum.recordingId,
          'style_key': sum.styleKey,
          'style_title': sum.styleTitle,
          'custom_prompt': sum.customPrompt,
          'target_language': sum.targetLanguage,
          'content_markdown': sum.contentMarkdown,
          'model_name': sum.modelName,
          'created_at': sum.createdAt.toUtc().toIso8601String(),
        });

        for (final item in sum.actionItems) {
          actionItemEntries.add({
            'id': item.id,
            'summary_id': item.summaryId,
            'text': item.text,
            'assignee': item.assignee,
            'deadline': item.deadline,
            'is_completed': item.isCompleted,
            'sort_order': item.sortOrder,
          });
        }
      }
    }

    final exportedAt = DateTime.now().toUtc();
    final libraryPayload = <String, Object?>{
      'schema_version': currentSchemaVersion,
      'format': encryptedFormatV1,
      'exported_at': exportedAt.toIso8601String(),
      'folders': exportedFolders
          .map(
            (f) => {
              'id': f.id,
              'name': f.name,
              'created_at': f.createdAt.toUtc().toIso8601String(),
            },
          )
          .toList(),
      'custom_styles': exportedStyles
          .map(
            (s) => {
              'id': s.id,
              'name': s.name,
              'prompt': s.prompt,
              'created_at': s.createdAt.toUtc().toIso8601String(),
            },
          )
          .toList(),
      'recordings': recordingEntries,
      'speakers': speakerEntries,
      'segments': segmentEntries,
      'summaries': summaryEntries,
      'action_items': actionItemEntries,
    };

    final libraryBytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(libraryPayload),
    );
    innerArchive.addFile(
      ArchiveFile(_libraryFileName, libraryBytes.length, libraryBytes),
    );

    final innerZipBytes = Uint8List.fromList(ZipEncoder().encode(innerArchive));

    // Derive AES-256 key via PBKDF2-HMAC-SHA256 and encrypt with AES-256-GCM.
    final salt = _randomBytes(_saltLengthBytes);
    final nonce = _randomBytes(_nonceLengthBytes);
    final secretKey = await _deriveKey(
      passphrase: passphrase,
      salt: salt,
      iterations: pbkdf2Iterations,
    );
    final secretBox = await _aesGcm.encrypt(
      innerZipBytes,
      secretKey: secretKey,
      nonce: nonce,
    );

    final payloadBytes = Uint8List(
      secretBox.cipherText.length + secretBox.mac.bytes.length,
    )
      ..setRange(0, secretBox.cipherText.length, secretBox.cipherText)
      ..setRange(
        secretBox.cipherText.length,
        secretBox.cipherText.length + secretBox.mac.bytes.length,
        secretBox.mac.bytes,
      );

    final manifest = <String, Object?>{
      'schema_version': currentSchemaVersion,
      'format': encryptedFormatV1,
      'kdf': kdfName,
      'iterations': pbkdf2Iterations,
      'salt_b64': base64Encode(salt),
      'nonce_b64': base64Encode(nonce),
      'recording_count': details.length,
      'includes_audio': bundledAudioCount > 0,
      'exported_at': exportedAt.toIso8601String(),
    };
    final manifestBytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(manifest),
    );

    final outerArchive = Archive()
      ..addFile(
        ArchiveFile(_manifestFileName, manifestBytes.length, manifestBytes),
      )
      ..addFile(
        ArchiveFile(_payloadFileName, payloadBytes.length, payloadBytes),
      );

    return Uint8List.fromList(ZipEncoder().encode(outerArchive));
  }

  /// Inspects a `.speechie-backup.zip` archive and identifies whether it is an
  /// encrypted v1 archive or a legacy unencrypted single-recording archive.
  static BackupArchiveInfo inspectArchive(Uint8List archiveBytes) {
    final Archive outerArchive;
    try {
      outerArchive = ZipDecoder().decodeBytes(archiveBytes);
    } catch (e) {
      throw FormatException('Invalid ZIP archive: $e');
    }

    final manifestFile = _findFile(outerArchive, _manifestFileName);
    if (manifestFile != null) {
      final manifest = _decodeJsonMap(_fileBytes(manifestFile));
      final format = manifest['format'] as String? ?? '';
      if (format != encryptedFormatV1) {
        throw FormatException('Unsupported encrypted backup format: $format');
      }
      final payloadFile = _findFile(outerArchive, _payloadFileName);
      if (payloadFile == null) {
        throw const FormatException(
          'Encrypted backup archive is missing payload.enc.',
        );
      }

      return BackupArchiveInfo(
        isEncrypted: true,
        schemaVersion: (manifest['schema_version'] as num?)?.toInt() ?? 1,
        format: format,
        recordingCount: (manifest['recording_count'] as num?)?.toInt() ?? 0,
        includesAudio: manifest['includes_audio'] as bool? ?? false,
        exportedAt: _tryParseDateTime(manifest['exported_at'] as String?),
        kdf: manifest['kdf'] as String?,
        iterations: (manifest['iterations'] as num?)?.toInt(),
      );
    }

    final legacyFile = _findFile(outerArchive, _legacyRecordingFileName);
    if (legacyFile != null) {
      final legacy = _decodeJsonMap(_fileBytes(legacyFile));
      return BackupArchiveInfo(
        isEncrypted: false,
        schemaVersion: (legacy['schema_version'] as num?)?.toInt() ?? 1,
        format: legacyFormatV1,
        recordingCount: legacy['recording'] is Map ? 1 : 0,
        includesAudio: false,
        exportedAt: _tryParseDateTime(legacy['exported_at'] as String?),
      );
    }

    throw const FormatException(
      'Archive does not contain manifest.json or recording.json.',
    );
  }

  /// Imports either an encrypted v1 `.speechie-backup.zip` archive or a legacy
  /// unencrypted single-recording archive into [repo].
  ///
  /// Throws [BackupDecryptionException] if decryption or GCM MAC verification
  /// fails. Recordings already present in [repo] (by ID) are skipped cleanly.
  static Future<BackupImportResult> importEncryptedBackup({
    required RecordingRepository repo,
    required Uint8List archiveBytes,
    required String passphrase,
    Directory? audioRestoreDir,
  }) async {
    final info = inspectArchive(archiveBytes);
    final outerArchive = ZipDecoder().decodeBytes(archiveBytes);

    if (!info.isEncrypted) {
      return _importLegacyArchive(
        repo: repo,
        outerArchive: outerArchive,
      );
    }

    if (passphrase.isEmpty) {
      throw const BackupDecryptionException(
        'Passphrase is required to decrypt this backup.',
      );
    }

    final manifestFile = _findFile(outerArchive, _manifestFileName);
    final payloadFile = _findFile(outerArchive, _payloadFileName);
    if (manifestFile == null || payloadFile == null) {
      throw const BackupDecryptionException(
        'Encrypted backup archive is missing manifest.json or payload.enc.',
      );
    }

    final manifest = _decodeJsonMap(_fileBytes(manifestFile));
    final kdf = manifest['kdf'] as String?;
    if (kdf != kdfName) {
      throw BackupDecryptionException('Unsupported KDF: $kdf');
    }

    final iterations = (manifest['iterations'] as num?)?.toInt() ?? 0;
    if (iterations < 1 || iterations > _maxPbkdf2Iterations) {
      throw BackupDecryptionException(
        'Invalid PBKDF2 iteration count: $iterations',
      );
    }

    final Uint8List salt;
    final Uint8List nonce;
    try {
      salt = base64Decode(manifest['salt_b64'] as String);
      nonce = base64Decode(manifest['nonce_b64'] as String);
    } catch (_) {
      throw const BackupDecryptionException(
        'Malformed salt or nonce in manifest.json.',
      );
    }
    if (nonce.length != _nonceLengthBytes) {
      throw const BackupDecryptionException('Invalid AES-GCM nonce length.');
    }

    final payloadBytes = _fileBytes(payloadFile);
    if (payloadBytes.length < _gcmMacLengthBytes) {
      throw const BackupDecryptionException(
        'Encrypted payload is truncated or corrupted.',
      );
    }

    final cipherTextLen = payloadBytes.length - _gcmMacLengthBytes;
    final cipherText = payloadBytes.sublist(0, cipherTextLen);
    final macBytes = payloadBytes.sublist(cipherTextLen);

    final secretKey = await _deriveKey(
      passphrase: passphrase,
      salt: salt,
      iterations: iterations,
    );

    final List<int> decryptedInnerZip;
    try {
      decryptedInnerZip = await _aesGcm.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
        secretKey: secretKey,
      );
    } on SecretBoxAuthenticationError {
      throw const BackupDecryptionException(
        'Failed to decrypt backup: incorrect passphrase or corrupted archive.',
      );
    } catch (e) {
      throw BackupDecryptionException('Failed to decrypt backup: $e');
    }

    final Archive innerArchive;
    try {
      innerArchive = ZipDecoder().decodeBytes(decryptedInnerZip);
    } catch (e) {
      throw BackupDecryptionException(
        'Decrypted payload is not a valid ZIP archive: $e',
      );
    }

    final libraryFile = _findFile(innerArchive, _libraryFileName);
    if (libraryFile == null) {
      throw const BackupDecryptionException(
        'Decrypted archive is missing library.json.',
      );
    }

    final library = _decodeJsonMap(_fileBytes(libraryFile));
    return _restoreLibrary(
      repo: repo,
      library: library,
      innerArchive: innerArchive,
      audioRestoreDir: audioRestoreDir,
    );
  }

  static Future<BackupImportResult> _restoreLibrary({
    required RecordingRepository repo,
    required Map<String, Object?> library,
    required Archive innerArchive,
    required Directory? audioRestoreDir,
  }) async {
    final warnings = <String>[];

    // 1. Restore folders (deduplicated by ID or case-insensitive name).
    final existingFolders = await repo.listFolders();
    final existingFoldersById = <String, Folder>{
      for (final f in existingFolders) f.id: f,
    };
    final existingFoldersByName = <String, Folder>{
      for (final f in existingFolders) f.name.trim().toLowerCase(): f,
    };
    final folderIdRemap = <String, String>{};
    var importedFolders = 0;

    final rawFolders = (library['folders'] as List?) ?? const [];
    for (final raw in rawFolders) {
      if (raw is! Map) continue;
      final map = Map<String, Object?>.from(raw);
      final backupId = map['id'] as String?;
      final name = (map['name'] as String?)?.trim() ?? '';
      if (backupId == null || backupId.isEmpty || name.isEmpty) continue;

      final byId = existingFoldersById[backupId];
      if (byId != null) {
        folderIdRemap[backupId] = byId.id;
        continue;
      }

      final byName = existingFoldersByName[name.toLowerCase()];
      if (byName != null) {
        folderIdRemap[backupId] = byName.id;
        continue;
      }

      final created = await repo.createFolder(name);
      folderIdRemap[backupId] = created.id;
      existingFoldersById[created.id] = created;
      existingFoldersByName[created.name.trim().toLowerCase()] = created;
      importedFolders++;
    }

    // 2. Restore custom summary styles (deduplicated by ID or name).
    final existingStyles = await repo.listCustomStyles();
    final existingStyleIds = existingStyles.map((s) => s.id).toSet();
    final existingStyleNames =
        existingStyles.map((s) => s.name.trim().toLowerCase()).toSet();
    var importedCustomStyles = 0;

    final rawStyles = (library['custom_styles'] as List?) ?? const [];
    for (final raw in rawStyles) {
      if (raw is! Map) continue;
      final map = Map<String, Object?>.from(raw);
      final styleId = map['id'] as String?;
      final name = (map['name'] as String?)?.trim() ?? '';
      final prompt = (map['prompt'] as String?)?.trim() ?? '';
      if (name.isEmpty || prompt.isEmpty) continue;

      if ((styleId != null && existingStyleIds.contains(styleId)) ||
          existingStyleNames.contains(name.toLowerCase())) {
        continue;
      }

      final created = await repo.saveCustomStyle(name: name, prompt: prompt);
      existingStyleIds.add(created.id);
      existingStyleNames.add(created.name.trim().toLowerCase());
      importedCustomStyles++;
    }

    // 3. Group speakers, segments, summaries, and action items by parent ID.
    final speakersByRecording = <String, List<Speaker>>{};
    for (final raw in (library['speakers'] as List?) ?? const []) {
      if (raw is! Map) continue;
      final map = Map<String, Object?>.from(raw);
      final recId = map['recording_id'] as String?;
      final id = map['id'] as String?;
      if (recId == null || id == null) continue;
      final idx = (map['speaker_index'] as num?)?.toInt() ?? 0;
      speakersByRecording.putIfAbsent(recId, () => []).add(
            Speaker(
              id: id,
              recordingId: recId,
              speakerIndex: idx,
              defaultLabel: map['default_label'] as String? ?? 'Speaker ${idx + 1}',
              customName: map['custom_name'] as String?,
              colorIndex: (map['color_index'] as num?)?.toInt() ?? (idx % 6),
            ),
          );
    }

    final segmentsByRecording = <String, List<TranscriptSegment>>{};
    for (final raw in (library['segments'] as List?) ?? const []) {
      if (raw is! Map) continue;
      final map = Map<String, Object?>.from(raw);
      final recId = map['recording_id'] as String?;
      final id = map['id'] as String?;
      if (recId == null || id == null) continue;
      final list = segmentsByRecording.putIfAbsent(recId, () => []);
      list.add(
        TranscriptSegment(
          id: id,
          recordingId: recId,
          speakerId: map['speaker_id'] as String?,
          startMs: (map['start_ms'] as num?)?.toInt() ?? 0,
          endMs: (map['end_ms'] as num?)?.toInt() ?? 0,
          text: map['text'] as String? ?? '',
          isEdited: map['is_edited'] as bool? ?? false,
          sortOrder: (map['sort_order'] as num?)?.toInt() ?? list.length,
        ),
      );
    }

    final actionItemsBySummary = <String, List<ActionItem>>{};
    for (final raw in (library['action_items'] as List?) ?? const []) {
      if (raw is! Map) continue;
      final map = Map<String, Object?>.from(raw);
      final summaryId = map['summary_id'] as String?;
      if (summaryId == null) continue;
      final list = actionItemsBySummary.putIfAbsent(summaryId, () => []);
      list.add(
        ActionItem(
          id: (map['id'] as String?) ?? _uuid.v4(),
          summaryId: summaryId,
          text: map['text'] as String? ?? '',
          assignee: map['assignee'] as String?,
          deadline: map['deadline'] as String?,
          isCompleted: map['is_completed'] as bool? ?? false,
          sortOrder: (map['sort_order'] as num?)?.toInt() ?? list.length,
        ),
      );
    }

    final summariesByRecording = <String, List<SummaryRecord>>{};
    for (final raw in (library['summaries'] as List?) ?? const []) {
      if (raw is! Map) continue;
      final map = Map<String, Object?>.from(raw);
      final recId = map['recording_id'] as String?;
      final id = map['id'] as String?;
      if (recId == null || id == null) continue;
      final items = List<ActionItem>.from(
        actionItemsBySummary[id] ?? const [],
      )..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

      summariesByRecording.putIfAbsent(recId, () => []).add(
            SummaryRecord(
              id: id,
              recordingId: recId,
              styleKey: map['style_key'] as String? ?? 'custom',
              styleTitle: map['style_title'] as String? ?? 'Summary',
              customPrompt: map['custom_prompt'] as String?,
              targetLanguage: map['target_language'] as String? ?? 'auto',
              contentMarkdown: map['content_markdown'] as String? ?? '',
              modelName: map['model_name'] as String? ?? 'imported',
              createdAt:
                  _tryParseDateTime(map['created_at'] as String?) ?? DateTime.now(),
              actionItems: items,
            ),
          );
    }

    // 4. Restore recordings (skipping existing IDs cleanly).
    final existingRecordingIds =
        (await repo.listRecordings()).map((r) => r.id).toSet();
    var importedRecordings = 0;
    var skippedDuplicates = 0;
    var restoredAudioFiles = 0;

    final rawRecordings = (library['recordings'] as List?) ?? const [];
    for (final raw in rawRecordings) {
      if (raw is! Map) continue;
      final map = Map<String, Object?>.from(raw);
      final recId = map['id'] as String?;
      if (recId == null || recId.isEmpty) continue;

      if (existingRecordingIds.contains(recId)) {
        skippedDuplicates++;
        continue;
      }

      final backupFolderId = map['folder_id'] as String?;
      String? resolvedFolderId;
      if (backupFolderId != null && backupFolderId.isNotEmpty) {
        resolvedFolderId = folderIdRemap[backupFolderId] ??
            (existingFoldersById.containsKey(backupFolderId)
                ? backupFolderId
                : null);
      }

      final audioArchiveEntry = map['audio_archive_entry'] as String?;
      String? restoredAudioPath;
      var audioDeleted = map['audio_deleted'] as bool? ?? false;

      if (audioArchiveEntry != null && audioArchiveEntry.isNotEmpty) {
        final audioArchiveFile = _findFile(innerArchive, audioArchiveEntry);
        if (audioArchiveFile != null) {
          if (audioRestoreDir != null) {
            await audioRestoreDir.create(recursive: true);
            final safeName = _sanitizeAudioFileName(
              audioArchiveEntry,
              fallbackId: recId,
              fallbackExt: map['audio_extension'] as String?,
            );
            final targetPath = p.join(audioRestoreDir.path, safeName);
            await File(targetPath).writeAsBytes(_fileBytes(audioArchiveFile));
            restoredAudioPath = targetPath;
            audioDeleted = false;
            restoredAudioFiles++;
          } else {
            audioDeleted = true;
            warnings.add(
              'Skipped audio restore for recording $recId because no audioRestoreDir was provided.',
            );
          }
        } else {
          audioDeleted = true;
          warnings.add(
            'Audio entry $audioArchiveEntry referenced by recording $recId was not found in archive.',
          );
        }
      } else {
        restoredAudioPath = null;
        audioDeleted = true;
      }

      final createdAt =
          _tryParseDateTime(map['created_at'] as String?) ?? DateTime.now();
      final updatedAt =
          _tryParseDateTime(map['updated_at'] as String?) ?? createdAt;

      final sourceName = map['source_type'] as String? ?? 'microphone';
      final statusName = map['status'] as String? ?? 'ready';
      final rawTags = (map['tags'] as List?) ?? const [];

      final recording = Recording(
        id: recId,
        title: map['title'] as String? ?? 'Untitled',
        folderId: resolvedFolderId,
        audioPath: restoredAudioPath,
        audioDeleted: audioDeleted,
        durationMs: (map['duration_ms'] as num?)?.toInt() ?? 0,
        languageCode: map['language_code'] as String? ?? 'nl',
        source: RecordingSource.values.firstWhere(
          (e) => e.name == sourceName,
          orElse: () => RecordingSource.microphone,
        ),
        status: RecordingStatus.values.firstWhere(
          (e) => e.name == statusName,
          orElse: () => RecordingStatus.ready,
        ),
        diarizationEnabled: map['diarization_enabled'] as bool? ?? true,
        createdAt: createdAt,
        updatedAt: updatedAt,
        tags: rawTags.whereType<String>().toList(),
      );

      final speakers = List<Speaker>.from(
        speakersByRecording[recId] ?? const [],
      )..sort((a, b) => a.speakerIndex.compareTo(b.speakerIndex));

      final segments = List<TranscriptSegment>.from(
        segmentsByRecording[recId] ?? const [],
      )..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

      final summaries = summariesByRecording[recId] ?? const <SummaryRecord>[];

      await repo.saveFullRecording(
        recording: recording,
        speakers: speakers,
        segments: segments,
        summaries: summaries,
      );
      existingRecordingIds.add(recId);
      importedRecordings++;
    }

    return BackupImportResult(
      importedRecordings: importedRecordings,
      skippedDuplicates: skippedDuplicates,
      importedFolders: importedFolders,
      importedCustomStyles: importedCustomStyles,
      restoredAudioFiles: restoredAudioFiles,
      warnings: warnings,
    );
  }

  static Future<BackupImportResult> _importLegacyArchive({
    required RecordingRepository repo,
    required Archive outerArchive,
  }) async {
    final legacyFile = _findFile(outerArchive, _legacyRecordingFileName);
    if (legacyFile == null) {
      throw const FormatException(
        'Legacy backup archive is missing recording.json.',
      );
    }

    final payload = _decodeJsonMap(_fileBytes(legacyFile));
    final recRaw = payload['recording'];
    if (recRaw is! Map) {
      throw const FormatException(
        'Legacy recording.json is missing recording metadata.',
      );
    }
    final recMap = Map<String, Object?>.from(recRaw);
    final recId = (recMap['id'] as String?)?.trim();
    if (recId == null || recId.isEmpty) {
      throw const FormatException(
        'Legacy recording.json is missing recording.id.',
      );
    }

    final existing = await repo.getRecordingDetail(recId);
    if (existing != null) {
      return const BackupImportResult(
        importedRecordings: 0,
        skippedDuplicates: 1,
        importedFolders: 0,
        importedCustomStyles: 0,
        restoredAudioFiles: 0,
      );
    }

    final createdAt =
        _tryParseDateTime(recMap['created_at'] as String?) ?? DateTime.now();
    final recording = Recording(
      id: recId,
      title: recMap['title'] as String? ?? 'Imported recording',
      audioPath: null,
      audioDeleted: true,
      durationMs: (recMap['duration_ms'] as num?)?.toInt() ?? 0,
      languageCode: recMap['language_code'] as String? ?? 'nl',
      source: RecordingSource.importedFile,
      status: RecordingStatus.ready,
      createdAt: createdAt,
      updatedAt: createdAt,
    );

    final speakers = <Speaker>[];
    for (final raw in (payload['speakers'] as List?) ?? const []) {
      if (raw is! Map) continue;
      final map = Map<String, Object?>.from(raw);
      final idx = (map['index'] as num?)?.toInt() ??
          (map['speaker_index'] as num?)?.toInt() ??
          speakers.length;
      speakers.add(
        Speaker(
          id: (map['id'] as String?) ?? _uuid.v4(),
          recordingId: recId,
          speakerIndex: idx,
          defaultLabel: map['default_label'] as String? ?? 'Speaker ${idx + 1}',
          customName: map['custom_name'] as String?,
          colorIndex: (map['color_index'] as num?)?.toInt() ?? (idx % 6),
        ),
      );
    }

    final segments = <TranscriptSegment>[];
    for (final raw in (payload['segments'] as List?) ?? const []) {
      if (raw is! Map) continue;
      final map = Map<String, Object?>.from(raw);
      segments.add(
        TranscriptSegment(
          id: (map['id'] as String?) ?? _uuid.v4(),
          recordingId: recId,
          speakerId: map['speaker_id'] as String?,
          startMs: (map['start_ms'] as num?)?.toInt() ?? 0,
          endMs: (map['end_ms'] as num?)?.toInt() ?? 0,
          text: map['text'] as String? ?? '',
          isEdited: map['is_edited'] as bool? ?? false,
          sortOrder: (map['sort_order'] as num?)?.toInt() ?? segments.length,
        ),
      );
    }

    final summaries = <SummaryRecord>[];
    for (final raw in (payload['summaries'] as List?) ?? const []) {
      if (raw is! Map) continue;
      final map = Map<String, Object?>.from(raw);
      final sumId = (map['id'] as String?) ?? _uuid.v4();
      final items = <ActionItem>[];
      for (final itemRaw in (map['action_items'] as List?) ?? const []) {
        if (itemRaw is! Map) continue;
        final itemMap = Map<String, Object?>.from(itemRaw);
        items.add(
          ActionItem(
            id: (itemMap['id'] as String?) ?? _uuid.v4(),
            summaryId: sumId,
            text: itemMap['text'] as String? ?? '',
            assignee: itemMap['assignee'] as String?,
            deadline: itemMap['deadline'] as String?,
            isCompleted: itemMap['is_completed'] as bool? ?? false,
            sortOrder: (itemMap['sort_order'] as num?)?.toInt() ?? items.length,
          ),
        );
      }
      summaries.add(
        SummaryRecord(
          id: sumId,
          recordingId: recId,
          styleKey: map['style_key'] as String? ?? 'custom',
          styleTitle: map['style_title'] as String? ?? 'Summary',
          customPrompt: map['custom_prompt'] as String?,
          targetLanguage: map['target_language'] as String? ?? 'auto',
          contentMarkdown: map['content_markdown'] as String? ?? '',
          modelName: map['model_name'] as String? ?? 'legacy-import',
          createdAt:
              _tryParseDateTime(map['created_at'] as String?) ?? createdAt,
          actionItems: items,
        ),
      );
    }

    await repo.saveFullRecording(
      recording: recording,
      speakers: speakers,
      segments: segments,
      summaries: summaries,
    );

    return const BackupImportResult(
      importedRecordings: 1,
      skippedDuplicates: 0,
      importedFolders: 0,
      importedCustomStyles: 0,
      restoredAudioFiles: 0,
    );
  }

  static Future<SecretKey> _deriveKey({
    required String passphrase,
    required List<int> salt,
    required int iterations,
  }) {
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    );
    return pbkdf2.deriveKeyFromPassword(
      password: passphrase,
      nonce: salt,
    );
  }

  static Uint8List _randomBytes(int length) {
    final rng = Random.secure();
    final bytes = Uint8List(length);
    for (var i = 0; i < length; i++) {
      bytes[i] = rng.nextInt(256);
    }
    return bytes;
  }

  static ArchiveFile? _findFile(Archive archive, String name) {
    final normalizedTarget = name.replaceAll('\\', '/');
    for (final file in archive.files) {
      if (!file.isFile) continue;
      if (file.name.replaceAll('\\', '/') == normalizedTarget) {
        return file;
      }
    }
    return null;
  }

  static Uint8List _fileBytes(ArchiveFile file) => file.content;

  static Map<String, Object?> _decodeJsonMap(Uint8List bytes) {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map) {
      throw const FormatException('Expected a JSON object in backup archive.');
    }
    return Map<String, Object?>.from(decoded);
  }

  static DateTime? _tryParseDateTime(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw);
  }

  static String _sanitizeAudioFileName(
    String entryName, {
    required String fallbackId,
    String? fallbackExt,
  }) {
    final base = p.basename(entryName.replaceAll('\\', '/'));
    final sanitized = base.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    if (sanitized.isEmpty || sanitized == '.' || sanitized == '..') {
      final safeId = fallbackId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final safeExt = (fallbackExt != null &&
              RegExp(r'^\.[A-Za-z0-9]+$').hasMatch(fallbackExt))
          ? fallbackExt
          : '.wav';
      return '$safeId$safeExt';
    }
    return sanitized;
  }
}
