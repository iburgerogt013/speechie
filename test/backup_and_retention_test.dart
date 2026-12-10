import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speechie/data/database/speechie_database.dart';
import 'package:speechie/data/repositories/recording_repository.dart';
import 'package:speechie/domain/models/recording.dart';
import 'package:speechie/services/backup/encrypted_backup_service.dart';
import 'package:speechie/services/export/export_service.dart';
import 'package:speechie/services/storage/audio_retention_service.dart';

void main() {
  group('EncryptedBackupService', () {
    late Directory tempDir;
    SpeechieDatabase? activeDb;

    /// Closes any currently open in-memory database and opens a brand-new,
    /// empty in-memory [SpeechieDatabase] (sqflite reuses the same instance for
    /// `inMemoryDatabasePath` while a handle remains open).
    Future<RecordingRepository> openFreshRepo() async {
      if (activeDb != null) {
        await activeDb!.close();
        activeDb = null;
      }
      activeDb = await SpeechieDatabase.openInMemory();
      return RecordingRepository(activeDb!);
    }

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('speechie_backup_test_');
    });

    tearDown(() async {
      if (activeDb != null) {
        await activeDb!.close();
        activeDb = null;
      }
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<({Folder folder, CustomSummaryStyle style, RecordingDetail detail, Uint8List audioBytes})>
        seedFullLibrary(RecordingRepository repo) async {
      final folder = await repo.createFolder('Klantgesprekken');
      final style = await repo.saveCustomStyle(
        name: 'Directie-update',
        prompt: 'Vat de kernbesluiten samen in 5 zakelijke bullets.',
      );

      final audioBytes = Uint8List.fromList(
        List<int>.generate(4096, (i) => (i * 31 + 7) & 0xff),
      );
      final audioFile = File(p.join(tempDir.path, 'source_rec_1.wav'));
      await audioFile.writeAsBytes(audioBytes);

      final createdAt = DateTime.utc(2026, 11, 20, 14, 15, 30, 250);
      final updatedAt = DateTime.utc(2026, 11, 20, 14, 45, 0, 500);

      final recording = Recording(
        id: 'rec-full-1',
        title: 'Kwartaalreview Q4 & Privacy',
        folderId: folder.id,
        audioPath: audioFile.path,
        audioDeleted: false,
        durationMs: 125400,
        languageCode: 'nl',
        source: RecordingSource.desktopSystemAudio,
        status: RecordingStatus.ready,
        diarizationEnabled: true,
        createdAt: createdAt,
        updatedAt: updatedAt,
      );

      const speakers = [
        Speaker(
          id: 'spk-1',
          recordingId: 'rec-full-1',
          speakerIndex: 0,
          defaultLabel: 'Spreker 1',
          customName: 'Sanne de Vries',
          colorIndex: 0,
        ),
        Speaker(
          id: 'spk-2',
          recordingId: 'rec-full-1',
          speakerIndex: 1,
          defaultLabel: 'Spreker 2',
          customName: null,
          colorIndex: 1,
        ),
      ];

      const segments = [
        TranscriptSegment(
          id: 'seg-1',
          recordingId: 'rec-full-1',
          speakerId: 'spk-1',
          startMs: 0,
          endMs: 6400,
          text: 'Welkom allemaal, alle data blijft 100% lokaal versleuteld.',
          isEdited: true,
          sortOrder: 0,
        ),
        TranscriptSegment(
          id: 'seg-2',
          recordingId: 'rec-full-1',
          speakerId: 'spk-2',
          startMs: 6800,
          endMs: 14200,
          text: 'Top, ik rond de backup-verificatie voor vrijdag af.',
          isEdited: false,
          sortOrder: 1,
        ),
      ];

      final summaries = [
        SummaryRecord(
          id: 'sum-1',
          recordingId: 'rec-full-1',
          styleKey: 'action_items',
          styleTitle: 'Actiepunten',
          customPrompt: 'Extraheer concrete taken.',
          targetLanguage: 'nl',
          contentMarkdown:
              '- [x] Sanne de Vries publiceert privacyoverzicht\n- [ ] Spreker 2 verifieert backup',
          modelName: 'qwen2.5-3b-q4',
          createdAt: updatedAt,
          actionItems: const [
            ActionItem(
              id: 'ai-1',
              summaryId: 'sum-1',
              text: 'Sanne de Vries publiceert privacyoverzicht',
              assignee: 'Sanne de Vries',
              deadline: '2026-11-22',
              isCompleted: true,
              sortOrder: 0,
            ),
            ActionItem(
              id: 'ai-2',
              summaryId: 'sum-1',
              text: 'Spreker 2 verifieert backup',
              assignee: 'Spreker 2',
              deadline: 'vrijdag',
              isCompleted: false,
              sortOrder: 1,
            ),
          ],
        ),
      ];

      await repo.saveFullRecording(
        recording: recording,
        speakers: speakers,
        segments: segments,
        summaries: summaries,
      );

      final detail = (await repo.getRecordingDetail(recording.id))!;
      return (
        folder: folder,
        style: style,
        detail: detail,
        audioBytes: audioBytes,
      );
    }

    test('exports full encrypted library with audio, inspects manifest, and restores 100% faithfully into fresh DB', () async {
      final sourceRepo = await openFreshRepo();
      final seeded = await seedFullLibrary(sourceRepo);
      const passphrase = 'correct-horse-battery-staple!';

      final backupBytes = await EncryptedBackupService.exportEncryptedBackup(
        repo: sourceRepo,
        passphrase: passphrase,
        includeAudio: true,
      );

      // Verify outer ZIP structure only exposes manifest.json and payload.enc.
      final outerZip = ZipDecoder().decodeBytes(backupBytes);
      expect(
        outerZip.files.map((f) => f.name).toSet(),
        equals({'manifest.json', 'payload.enc'}),
      );
      final manifestJson = jsonDecode(
        utf8.decode(
          outerZip.files.firstWhere((f) => f.name == 'manifest.json').content,
        ),
      ) as Map<String, dynamic>;
      expect(manifestJson['schema_version'], 1);
      expect(manifestJson['format'], 'speechie-encrypted-backup-v1');
      expect(manifestJson['kdf'], 'pbkdf2-hmac-sha256');
      expect(manifestJson['iterations'], 120000);
      expect(manifestJson['recording_count'], 1);
      expect(manifestJson['includes_audio'], isTrue);
      expect(manifestJson['salt_b64'], isA<String>());
      expect(manifestJson['nonce_b64'], isA<String>());
      expect(manifestJson['exported_at'], isA<String>());

      // Inspect archive without decrypting.
      final info = EncryptedBackupService.inspectArchive(backupBytes);
      expect(info.isEncrypted, isTrue);
      expect(info.schemaVersion, 1);
      expect(info.format, 'speechie-encrypted-backup-v1');
      expect(info.recordingCount, 1);
      expect(info.includesAudio, isTrue);
      expect(info.kdf, 'pbkdf2-hmac-sha256');
      expect(info.iterations, 120000);
      expect(info.exportedAt, isNotNull);

      // Switch to a brand-new empty DB and import.
      final targetRepo = await openFreshRepo();
      expect(await targetRepo.listRecordings(), isEmpty);

      final restoreAudioDir = Directory(p.join(tempDir.path, 'restored_audio'));
      final importResult = await EncryptedBackupService.importEncryptedBackup(
        repo: targetRepo,
        archiveBytes: backupBytes,
        passphrase: passphrase,
        audioRestoreDir: restoreAudioDir,
      );

      expect(importResult.importedRecordings, 1);
      expect(importResult.skippedDuplicates, 0);
      expect(importResult.importedFolders, 1);
      expect(importResult.importedCustomStyles, 1);
      expect(importResult.restoredAudioFiles, 1);
      expect(importResult.warnings, isEmpty);

      // Verify folders match.
      final restoredFolders = await targetRepo.listFolders();
      expect(restoredFolders, hasLength(1));
      expect(restoredFolders.first.name, seeded.folder.name);

      // Verify custom styles match.
      final restoredStyles = await targetRepo.listCustomStyles();
      expect(restoredStyles, hasLength(1));
      expect(restoredStyles.first.name, seeded.style.name);
      expect(restoredStyles.first.prompt, seeded.style.prompt);

      // Verify recording and every nested entity match 100%.
      final restoredDetail =
          await targetRepo.getRecordingDetail(seeded.detail.recording.id);
      expect(restoredDetail, isNotNull);

      final origRec = seeded.detail.recording;
      final restRec = restoredDetail!.recording;
      expect(restRec.id, origRec.id);
      expect(restRec.title, origRec.title);
      expect(restRec.folderId, restoredFolders.first.id);
      expect(restRec.audioDeleted, isFalse);
      expect(restRec.audioPath, isNotNull);
      expect(restRec.durationMs, origRec.durationMs);
      expect(restRec.languageCode, origRec.languageCode);
      expect(restRec.source, origRec.source);
      expect(restRec.status, origRec.status);
      expect(restRec.diarizationEnabled, origRec.diarizationEnabled);
      expect(
        restRec.createdAt.millisecondsSinceEpoch,
        origRec.createdAt.millisecondsSinceEpoch,
      );
      expect(
        restRec.updatedAt.millisecondsSinceEpoch,
        origRec.updatedAt.millisecondsSinceEpoch,
      );

      // Verify restored audio bytes match byte-for-byte.
      final restoredAudioFile = File(restRec.audioPath!);
      expect(await restoredAudioFile.exists(), isTrue);
      expect(p.dirname(restoredAudioFile.path), restoreAudioDir.path);
      expect(await restoredAudioFile.readAsBytes(), equals(seeded.audioBytes));

      // Verify speakers (including custom_name & color_index).
      expect(restoredDetail.speakers, hasLength(2));
      expect(restoredDetail.speakers[0].id, 'spk-1');
      expect(restoredDetail.speakers[0].defaultLabel, 'Spreker 1');
      expect(restoredDetail.speakers[0].customName, 'Sanne de Vries');
      expect(restoredDetail.speakers[0].displayName, 'Sanne de Vries');
      expect(restoredDetail.speakers[0].colorIndex, 0);
      expect(restoredDetail.speakers[1].id, 'spk-2');
      expect(restoredDetail.speakers[1].customName, isNull);
      expect(restoredDetail.speakers[1].colorIndex, 1);

      // Verify transcript segments (including isEdited & sortOrder).
      expect(restoredDetail.segments, hasLength(2));
      expect(restoredDetail.segments[0].id, 'seg-1');
      expect(restoredDetail.segments[0].speakerId, 'spk-1');
      expect(restoredDetail.segments[0].startMs, 0);
      expect(restoredDetail.segments[0].endMs, 6400);
      expect(
        restoredDetail.segments[0].text,
        'Welkom allemaal, alle data blijft 100% lokaal versleuteld.',
      );
      expect(restoredDetail.segments[0].isEdited, isTrue);
      expect(restoredDetail.segments[0].sortOrder, 0);
      expect(restoredDetail.segments[1].id, 'seg-2');
      expect(restoredDetail.segments[1].isEdited, isFalse);
      expect(restoredDetail.segments[1].sortOrder, 1);

      // Verify summaries & action items (including isCompleted, assignee, deadline).
      expect(restoredDetail.summaries, hasLength(1));
      final restSum = restoredDetail.summaries.first;
      expect(restSum.id, 'sum-1');
      expect(restSum.styleKey, 'action_items');
      expect(restSum.styleTitle, 'Actiepunten');
      expect(restSum.customPrompt, 'Extraheer concrete taken.');
      expect(restSum.targetLanguage, 'nl');
      expect(restSum.modelName, 'qwen2.5-3b-q4');
      expect(
        restSum.createdAt.millisecondsSinceEpoch,
        seeded.detail.summaries.first.createdAt.millisecondsSinceEpoch,
      );
      expect(restSum.actionItems, hasLength(2));
      expect(restSum.actionItems[0].id, 'ai-1');
      expect(restSum.actionItems[0].text, 'Sanne de Vries publiceert privacyoverzicht');
      expect(restSum.actionItems[0].assignee, 'Sanne de Vries');
      expect(restSum.actionItems[0].deadline, '2026-11-22');
      expect(restSum.actionItems[0].isCompleted, isTrue);
      expect(restSum.actionItems[1].id, 'ai-2');
      expect(restSum.actionItems[1].isCompleted, isFalse);

      // Verify FTS5 index was rebuilt on import.
      final searchHits = await targetRepo.listRecordings(searchQuery: 'versleuteld');
      expect(searchHits, hasLength(1));
      expect(searchHits.first.id, origRec.id);
    });

    test('exports a single recording when singleRecordingId is specified', () async {
      final sourceRepo = await openFreshRepo();
      final seeded = await seedFullLibrary(sourceRepo);
      final now = DateTime.utc(2026, 12, 1, 10, 0);
      await sourceRepo.saveFullRecording(
        recording: Recording(
          id: 'rec-other-2',
          title: 'Niet exporteren',
          durationMs: 5000,
          createdAt: now,
          updatedAt: now,
        ),
        speakers: const [],
        segments: const [],
      );

      final singleBytes = await EncryptedBackupService.exportEncryptedBackup(
        repo: sourceRepo,
        passphrase: 'single-rec-passphrase',
        singleRecordingId: seeded.detail.recording.id,
        pbkdf2Iterations: 5000,
      );

      final info = EncryptedBackupService.inspectArchive(singleBytes);
      expect(info.isEncrypted, isTrue);
      expect(info.recordingCount, 1);

      final targetRepo = await openFreshRepo();
      final result = await EncryptedBackupService.importEncryptedBackup(
        repo: targetRepo,
        archiveBytes: singleBytes,
        passphrase: 'single-rec-passphrase',
      );
      expect(result.importedRecordings, 1);
      final recordings = await targetRepo.listRecordings();
      expect(recordings, hasLength(1));
      expect(recordings.first.id, seeded.detail.recording.id);
    });

    test('validates non-empty passphrase on export', () async {
      final sourceRepo = await openFreshRepo();
      expect(
        () => EncryptedBackupService.exportEncryptedBackup(
          repo: sourceRepo,
          passphrase: '',
        ),
        throwsArgumentError,
      );
      expect(
        () => EncryptedBackupService.exportEncryptedBackup(
          repo: sourceRepo,
          passphrase: '   ',
        ),
        throwsArgumentError,
      );
    });

    test('wrong passphrase throws BackupDecryptionException', () async {
      final sourceRepo = await openFreshRepo();
      await seedFullLibrary(sourceRepo);
      final backupBytes = await EncryptedBackupService.exportEncryptedBackup(
        repo: sourceRepo,
        passphrase: 'right-passphrase',
        pbkdf2Iterations: 5000,
      );

      final targetRepo = await openFreshRepo();
      await expectLater(
        EncryptedBackupService.importEncryptedBackup(
          repo: targetRepo,
          archiveBytes: backupBytes,
          passphrase: 'wrong-passphrase',
        ),
        throwsA(isA<BackupDecryptionException>()),
      );
      expect(await targetRepo.listRecordings(), isEmpty);
    });

    test('flipping 1 byte in payload.enc throws BackupDecryptionException (GCM MAC verified)', () async {
      final sourceRepo = await openFreshRepo();
      await seedFullLibrary(sourceRepo);
      const passphrase = 'tamper-test-passphrase';
      final backupBytes = await EncryptedBackupService.exportEncryptedBackup(
        repo: sourceRepo,
        passphrase: passphrase,
        pbkdf2Iterations: 5000,
      );

      Uint8List tamperPayloadByte(Uint8List originalZipBytes, int indexFromEnd) {
        final outer = ZipDecoder().decodeBytes(originalZipBytes);
        final rebuilt = Archive();
        for (final file in outer.files) {
          final bytes = Uint8List.fromList(file.content);
          if (file.name == 'payload.enc') {
            final idx = bytes.length - indexFromEnd;
            bytes[idx] ^= 0x01;
          }
          rebuilt.addFile(ArchiveFile(file.name, bytes.length, bytes));
        }
        return Uint8List.fromList(ZipEncoder().encode(rebuilt));
      }

      final targetRepo = await openFreshRepo();

      // Flip 1 bit inside the ciphertext body.
      final tamperedCiphertext = tamperPayloadByte(backupBytes, 32);
      await expectLater(
        EncryptedBackupService.importEncryptedBackup(
          repo: targetRepo,
          archiveBytes: tamperedCiphertext,
          passphrase: passphrase,
        ),
        throwsA(isA<BackupDecryptionException>()),
      );

      // Flip 1 bit inside the 16-byte GCM authentication tag.
      final tamperedMac = tamperPayloadByte(backupBytes, 1);
      await expectLater(
        EncryptedBackupService.importEncryptedBackup(
          repo: targetRepo,
          archiveBytes: tamperedMac,
          passphrase: passphrase,
        ),
        throwsA(isA<BackupDecryptionException>()),
      );
      expect(await targetRepo.listRecordings(), isEmpty);
    });

    test('importing the same backup a second time skips duplicates cleanly', () async {
      final sourceRepo = await openFreshRepo();
      await seedFullLibrary(sourceRepo);
      const passphrase = 'duplicate-check-passphrase';
      final backupBytes = await EncryptedBackupService.exportEncryptedBackup(
        repo: sourceRepo,
        passphrase: passphrase,
        includeAudio: false,
        pbkdf2Iterations: 5000,
      );

      final targetRepo = await openFreshRepo();

      final firstImport = await EncryptedBackupService.importEncryptedBackup(
        repo: targetRepo,
        archiveBytes: backupBytes,
        passphrase: passphrase,
      );
      expect(firstImport.importedRecordings, 1);
      expect(firstImport.skippedDuplicates, 0);
      expect(firstImport.importedFolders, 1);
      expect(firstImport.importedCustomStyles, 1);

      final secondImport = await EncryptedBackupService.importEncryptedBackup(
        repo: targetRepo,
        archiveBytes: backupBytes,
        passphrase: passphrase,
      );
      expect(secondImport.importedRecordings, 0);
      expect(secondImport.skippedDuplicates, 1);
      expect(secondImport.importedFolders, 0);
      expect(secondImport.importedCustomStyles, 0);
      expect(await targetRepo.listRecordings(), hasLength(1));
      expect(await targetRepo.listFolders(), hasLength(1));
      expect(await targetRepo.listCustomStyles(), hasLength(1));
    });

    test('supports inspecting and importing legacy unencrypted ExportService backup ZIPs', () async {
      final sourceRepo = await openFreshRepo();
      final seeded = await seedFullLibrary(sourceRepo);
      final legacyZip = ExportService.toLocalBackupZipBytes(seeded.detail);

      final info = EncryptedBackupService.inspectArchive(legacyZip);
      expect(info.isEncrypted, isFalse);
      expect(info.recordingCount, 1);
      expect(info.includesAudio, isFalse);

      final targetRepo = await openFreshRepo();

      final firstImport = await EncryptedBackupService.importEncryptedBackup(
        repo: targetRepo,
        archiveBytes: legacyZip,
        passphrase: '',
      );
      expect(firstImport.importedRecordings, 1);
      expect(firstImport.skippedDuplicates, 0);

      final restored =
          await targetRepo.getRecordingDetail(seeded.detail.recording.id);
      expect(restored, isNotNull);
      expect(restored!.recording.title, seeded.detail.recording.title);
      expect(restored.speakers, hasLength(2));
      expect(restored.speakers.first.customName, 'Sanne de Vries');
      expect(restored.segments, hasLength(2));
      expect(restored.summaries, hasLength(1));
      expect(restored.summaries.first.actionItems.first.isCompleted, isTrue);

      // Second import skips legacy duplicate too.
      final secondImport = await EncryptedBackupService.importEncryptedBackup(
        repo: targetRepo,
        archiveBytes: legacyZip,
        passphrase: '',
      );
      expect(secondImport.importedRecordings, 0);
      expect(secondImport.skippedDuplicates, 1);
    });
  });

  group('AudioRetentionService', () {
    late Directory tempDir;
    late SpeechieDatabase db;
    late RecordingRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('speechie_retention_test_');
      db = await SpeechieDatabase.openInMemory();
      repo = RecordingRepository(db);
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<File> createRecordingWithAudio({
      required String id,
      required String title,
      required DateTime createdAt,
      required int sizeBytes,
    }) async {
      final audioFile = File(p.join(tempDir.path, '$id.wav'));
      await audioFile.writeAsBytes(Uint8List(sizeBytes));

      await repo.saveFullRecording(
        recording: Recording(
          id: id,
          title: title,
          audioPath: audioFile.path,
          audioDeleted: false,
          durationMs: 15000,
          createdAt: createdAt,
          updatedAt: createdAt,
        ),
        speakers: [
          Speaker(
            id: 'spk-$id',
            recordingId: id,
            speakerIndex: 0,
            defaultLabel: 'Spreker 1',
            customName: 'Bram',
            colorIndex: 0,
          ),
        ],
        segments: [
          TranscriptSegment(
            id: 'seg-$id',
            recordingId: id,
            speakerId: 'spk-$id',
            startMs: 0,
            endMs: 5000,
            text: 'Belangrijke transcriptie voor $id.',
            sortOrder: 0,
          ),
        ],
        summaries: [
          SummaryRecord(
            id: 'sum-$id',
            recordingId: id,
            styleKey: 'short',
            styleTitle: 'Kort',
            contentMarkdown: 'Samenvatting voor $id.',
            modelName: 'test-llm',
            createdAt: createdAt,
          ),
        ],
      );
      return audioFile;
    }

    test('measures storage accurately, prunes only recordings older than 30 days while keeping text/summaries, and pruneAllAudio frees the rest', () async {
      final now = DateTime.utc(2026, 12, 10, 12, 0);

      final oldFile1 = await createRecordingWithAudio(
        id: 'rec-old-45d',
        title: 'Oude opname 45 dagen',
        createdAt: now.subtract(const Duration(days: 45)),
        sizeBytes: 2048,
      );
      final oldFile2 = await createRecordingWithAudio(
        id: 'rec-old-31d',
        title: 'Oude opname 31 dagen',
        createdAt: now.subtract(const Duration(days: 31)),
        sizeBytes: 3072,
      );
      final recentFile = await createRecordingWithAudio(
        id: 'rec-recent-10d',
        title: 'Recente opname 10 dagen',
        createdAt: now.subtract(const Duration(days: 10)),
        sizeBytes: 5120,
      );

      // Keep forever policy: nothing prunable.
      final foreverReport = await AudioRetentionService.inspectStorage(
        repo,
        policy: AudioRetentionPolicy.keepForever,
        now: now,
      );
      expect(foreverReport.fileCount, 3);
      expect(foreverReport.totalBytes, 10240);
      expect(foreverReport.prunableCount, 0);
      expect(foreverReport.prunableBytes, 0);
      expect(foreverReport.formattedTotalSize, '10.0 KB');

      final foreverPrune = await AudioRetentionService.pruneExpiredAudio(
        repo: repo,
        policy: AudioRetentionPolicy.keepForever,
        now: now,
      );
      expect(foreverPrune.prunedCount, 0);
      expect(foreverPrune.freedBytes, 0);

      // 30-day policy: two older recordings are prunable (2048 + 3072 = 5120 bytes).
      final report30 = await AudioRetentionService.inspectStorage(
        repo,
        policy: AudioRetentionPolicy.deleteAfter30Days,
        now: now,
      );
      expect(report30.fileCount, 3);
      expect(report30.totalBytes, 10240);
      expect(report30.prunableCount, 2);
      expect(report30.prunableBytes, 5120);

      final prune30 = await AudioRetentionService.pruneExpiredAudio(
        repo: repo,
        policy: AudioRetentionPolicy.deleteAfter30Days,
        now: now,
      );
      expect(prune30.prunedCount, 2);
      expect(prune30.freedBytes, 5120);

      // Expired audio files deleted on disk; recent audio file untouched.
      expect(await oldFile1.exists(), isFalse);
      expect(await oldFile2.exists(), isFalse);
      expect(await recentFile.exists(), isTrue);

      // Pruned recordings keep their transcripts, speakers, and summaries intact.
      final prunedDetail = await repo.getRecordingDetail('rec-old-45d');
      expect(prunedDetail, isNotNull);
      expect(prunedDetail!.recording.audioDeleted, isTrue);
      expect(prunedDetail.recording.audioPath, isNull);
      expect(prunedDetail.speakers.first.displayName, 'Bram');
      expect(
        prunedDetail.segments.first.text,
        'Belangrijke transcriptie voor rec-old-45d.',
      );
      expect(
        prunedDetail.summaries.first.contentMarkdown,
        'Samenvatting voor rec-old-45d.',
      );

      // Recent recording still has audio intact.
      final recentDetail = await repo.getRecordingDetail('rec-recent-10d');
      expect(recentDetail!.recording.audioDeleted, isFalse);
      expect(recentDetail.recording.audioPath, recentFile.path);

      // Storage report now shows only the 1 remaining file (5120 bytes).
      final afterPrune30Report = await AudioRetentionService.inspectStorage(
        repo,
        policy: AudioRetentionPolicy.deleteAfter30Days,
        now: now,
      );
      expect(afterPrune30Report.fileCount, 1);
      expect(afterPrune30Report.totalBytes, 5120);
      expect(afterPrune30Report.prunableCount, 0);
      expect(afterPrune30Report.prunableBytes, 0);

      // pruneAllAudio frees remaining audio while keeping text & summaries.
      final pruneAll = await AudioRetentionService.pruneAllAudio(repo: repo);
      expect(pruneAll.prunedCount, 1);
      expect(pruneAll.freedBytes, 5120);
      expect(await recentFile.exists(), isFalse);

      final finalReport = await AudioRetentionService.inspectStorage(repo);
      expect(finalReport.fileCount, 0);
      expect(finalReport.totalBytes, 0);
      expect(finalReport.formattedTotalSize, '0 B');

      final recentAfterAll = await repo.getRecordingDetail('rec-recent-10d');
      expect(recentAfterAll!.recording.audioDeleted, isTrue);
      expect(
        recentAfterAll.segments.first.text,
        'Belangrijke transcriptie voor rec-recent-10d.',
      );
      expect(
        recentAfterAll.summaries.first.contentMarkdown,
        'Samenvatting voor rec-recent-10d.',
      );
    });
  });
}
