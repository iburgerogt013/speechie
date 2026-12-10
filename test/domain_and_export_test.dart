import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speechie/domain/models/recording.dart';
import 'package:speechie/domain/services/speaker_name_sync.dart';
import 'package:speechie/domain/services/summary_styles.dart';
import 'package:speechie/services/export/export_service.dart';

void main() {
  group('SpeakerNameSyncService', () {
    test('replaces speaker name with word boundaries without corrupting Spreker 10', () {
      const input =
          'Spreker 1 opende het overleg. Daarna reageerde Spreker 10. '
          'Actie voor Spreker 1: stuur de notulen.';
      final updated = SpeakerNameSyncService.replaceSpeakerName(
        input,
        oldName: 'Spreker 1',
        newName: 'Sanne',
      );
      expect(
        updated,
        'Sanne opende het overleg. Daarna reageerde Spreker 10. '
        'Actie voor Sanne: stuur de notulen.',
      );
    });

    test('formats timestamps for UI, SRT, and VTT', () {
      expect(SpeakerNameSyncService.formatTimestamp(65000), '01:05');
      expect(SpeakerNameSyncService.formatTimestamp(3661000), '1:01:01');
      expect(
        SpeakerNameSyncService.formatSrtTimestamp(3723456),
        '01:02:03,456',
      );
      expect(
        SpeakerNameSyncService.formatVttTimestamp(3723456),
        '01:02:03.456',
      );
    });
  });

  group('SummaryPromptEngine', () {
    test('chunks long transcripts cleanly on line boundaries with overlap', () {
      final lines = List.generate(
        50,
        (i) => 'Spreker ${i % 2 + 1}: Dit is beurt nummer $i met inhoudelijke details.',
      );
      final transcript = lines.join('\n');
      final chunks = SummaryPromptEngine.chunkTranscript(
        transcript,
        maxCharsPerChunk: 500,
        overlapChars: 80,
      );

      expect(chunks.length, greaterThan(4));
      for (final chunk in chunks) {
        expect(chunk.length, lessThanOrEqualTo(620));
      }
    });

    test('extracts interactive checklist items from markdown', () {
      const md = '''
- [ ] Sanne stuurt release-notities (donderdag)
- [x] Bram test Android APK
''';
      var seq = 0;
      final items = SummaryPromptEngine.extractActionItems(
        summaryId: 'sum-1',
        markdown: md,
        idGenerator: () => 'item-${seq++}',
      );
      expect(items, hasLength(2));
      expect(items[0].isCompleted, isFalse);
      expect(items[0].text, contains('Sanne'));
      expect(items[1].isCompleted, isTrue);
      expect(items[1].text, contains('Bram'));
    });

    test('builds prompt respecting auto vs explicit target language', () {
      final autoPrompt = SummaryPromptEngine.buildPrompt(
        styleKey: 'plain_b1',
        transcriptText: 'Sanne: Hoi!',
        targetLanguage: 'auto',
      );
      expect(autoPrompt.systemPrompt, contains('SAME language'));
      expect(autoPrompt.userPrompt, contains('B1'));

      final enPrompt = SummaryPromptEngine.buildPrompt(
        styleKey: 'minutes',
        transcriptText: 'Sanne: Hoi!',
        targetLanguage: 'en',
      );
      expect(enPrompt.systemPrompt, contains('English'));
    });
  });

  group('ExportService', () {
    final now = DateTime(2026, 12, 10, 9, 30);
    final detail = RecordingDetail(
      recording: Recording(
        id: 'rec-1',
        title: 'Teamoverleg & Planning',
        durationMs: 42000,
        languageCode: 'nl',
        createdAt: now,
        updatedAt: now,
      ),
      speakers: const [
        Speaker(
          id: 'spk-1',
          recordingId: 'rec-1',
          speakerIndex: 0,
          defaultLabel: 'Spreker 1',
          customName: 'Sanne',
          colorIndex: 0,
        ),
      ],
      segments: const [
        TranscriptSegment(
          id: 'seg-1',
          recordingId: 'rec-1',
          speakerId: 'spk-1',
          startMs: 0,
          endMs: 12500,
          text: 'Alles blijft 100% lokaal & veilig.',
          sortOrder: 0,
        ),
      ],
      summaries: [
        SummaryRecord(
          id: 'sum-1',
          recordingId: 'rec-1',
          styleKey: 'action_items',
          styleTitle: 'Actiepunten',
          contentMarkdown: '- [ ] Sanne rondt testen af',
          modelName: 'test-model',
          createdAt: now,
          actionItems: const [
            ActionItem(
              id: 'ai-1',
              summaryId: 'sum-1',
              text: 'Sanne rondt testen af',
              isCompleted: true,
              sortOrder: 0,
            ),
          ],
        ),
      ],
    );

    test('exports Markdown, TXT, SRT, and VTT cleanly', () {
      final md = ExportService.toMarkdown(detail);
      expect(md, contains('# Teamoverleg & Planning'));
      expect(md, contains('- [x] Sanne rondt testen af'));
      expect(md, contains('[00:00] Sanne: Alles blijft 100% lokaal & veilig.'));

      final txt = ExportService.toPlainText(detail);
      expect(txt, contains('[x] Sanne rondt testen af'));

      final srt = ExportService.toSrt(detail);
      expect(srt, contains('00:00:00,000 --> 00:00:12,500'));
      expect(srt, contains('Sanne: Alles blijft 100% lokaal & veilig.'));

      final vtt = ExportService.toVtt(detail);
      expect(vtt, startsWith('WEBVTT'));
      expect(vtt, contains('<v Sanne>Alles blijft 100% lokaal & veilig.'));
    });

    test('exports valid PDF bytes', () async {
      final bytes = await ExportService.toPdfBytes(detail);
      expect(bytes.length, greaterThan(500));
      expect(utf8.decode(bytes.sublist(0, 5)), '%PDF-');
    });

    test('exports valid OOXML DOCX archive with escaped XML', () {
      final bytes = ExportService.toDocxBytes(detail);
      final archive = ZipDecoder().decodeBytes(bytes);
      final names = archive.files.map((f) => f.name).toSet();
      expect(names, containsAll(['[Content_Types].xml', '_rels/.rels', 'word/document.xml']));

      final docFile = archive.files.firstWhere((f) => f.name == 'word/document.xml');
      final xml = utf8.decode(docFile.content as List<int>);
      expect(xml, contains('Teamoverleg &amp; Planning'));
      expect(xml, contains('100% lokaal &amp; veilig.'));
    });

    test('exports portable local backup ZIP archive', () {
      final bytes = ExportService.toLocalBackupZipBytes(detail);
      final archive = ZipDecoder().decodeBytes(bytes);
      final names = archive.files.map((f) => f.name).toSet();
      expect(names, containsAll(['recording.json', 'transcript.md']));
    });
  });
}
