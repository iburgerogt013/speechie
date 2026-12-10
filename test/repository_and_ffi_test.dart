import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:speechie/core/security/local_crypto_service.dart';
import 'package:speechie/data/database/speechie_database.dart';
import 'package:speechie/data/repositories/recording_repository.dart';
import 'package:speechie/domain/models/recording.dart';
import 'package:speechie/ffi/speechie_core_bindings.dart';
import 'package:speechie/services/pipeline/local_ai_pipeline.dart';

void main() {
  group('RecordingRepository (SQLite + FTS5 + AES-256-GCM)', () {
    late SpeechieDatabase db;
    late RecordingRepository repo;

    setUp(() async {
      db = await SpeechieDatabase.openInMemory();
      repo = RecordingRepository(db);
    });

    tearDown(() async {
      await db.close();
    });

    test('saves recording, searches via FTS5, and propagates speaker rename to summaries & checklists', () async {
      final pipeline = LocalAiPipeline(SpeechieCoreBridge.tryLoad());
      final sample = pipeline.createSampleConversation(speakerPrefix: 'Spreker');
      final tempDetail = RecordingDetail(
        recording: sample.recording,
        speakers: sample.speakers,
        segments: sample.segments,
        summaries: const [],
      );
      final actionSummary = await pipeline.generateSummary(
        detail: tempDetail,
        styleKey: 'action_items',
        styleTitle: 'Actiepunten',
      );
      final shortSummary = await pipeline.generateSummary(
        detail: tempDetail,
        styleKey: 'short',
        styleTitle: 'Kort',
      );

      await repo.saveFullRecording(
        recording: sample.recording,
        speakers: sample.speakers,
        segments: sample.segments,
        summaries: [shortSummary, actionSummary],
      );

      // FTS5 search by word inside transcript
      final hits = await repo.listRecordings(searchQuery: 'privacybelofte');
      expect(hits, hasLength(1));
      expect(hits.first.id, sample.recording.id);

      // Rename Spreker 1 -> Sanne and verify propagation into summaries & action items
      final spk1 = sample.speakers.first;
      await repo.renameSpeaker(
        recordingId: sample.recording.id,
        speakerId: spk1.id,
        newName: 'Sanne',
      );

      final updated = await repo.getRecordingDetail(sample.recording.id);
      expect(updated, isNotNull);
      expect(updated!.speakers.first.displayName, 'Sanne');
      expect(
        updated.summaries.any((s) => s.contentMarkdown.contains('Sanne')),
        isTrue,
      );
      expect(
        updated.summaries.any((s) => s.contentMarkdown.contains('Spreker 1')),
        isFalse,
      );

      // Toggle interactive action item
      final actSummary = updated.summaries
          .firstWhere((s) => s.styleKey == 'action_items');
      expect(actSummary.actionItems, isNotEmpty);
      await repo.toggleActionItem(actSummary.actionItems.first.id, true);

      final afterToggle = await repo.getRecordingDetail(sample.recording.id);
      final toggledItem = afterToggle!.summaries
          .firstWhere((s) => s.styleKey == 'action_items')
          .actionItems
          .first;
      expect(toggledItem.isCompleted, isTrue);

      // Edit segment text & delete audio only
      await repo.updateSegmentText(
        recordingId: sample.recording.id,
        segmentId: sample.segments.first.id,
        newText: 'Aangepaste tekst met vakterm.',
      );
      await repo.deleteAudioOnly(sample.recording.id);

      final finalDetail = await repo.getRecordingDetail(sample.recording.id);
      expect(finalDetail!.recording.audioDeleted, isTrue);
      expect(finalDetail.segments.first.text, 'Aangepaste tekst met vakterm.');
      expect(finalDetail.segments.first.isEdited, isTrue);
    });

    test('migrates database to AES-256-GCM at rest and decrypts transparently on read and search', () async {
      final pipeline = LocalAiPipeline(SpeechieCoreBridge.tryLoad());
      final sample = pipeline.createSampleConversation(speakerPrefix: 'Spreker');
      await repo.saveFullRecording(
        recording: sample.recording,
        speakers: sample.speakers,
        segments: sample.segments,
      );

      final crypto = LocalCryptoService();
      final key = crypto.secretKeyFromBase64(crypto.generateDataKeyBase64());

      await repo.migrateEncryption(enable: true, key: key);
      expect(repo.isEncryptionActive, isTrue);

      // Raw SQLite rows must now hold enc:v1: ciphertext and zero FTS5 plaintext.
      final rawSegs = await db.db.query('transcript_segments');
      expect((rawSegs.first['text'] as String), startsWith('enc:v1:'));
      final rawFts = await db.db.query('search_index');
      expect(rawFts, isEmpty);

      // Repository reads & searches transparently decrypt.
      final detail = await repo.getRecordingDetail(sample.recording.id);
      expect(detail!.recording.title, 'Projectoverleg — Lancering lokale app');
      expect(detail.segments.first.text, contains('volledig lokaal'));
      final encryptedSearch = await repo.listRecordings(searchQuery: 'privacybelofte');
      expect(encryptedSearch, hasLength(1));

      // Migrating back to plaintext restores unencrypted columns and FTS5 index.
      await repo.migrateEncryption(enable: false, key: key);
      expect(repo.isEncryptionActive, isFalse);
      final plainSegs = await db.db.query('transcript_segments');
      expect((plainSegs.first['text'] as String), isNot(startsWith('enc:v1:')));
      final restoredFts = await db.db.query('search_index');
      expect(restoredFts, isNotEmpty);
    });

    test('manages folders and custom summary styles', () async {
      final folder = await repo.createFolder('Werkvergaderingen');
      final folders = await repo.listFolders();
      expect(folders.map((f) => f.name), contains('Werkvergaderingen'));
      await repo.deleteFolder(folder.id);
      expect(await repo.listFolders(), isEmpty);

      final style = await repo.saveCustomStyle(
        name: 'E-mail opvolging',
        prompt: 'Schrijf een korte opvolgmail met afspraken.',
      );
      final styles = await repo.listCustomStyles();
      expect(styles, hasLength(1));
      expect(styles.first.name, 'E-mail opvolging');
      await repo.deleteCustomStyle(style.id);
      expect(await repo.listCustomStyles(), isEmpty);
    });
  });

  group('SpeechieCoreBridge (Native C++ FFI integration)', () {
    test('loads compiled libspeechie_core.so and runs native speaker alignment', () {
      final libPath = '${Directory.current.path}/build/speechie_core/libspeechie_core.so';
      if (!File(libPath).existsSync()) {
        // Skip only if native library wasn't built in this environment.
        return;
      }

      final bridge = SpeechieCoreBridge.tryLoad(explicitPath: libPath);
      expect(bridge.isAvailable, isTrue);

      final caps = bridge.getCapabilities();
      expect(caps.libraryLoaded, isTrue);
      expect(caps.version, '0.1.0');

      final aligned = bridge.alignSpeakers(
        segments: const [
          (startMs: 0, endMs: 1200, speakerIndex: -1, text: 'Hallo.'),
          (startMs: 1400, endMs: 2500, speakerIndex: -1, text: 'Hoe gaat het?'),
          (startMs: 3000, endMs: 4500, speakerIndex: -1, text: 'Goed, dank je!'),
        ],
        intervals: const [
          (startMs: 0, endMs: 2600, speakerIndex: 9),
          (startMs: 2900, endMs: 4600, speakerIndex: 3),
        ],
        maxMergeGapMs: 500,
      );

      expect(aligned, isNotNull);
      expect(aligned!, hasLength(2));
      expect(aligned[0].speakerIndex, 0);
      expect(aligned[0].text, 'Hallo. Hoe gaat het?');
      expect(aligned[1].speakerIndex, 1);
      expect(aligned[1].text, 'Goed, dank je!');
    });
  });
}
