import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../core/security/local_crypto_service.dart';
import '../../domain/models/recording.dart';
import '../../domain/services/speaker_name_sync.dart';
import '../database/speechie_database.dart';

/// Repository for all local Speechie persistence, FTS5 search, optional
/// AES-256-GCM at-rest encryption, speaker management, summaries, interactive
/// action items, folders, and custom styles.
class RecordingRepository {
  RecordingRepository(
    this._database, {
    LocalCryptoService? crypto,
    SecretKey? encryptionKey,
  }) : _crypto = crypto ?? LocalCryptoService() {
    _encryptionKey = encryptionKey;
  }

  final SpeechieDatabase _database;
  final LocalCryptoService _crypto;
  SecretKey? _encryptionKey;
  final _uuid = const Uuid();

  Database get _db => _database.db;

  bool get isEncryptionActive => _encryptionKey != null;

  void configureEncryption({SecretKey? key}) {
    _encryptionKey = key;
  }

  Future<String> _enc(String plaintext) async {
    final key = _encryptionKey;
    if (key == null || plaintext.isEmpty) return plaintext;
    return _crypto.encryptText(plaintext, key);
  }

  Future<String> _dec(String value) async {
    final key = _encryptionKey;
    if (key == null || !_crypto.isEncryptedEnvelope(value)) return value;
    try {
      return await _crypto.decryptText(value, key);
    } on LocalCryptoException {
      return value;
    }
  }

  /// Atomically encrypts or decrypts all sensitive local text fields across
  /// the SQLite database. When encryption is enabled, plaintext FTS5 entries
  /// are cleared so no unencrypted transcript/summary text remains on disk.
  Future<void> migrateEncryption({
    required bool enable,
    required SecretKey key,
  }) async {
    await _db.transaction((txn) async {
      final recRows = await txn.query('recordings', columns: ['id', 'title']);
      for (final row in recRows) {
        final id = row['id'] as String;
        final raw = row['title'] as String;
        final next = enable
            ? await _crypto.encryptText(raw, key)
            : await _crypto.decryptText(raw, key);
        if (next != raw) {
          await txn.update(
            'recordings',
            {'title': next},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      }

      final segRows =
          await txn.query('transcript_segments', columns: ['id', 'text']);
      for (final row in segRows) {
        final id = row['id'] as String;
        final raw = row['text'] as String;
        final next = enable
            ? await _crypto.encryptText(raw, key)
            : await _crypto.decryptText(raw, key);
        if (next != raw) {
          await txn.update(
            'transcript_segments',
            {'text': next},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      }

      final sumRows =
          await txn.query('summaries', columns: ['id', 'content_markdown']);
      for (final row in sumRows) {
        final id = row['id'] as String;
        final raw = row['content_markdown'] as String;
        final next = enable
            ? await _crypto.encryptText(raw, key)
            : await _crypto.decryptText(raw, key);
        if (next != raw) {
          await txn.update(
            'summaries',
            {'content_markdown': next},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      }

      final itemRows = await txn.query('action_items', columns: ['id', 'text']);
      for (final row in itemRows) {
        final id = row['id'] as String;
        final raw = row['text'] as String;
        final next = enable
            ? await _crypto.encryptText(raw, key)
            : await _crypto.decryptText(raw, key);
        if (next != raw) {
          await txn.update(
            'action_items',
            {'text': next},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      }

      _encryptionKey = enable ? key : null;

      await txn.delete('search_index');
      if (!enable) {
        for (final row in recRows) {
          await _rebuildSearchIndexTxn(txn, row['id'] as String);
        }
      }
    });
  }

  // ==================== FOLDERS ====================

  Future<List<Folder>> listFolders() async {
    final rows = await _db.query('folders', orderBy: 'name COLLATE NOCASE ASC');
    return rows
        .map(
          (r) => Folder(
            id: r['id'] as String,
            name: r['name'] as String,
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              r['created_at'] as int,
            ),
          ),
        )
        .toList();
  }

  Future<Folder> createFolder(String name) async {
    final folder = Folder(
      id: _uuid.v4(),
      name: name.trim(),
      createdAt: DateTime.now(),
    );
    await _db.insert('folders', {
      'id': folder.id,
      'name': folder.name,
      'created_at': folder.createdAt.millisecondsSinceEpoch,
    });
    return folder;
  }

  Future<void> deleteFolder(String folderId) async {
    await _db.delete('folders', where: 'id = ?', whereArgs: [folderId]);
  }

  // ==================== RECORDINGS ====================

  Future<List<Recording>> listRecordings({
    String? folderId,
    String? searchQuery,
  }) async {
    final trimmedQuery = searchQuery?.trim() ?? '';
    Set<String>? matchingIds;

    if (trimmedQuery.isNotEmpty) {
      matchingIds = isEncryptionActive
          ? await _searchEncryptedRecordingIds(trimmedQuery)
          : await _searchRecordingIds(trimmedQuery);
      if (matchingIds.isEmpty) {
        return const [];
      }
    }

    final whereClauses = <String>[];
    final whereArgs = <Object?>[];

    if (folderId != null && folderId.isNotEmpty) {
      whereClauses.add('r.folder_id = ?');
      whereArgs.add(folderId);
    }

    if (matchingIds != null) {
      final placeholders = List.filled(matchingIds.length, '?').join(',');
      whereClauses.add('r.id IN ($placeholders)');
      whereArgs.addAll(matchingIds);
    }

    final whereSql =
        whereClauses.isEmpty ? '' : 'WHERE ${whereClauses.join(' AND ')}';

    final rows = await _db.rawQuery('''
      SELECT
        r.*,
        (SELECT COUNT(*) FROM speakers s WHERE s.recording_id = r.id) AS speaker_count,
        (SELECT COUNT(*) FROM summaries sm WHERE sm.recording_id = r.id) AS summary_count
      FROM recordings r
      $whereSql
      ORDER BY r.created_at DESC
    ''', whereArgs);

    final recordings = <Recording>[];
    for (final row in rows) {
      final id = row['id'] as String;
      final tagRows = await _db.rawQuery('''
        SELECT t.name FROM tags t
        INNER JOIN recording_tags rt ON rt.tag_id = t.id
        WHERE rt.recording_id = ?
        ORDER BY t.name ASC
      ''', [id]);

      recordings.add(
        await _mapRecording(
          row,
          tags: tagRows.map((t) => t['name'] as String).toList(),
        ),
      );
    }
    return recordings;
  }

  Future<Set<String>> _searchEncryptedRecordingIds(String query) async {
    final lower = query.toLowerCase();
    final matches = <String>{};

    final recs = await _db.query('recordings', columns: ['id', 'title']);
    for (final r in recs) {
      final title = await _dec(r['title'] as String);
      if (title.toLowerCase().contains(lower)) {
        matches.add(r['id'] as String);
      }
    }

    final segs = await _db.query(
      'transcript_segments',
      columns: ['recording_id', 'text'],
    );
    for (final s in segs) {
      final recId = s['recording_id'] as String;
      if (matches.contains(recId)) continue;
      final text = await _dec(s['text'] as String);
      if (text.toLowerCase().contains(lower)) {
        matches.add(recId);
      }
    }

    final sums = await _db.query(
      'summaries',
      columns: ['recording_id', 'content_markdown'],
    );
    for (final sm in sums) {
      final recId = sm['recording_id'] as String;
      if (matches.contains(recId)) continue;
      final md = await _dec(sm['content_markdown'] as String);
      if (md.toLowerCase().contains(lower)) {
        matches.add(recId);
      }
    }

    return matches;
  }

  Future<Set<String>> _searchRecordingIds(String query) async {
    final ids = <String>{};
    final likePattern = '%$query%';

    final titleMatches = await _db.rawQuery(
      'SELECT id FROM recordings WHERE title LIKE ?',
      [likePattern],
    );
    for (final row in titleMatches) {
      ids.add(row['id'] as String);
    }

    // FTS5 query (prefix match per token, safe against FTS syntax characters).
    final tokens = query
        .split(RegExp(r'\s+'))
        .map((t) => t.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), ''))
        .where((t) => t.isNotEmpty)
        .toList();

    if (tokens.isNotEmpty) {
      final ftsExpr = tokens.map((t) => '"$t"*').join(' ');
      try {
        final ftsRows = await _db.rawQuery(
          'SELECT DISTINCT recording_id FROM search_index WHERE search_index MATCH ?',
          [ftsExpr],
        );
        for (final row in ftsRows) {
          ids.add(row['recording_id'] as String);
        }
      } catch (_) {
        // Fallback LIKE search if FTS expression/module is unavailable (e.g. Android without FTS5).
        final segRows = await _db.rawQuery(
          'SELECT DISTINCT recording_id FROM transcript_segments WHERE text LIKE ?',
          [likePattern],
        );
        for (final row in segRows) {
          ids.add(row['recording_id'] as String);
        }
        final sumRows = await _db.rawQuery(
          'SELECT DISTINCT recording_id FROM summaries WHERE content_markdown LIKE ?',
          [likePattern],
        );
        for (final row in sumRows) {
          ids.add(row['recording_id'] as String);
        }
      }
    }
    return ids;
  }

  Future<RecordingDetail?> getRecordingDetail(String recordingId) async {
    final recRows = await _db.rawQuery('''
      SELECT
        r.*,
        (SELECT COUNT(*) FROM speakers s WHERE s.recording_id = r.id) AS speaker_count,
        (SELECT COUNT(*) FROM summaries sm WHERE sm.recording_id = r.id) AS summary_count
      FROM recordings r
      WHERE r.id = ?
    ''', [recordingId]);

    if (recRows.isEmpty) return null;

    final tagRows = await _db.rawQuery('''
      SELECT t.name FROM tags t
      INNER JOIN recording_tags rt ON rt.tag_id = t.id
      WHERE rt.recording_id = ?
      ORDER BY t.name ASC
    ''', [recordingId]);

    final recording = await _mapRecording(
      recRows.first,
      tags: tagRows.map((t) => t['name'] as String).toList(),
    );

    final speakerRows = await _db.query(
      'speakers',
      where: 'recording_id = ?',
      whereArgs: [recordingId],
      orderBy: 'speaker_index ASC',
    );
    final speakers = speakerRows.map(_mapSpeaker).toList();

    final segRows = await _db.query(
      'transcript_segments',
      where: 'recording_id = ?',
      whereArgs: [recordingId],
      orderBy: 'sort_order ASC',
    );
    final segments = <TranscriptSegment>[];
    for (final row in segRows) {
      segments.add(await _mapSegment(row));
    }

    final summaryRows = await _db.query(
      'summaries',
      where: 'recording_id = ?',
      whereArgs: [recordingId],
      orderBy: 'created_at DESC',
    );

    final summaries = <SummaryRecord>[];
    for (final sRow in summaryRows) {
      final sumId = sRow['id'] as String;
      final itemRows = await _db.query(
        'action_items',
        where: 'summary_id = ?',
        whereArgs: [sumId],
        orderBy: 'sort_order ASC',
      );
      final actionItems = <ActionItem>[];
      for (final itemRow in itemRows) {
        actionItems.add(await _mapActionItem(itemRow));
      }
      summaries.add(
        await _mapSummary(
          sRow,
          actionItems: actionItems,
        ),
      );
    }

    return RecordingDetail(
      recording: recording,
      speakers: speakers,
      segments: segments,
      summaries: summaries,
    );
  }

  Future<void> saveFullRecording({
    required Recording recording,
    required List<Speaker> speakers,
    required List<TranscriptSegment> segments,
    List<SummaryRecord> summaries = const [],
  }) async {
    final storedTitle = await _enc(recording.title);
    final storedSegTexts = <String, String>{};
    for (final seg in segments) {
      storedSegTexts[seg.id] = await _enc(seg.text);
    }

    await _db.transaction((txn) async {
      await txn.insert(
        'recordings',
        {
          'id': recording.id,
          'title': storedTitle,
          'folder_id': recording.folderId,
          'audio_path': recording.audioPath,
          'audio_deleted': recording.audioDeleted ? 1 : 0,
          'duration_ms': recording.durationMs,
          'language_code': recording.languageCode,
          'source_type': recording.source.name,
          'status': recording.status.name,
          'diarization_enabled': recording.diarizationEnabled ? 1 : 0,
          'created_at': recording.createdAt.millisecondsSinceEpoch,
          'updated_at': recording.updatedAt.millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      for (final speaker in speakers) {
        await txn.insert(
          'speakers',
          {
            'id': speaker.id,
            'recording_id': recording.id,
            'speaker_index': speaker.speakerIndex,
            'default_label': speaker.defaultLabel,
            'custom_name': speaker.customName,
            'color_index': speaker.colorIndex,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      for (final seg in segments) {
        await txn.insert(
          'transcript_segments',
          {
            'id': seg.id,
            'recording_id': recording.id,
            'speaker_id': seg.speakerId,
            'start_ms': seg.startMs,
            'end_ms': seg.endMs,
            'text': storedSegTexts[seg.id]!,
            'is_edited': seg.isEdited ? 1 : 0,
            'sort_order': seg.sortOrder,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      for (final sum in summaries) {
        await _insertSummaryTxn(txn, sum);
      }

      await _rebuildSearchIndexTxn(txn, recording.id);
    });
  }

  Future<void> updateRecordingTitle(String recordingId, String title) async {
    final storedTitle = await _enc(title.trim());
    await _db.update(
      'recordings',
      {
        'title': storedTitle,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [recordingId],
    );
  }

  Future<void> moveRecordingToFolder(
    String recordingId,
    String? folderId,
  ) async {
    await _db.update(
      'recordings',
      {
        'folder_id': folderId,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [recordingId],
    );
  }

  Future<void> deleteRecording(String recordingId) async {
    final detail = await getRecordingDetail(recordingId);
    final audioPath = detail?.recording.audioPath;

    await _db.transaction((txn) async {
      await txn.delete(
        'search_index',
        where: 'recording_id = ?',
        whereArgs: [recordingId],
      );
      await txn.delete(
        'recordings',
        where: 'id = ?',
        whereArgs: [recordingId],
      );
    });

    if (audioPath != null && audioPath.isNotEmpty) {
      final f = File(audioPath);
      if (await f.exists()) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
  }

  /// Removes only the audio file on disk to free storage while keeping the
  /// transcript, speakers, and summaries intact.
  Future<void> deleteAudioOnly(String recordingId) async {
    final rows = await _db.query(
      'recordings',
      columns: ['audio_path'],
      where: 'id = ?',
      whereArgs: [recordingId],
    );
    if (rows.isEmpty) return;
    final audioPath = rows.first['audio_path'] as String?;

    if (audioPath != null && audioPath.isNotEmpty) {
      final f = File(audioPath);
      if (await f.exists()) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }

    await _db.update(
      'recordings',
      {
        'audio_path': null,
        'audio_deleted': 1,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [recordingId],
    );
  }

  // ==================== SPEAKERS & SEGMENTS ====================

  /// Renames a speaker globally across the recording AND updates all existing
  /// summaries and action items so the new name appears everywhere immediately.
  Future<void> renameSpeaker({
    required String recordingId,
    required String speakerId,
    required String newName,
  }) async {
    final trimmed = newName.trim();
    await _db.transaction((txn) async {
      final spkRows = await txn.query(
        'speakers',
        where: 'id = ? AND recording_id = ?',
        whereArgs: [speakerId, recordingId],
      );
      if (spkRows.isEmpty) return;

      final existing = _mapSpeaker(spkRows.first);
      final oldDisplayName = existing.displayName;
      final effectiveNewName =
          trimmed.isEmpty ? existing.defaultLabel : trimmed;

      await txn.update(
        'speakers',
        {'custom_name': trimmed.isEmpty ? null : trimmed},
        where: 'id = ?',
        whereArgs: [speakerId],
      );

      // Propagate name change into all existing summaries & action items.
      if (oldDisplayName != effectiveNewName) {
        final summaryRows = await txn.query(
          'summaries',
          where: 'recording_id = ?',
          whereArgs: [recordingId],
        );

        for (final sRow in summaryRows) {
          final sumId = sRow['id'] as String;
          final oldMd = await _dec(sRow['content_markdown'] as String);
          final newMd = SpeakerNameSyncService.replaceSpeakerName(
            oldMd,
            oldName: oldDisplayName,
            newName: effectiveNewName,
          );
          if (newMd != oldMd) {
            await txn.update(
              'summaries',
              {'content_markdown': await _enc(newMd)},
              where: 'id = ?',
              whereArgs: [sumId],
            );
          }

          final itemRows = await txn.query(
            'action_items',
            where: 'summary_id = ?',
            whereArgs: [sumId],
          );
          for (final itemRow in itemRows) {
            final itemId = itemRow['id'] as String;
            final oldText = await _dec(itemRow['text'] as String);
            final newText = SpeakerNameSyncService.replaceSpeakerName(
              oldText,
              oldName: oldDisplayName,
              newName: effectiveNewName,
            );
            final oldAssignee = itemRow['assignee'] as String?;
            final newAssignee = oldAssignee != null
                ? SpeakerNameSyncService.replaceSpeakerName(
                    oldAssignee,
                    oldName: oldDisplayName,
                    newName: effectiveNewName,
                  )
                : null;
            if (newText != oldText || newAssignee != oldAssignee) {
              await txn.update(
                'action_items',
                {'text': await _enc(newText), 'assignee': newAssignee},
                where: 'id = ?',
                whereArgs: [itemId],
              );
            }
          }
        }
      }

      await txn.update(
        'recordings',
        {'updated_at': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [recordingId],
      );
      await _rebuildSearchIndexTxn(txn, recordingId);
    });
  }

  /// Creates an additional speaker for manual turn reassignment.
  Future<Speaker> addSpeaker({
    required String recordingId,
    required String defaultLabel,
    String? customName,
  }) async {
    final rows = await _db.rawQuery(
      'SELECT COALESCE(MAX(speaker_index), -1) AS max_idx FROM speakers WHERE recording_id = ?',
      [recordingId],
    );
    final nextIdx = ((rows.first['max_idx'] as int?) ?? -1) + 1;
    final speaker = Speaker(
      id: _uuid.v4(),
      recordingId: recordingId,
      speakerIndex: nextIdx,
      defaultLabel: defaultLabel,
      customName: customName,
      colorIndex: nextIdx % 6,
    );
    await _db.insert('speakers', {
      'id': speaker.id,
      'recording_id': recordingId,
      'speaker_index': speaker.speakerIndex,
      'default_label': speaker.defaultLabel,
      'custom_name': speaker.customName,
      'color_index': speaker.colorIndex,
    });
    return speaker;
  }

  /// Reassigns a single transcript turn to a different speaker (fixing a
  /// diarization misattribution).
  Future<void> reassignSegmentSpeaker({
    required String recordingId,
    required String segmentId,
    required String speakerId,
  }) async {
    await _db.update(
      'transcript_segments',
      {'speaker_id': speakerId, 'is_edited': 1},
      where: 'id = ? AND recording_id = ?',
      whereArgs: [segmentId, recordingId],
    );
  }

  /// Manually edits the transcribed text of a segment and updates FTS5 index.
  Future<void> updateSegmentText({
    required String recordingId,
    required String segmentId,
    required String newText,
  }) async {
    final storedText = await _enc(newText.trim());
    await _db.transaction((txn) async {
      await txn.update(
        'transcript_segments',
        {'text': storedText, 'is_edited': 1},
        where: 'id = ? AND recording_id = ?',
        whereArgs: [segmentId, recordingId],
      );
      await txn.update(
        'recordings',
        {'updated_at': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [recordingId],
      );
      await _rebuildSearchIndexTxn(txn, recordingId);
    });
  }

  // ==================== SUMMARIES & ACTION ITEMS ====================

  Future<void> saveSummary(SummaryRecord summary) async {
    await _db.transaction((txn) async {
      await _insertSummaryTxn(txn, summary);
      await txn.update(
        'recordings',
        {'updated_at': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [summary.recordingId],
      );
      await _rebuildSearchIndexTxn(txn, summary.recordingId);
    });
  }

  Future<void> deleteSummary(String recordingId, String summaryId) async {
    await _db.transaction((txn) async {
      await txn.delete('summaries', where: 'id = ?', whereArgs: [summaryId]);
      await _rebuildSearchIndexTxn(txn, recordingId);
    });
  }

  Future<void> toggleActionItem(String actionItemId, bool isCompleted) async {
    await _db.update(
      'action_items',
      {'is_completed': isCompleted ? 1 : 0},
      where: 'id = ?',
      whereArgs: [actionItemId],
    );
  }

  // ==================== CUSTOM STYLES ====================

  Future<List<CustomSummaryStyle>> listCustomStyles() async {
    final rows = await _db.query(
      'custom_styles',
      orderBy: 'created_at DESC',
    );
    return rows
        .map(
          (r) => CustomSummaryStyle(
            id: r['id'] as String,
            name: r['name'] as String,
            prompt: r['prompt'] as String,
            createdAt: DateTime.fromMillisecondsSinceEpoch(
              r['created_at'] as int,
            ),
          ),
        )
        .toList();
  }

  Future<CustomSummaryStyle> saveCustomStyle({
    required String name,
    required String prompt,
  }) async {
    final style = CustomSummaryStyle(
      id: _uuid.v4(),
      name: name.trim(),
      prompt: prompt.trim(),
      createdAt: DateTime.now(),
    );
    await _db.insert('custom_styles', {
      'id': style.id,
      'name': style.name,
      'prompt': style.prompt,
      'created_at': style.createdAt.millisecondsSinceEpoch,
    });
    return style;
  }

  Future<void> deleteCustomStyle(String styleId) async {
    await _db.delete('custom_styles', where: 'id = ?', whereArgs: [styleId]);
  }

  // ==================== INSTALLED MODELS ====================

  Future<Map<String, String>> listInstalledModelPaths() async {
    final rows = await _db.query('installed_models');
    return {
      for (final r in rows) r['id'] as String: r['local_path'] as String,
    };
  }

  Future<void> recordInstalledModel({
    required String id,
    required String name,
    required ModelKind kind,
    required String localPath,
    required int sizeBytes,
    String? sha256,
  }) async {
    await _db.insert(
      'installed_models',
      {
        'id': id,
        'name': name,
        'kind': kind.name,
        'local_path': localPath,
        'size_bytes': sizeBytes,
        'sha256': sha256,
        'installed_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> removeInstalledModel(String id) async {
    await _db.delete('installed_models', where: 'id = ?', whereArgs: [id]);
  }

  // ==================== INTERNAL HELPERS ====================

  Future<void> _insertSummaryTxn(Transaction txn, SummaryRecord summary) async {
    await txn.insert(
      'summaries',
      {
        'id': summary.id,
        'recording_id': summary.recordingId,
        'style_key': summary.styleKey,
        'style_title': summary.styleTitle,
        'custom_prompt': summary.customPrompt,
        'target_language': summary.targetLanguage,
        'content_markdown': await _enc(summary.contentMarkdown),
        'model_name': summary.modelName,
        'created_at': summary.createdAt.millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    await txn.delete(
      'action_items',
      where: 'summary_id = ?',
      whereArgs: [summary.id],
    );

    for (final item in summary.actionItems) {
      await txn.insert('action_items', {
        'id': item.id,
        'summary_id': summary.id,
        'text': await _enc(item.text),
        'assignee': item.assignee,
        'deadline': item.deadline,
        'is_completed': item.isCompleted ? 1 : 0,
        'sort_order': item.sortOrder,
      });
    }
  }

  Future<void> _rebuildSearchIndexTxn(
    Transaction txn,
    String recordingId,
  ) async {
    await txn.delete(
      'search_index',
      where: 'recording_id = ?',
      whereArgs: [recordingId],
    );

    // Do not write plaintext content into FTS5 while at-rest encryption is on.
    if (isEncryptionActive) return;

    final segs = await txn.query(
      'transcript_segments',
      columns: ['text'],
      where: 'recording_id = ?',
      whereArgs: [recordingId],
    );
    if (segs.isNotEmpty) {
      final combined = segs.map((s) => s['text'] as String).join(' ');
      await txn.insert('search_index', {
        'recording_id': recordingId,
        'source_kind': 'transcript',
        'content': combined,
      });
    }

    final sums = await txn.query(
      'summaries',
      columns: ['content_markdown'],
      where: 'recording_id = ?',
      whereArgs: [recordingId],
    );
    if (sums.isNotEmpty) {
      final combined = sums.map((s) => s['content_markdown'] as String).join(' ');
      await txn.insert('search_index', {
        'recording_id': recordingId,
        'source_kind': 'summary',
        'content': combined,
      });
    }
  }

  Future<Recording> _mapRecording(
    Map<String, Object?> row, {
    required List<String> tags,
  }) async {
    final sourceStr = row['source_type'] as String? ?? 'microphone';
    final statusStr = row['status'] as String? ?? 'ready';
    final title = await _dec(row['title'] as String);

    return Recording(
      id: row['id'] as String,
      title: title,
      folderId: row['folder_id'] as String?,
      audioPath: row['audio_path'] as String?,
      audioDeleted: (row['audio_deleted'] as int? ?? 0) == 1,
      durationMs: row['duration_ms'] as int? ?? 0,
      languageCode: row['language_code'] as String? ?? 'nl',
      source: RecordingSource.values.firstWhere(
        (e) => e.name == sourceStr,
        orElse: () => RecordingSource.microphone,
      ),
      status: RecordingStatus.values.firstWhere(
        (e) => e.name == statusStr,
        orElse: () => RecordingStatus.ready,
      ),
      diarizationEnabled: (row['diarization_enabled'] as int? ?? 1) == 1,
      createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(row['updated_at'] as int),
      tags: tags,
      speakerCount: (row['speaker_count'] as int?) ?? 0,
      summaryCount: (row['summary_count'] as int?) ?? 0,
    );
  }

  Speaker _mapSpeaker(Map<String, Object?> row) {
    return Speaker(
      id: row['id'] as String,
      recordingId: row['recording_id'] as String,
      speakerIndex: row['speaker_index'] as int,
      defaultLabel: row['default_label'] as String,
      customName: row['custom_name'] as String?,
      colorIndex: row['color_index'] as int? ?? 0,
    );
  }

  Future<TranscriptSegment> _mapSegment(Map<String, Object?> row) async {
    return TranscriptSegment(
      id: row['id'] as String,
      recordingId: row['recording_id'] as String,
      speakerId: row['speaker_id'] as String?,
      startMs: row['start_ms'] as int,
      endMs: row['end_ms'] as int,
      text: await _dec(row['text'] as String),
      isEdited: (row['is_edited'] as int? ?? 0) == 1,
      sortOrder: row['sort_order'] as int,
    );
  }

  Future<SummaryRecord> _mapSummary(
    Map<String, Object?> row, {
    required List<ActionItem> actionItems,
  }) async {
    return SummaryRecord(
      id: row['id'] as String,
      recordingId: row['recording_id'] as String,
      styleKey: row['style_key'] as String,
      styleTitle: row['style_title'] as String,
      customPrompt: row['custom_prompt'] as String?,
      targetLanguage: row['target_language'] as String? ?? 'auto',
      contentMarkdown: await _dec(row['content_markdown'] as String),
      modelName: row['model_name'] as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
      actionItems: actionItems,
    );
  }

  Future<ActionItem> _mapActionItem(Map<String, Object?> row) async {
    return ActionItem(
      id: row['id'] as String,
      summaryId: row['summary_id'] as String,
      text: await _dec(row['text'] as String),
      assignee: row['assignee'] as String?,
      deadline: row['deadline'] as String?,
      isCompleted: (row['is_completed'] as int? ?? 0) == 1,
      sortOrder: row['sort_order'] as int,
    );
  }
}
