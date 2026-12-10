import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../domain/models/recording.dart';
import '../../domain/services/speaker_name_sync.dart';

enum ExportFormat {
  markdown('md'),
  plainText('txt'),
  pdf('pdf'),
  docx('docx'),
  srt('srt'),
  vtt('vtt'),
  backupZip('speechie-backup.zip');

  const ExportFormat(this.extension);
  final String extension;
}

/// Pure-Dart, MIT-compatible export engine for Markdown, Plain Text, PDF,
/// valid OOXML Word (.docx), Subtitles (.srt / .vtt), and local backup archives.
class ExportService {
  static String toMarkdown(RecordingDetail detail) {
    final buf = StringBuffer();
    final rec = detail.recording;
    buf.writeln('# ${rec.title}');
    buf.writeln();
    buf.writeln(
      '- **Datum:** ${rec.createdAt.toLocal().toIso8601String().substring(0, 16).replaceAll('T', ' ')}',
    );
    buf.writeln(
      '- **Duur:** ${SpeakerNameSyncService.formatTimestamp(rec.durationMs)}',
    );
    buf.writeln('- **Taal:** ${rec.languageCode.toUpperCase()}');
    if (detail.speakers.isNotEmpty) {
      buf.writeln(
        '- **Sprekers:** ${detail.speakers.map((s) => s.displayName).join(', ')}',
      );
    }
    buf.writeln();

    if (detail.summaries.isNotEmpty) {
      buf.writeln('## Samenvattingen');
      buf.writeln();
      for (final sum in detail.summaries) {
        buf.writeln('### ${sum.styleTitle}');
        buf.writeln();
        if (sum.actionItems.isNotEmpty) {
          for (final item in sum.actionItems) {
            final check = item.isCompleted ? 'x' : ' ';
            buf.writeln('- [$check] ${item.text}');
          }
        } else {
          buf.writeln(sum.contentMarkdown.trim());
        }
        buf.writeln();
      }
    }

    if (detail.segments.isNotEmpty) {
      buf.writeln('## Transcriptie');
      buf.writeln();
      buf.writeln(
        SpeakerNameSyncService.formatTranscript(
          detail.segments,
          detail.speakers,
          includeTimestamps: true,
        ),
      );
      buf.writeln();
    }
    return buf.toString();
  }

  static String toPlainText(RecordingDetail detail) {
    final buf = StringBuffer();
    buf.writeln(detail.recording.title);
    buf.writeln('=' * detail.recording.title.length.clamp(8, 60));
    buf.writeln();

    for (final sum in detail.summaries) {
      buf.writeln(sum.styleTitle.toUpperCase());
      buf.writeln('-' * sum.styleTitle.length.clamp(6, 40));
      if (sum.actionItems.isNotEmpty) {
        for (final item in sum.actionItems) {
          buf.writeln('[${item.isCompleted ? 'x' : ' '}] ${item.text}');
        }
      } else {
        buf.writeln(
          sum.contentMarkdown
              .replaceAll(RegExp(r'^#{1,6}\s*', multiLine: true), '')
              .replaceAll('**', '')
              .trim(),
        );
      }
      buf.writeln();
    }

    if (detail.segments.isNotEmpty) {
      buf.writeln('TRANSCRIPTIE');
      buf.writeln('------------');
      buf.writeln(
        SpeakerNameSyncService.formatTranscript(
          detail.segments,
          detail.speakers,
          includeTimestamps: true,
        ),
      );
    }
    return buf.toString().trimRight();
  }

  static String toSrt(RecordingDetail detail) {
    final buf = StringBuffer();
    for (var i = 0; i < detail.segments.length; i++) {
      final seg = detail.segments[i];
      final spk = detail.speakerById(seg.speakerId);
      final start = SpeakerNameSyncService.formatSrtTimestamp(seg.startMs);
      final end = SpeakerNameSyncService.formatSrtTimestamp(seg.endMs);
      buf.writeln('${i + 1}');
      buf.writeln('$start --> $end');
      if (spk != null) {
        buf.writeln('${spk.displayName}: ${seg.text.trim()}');
      } else {
        buf.writeln(seg.text.trim());
      }
      buf.writeln();
    }
    return buf.toString();
  }

  static String toVtt(RecordingDetail detail) {
    final buf = StringBuffer();
    buf.writeln('WEBVTT');
    buf.writeln();
    for (final seg in detail.segments) {
      final spk = detail.speakerById(seg.speakerId);
      final start = SpeakerNameSyncService.formatVttTimestamp(seg.startMs);
      final end = SpeakerNameSyncService.formatVttTimestamp(seg.endMs);
      buf.writeln('$start --> $end');
      if (spk != null) {
        buf.writeln('<v ${spk.displayName}>${seg.text.trim()}');
      } else {
        buf.writeln(seg.text.trim());
      }
      buf.writeln();
    }
    return buf.toString();
  }

  static Future<Uint8List> toPdfBytes(RecordingDetail detail) async {
    final doc = pw.Document(
      title: detail.recording.title,
      author: 'Speechie (Local)',
    );

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(40),
        build: (context) => [
          pw.Text(
            detail.recording.title,
            style: pw.TextStyle(
              fontSize: 22,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.grey900,
            ),
          ),
          pw.SizedBox(height: 6),
          pw.Text(
            'Speechie · ${SpeakerNameSyncService.formatTimestamp(detail.recording.durationMs)}'
            '${detail.speakers.isNotEmpty ? ' · ${detail.speakers.map((s) => s.displayName).join(', ')}' : ''}',
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
          ),
          pw.Divider(color: PdfColors.grey300, height: 24),
          for (final sum in detail.summaries) ...[
            pw.Text(
              sum.styleTitle,
              style: pw.TextStyle(
                fontSize: 14,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.brown800,
              ),
            ),
            pw.SizedBox(height: 6),
            if (sum.actionItems.isNotEmpty)
              ...sum.actionItems.map(
                (item) => pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 4),
                  child: pw.Text(
                    '${item.isCompleted ? '[x]' : '[ ]'} ${item.text}',
                    style: const pw.TextStyle(fontSize: 11, lineSpacing: 3),
                  ),
                ),
              )
            else
              pw.Text(
                sum.contentMarkdown.replaceAll('**', ''),
                style: const pw.TextStyle(fontSize: 11, lineSpacing: 3),
              ),
            pw.SizedBox(height: 16),
          ],
          if (detail.segments.isNotEmpty) ...[
            pw.Text(
              'Transcriptie',
              style: pw.TextStyle(
                fontSize: 14,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.grey900,
              ),
            ),
            pw.SizedBox(height: 8),
            ...detail.segments.map((seg) {
              final spk = detail.speakerById(seg.speakerId);
              final ts = SpeakerNameSyncService.formatTimestamp(seg.startMs);
              return pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 8),
                child: pw.RichText(
                  text: pw.TextSpan(
                    style: const pw.TextStyle(fontSize: 10.5, lineSpacing: 2.5),
                    children: [
                      pw.TextSpan(
                        text: '[$ts] ',
                        style: const pw.TextStyle(color: PdfColors.grey600),
                      ),
                      if (spk != null)
                        pw.TextSpan(
                          text: '${spk.displayName}: ',
                          style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                        ),
                      pw.TextSpan(text: seg.text),
                    ],
                  ),
                ),
              );
            }),
          ],
        ],
      ),
    );

    return doc.save();
  }

  /// Generates a standards-compliant OOXML Word (.docx) document using pure
  /// Dart + MIT `archive` package.
  static Uint8List toDocxBytes(RecordingDetail detail) {
    final archive = Archive();

    const contentTypes = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
</Types>''';

    const rootRels = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>''';

    final body = StringBuffer();
    body.writeln(_docxParagraph(detail.recording.title, bold: true, sizeHalfPt: 36));
    body.writeln(
      _docxParagraph(
        'Duur: ${SpeakerNameSyncService.formatTimestamp(detail.recording.durationMs)} · Taal: ${detail.recording.languageCode.toUpperCase()}',
        sizeHalfPt: 20,
      ),
    );

    for (final sum in detail.summaries) {
      body.writeln(_docxParagraph(sum.styleTitle, bold: true, sizeHalfPt: 28));
      if (sum.actionItems.isNotEmpty) {
        for (final item in sum.actionItems) {
          final prefix = item.isCompleted ? '[x] ' : '[ ] ';
          body.writeln(_docxParagraph('$prefix${item.text}'));
        }
      } else {
        for (final line in sum.contentMarkdown.split('\n')) {
          if (line.trim().isNotEmpty) {
            body.writeln(
              _docxParagraph(
                line.replaceAll(RegExp(r'^#{1,6}\s*'), '').replaceAll('**', ''),
              ),
            );
          }
        }
      }
    }

    if (detail.segments.isNotEmpty) {
      body.writeln(_docxParagraph('Transcriptie', bold: true, sizeHalfPt: 28));
      for (final seg in detail.segments) {
        final spk = detail.speakerById(seg.speakerId);
        final ts = SpeakerNameSyncService.formatTimestamp(seg.startMs);
        final line = spk != null
            ? '[$ts] ${spk.displayName}: ${seg.text}'
            : '[$ts] ${seg.text}';
        body.writeln(_docxParagraph(line));
      }
    }

    final documentXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:body>
    $body
    <w:sectPr/>
  </w:body>
</w:document>''';

    void addTextFile(String path, String content) {
      final bytes = utf8.encode(content);
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
    }

    addTextFile('[Content_Types].xml', contentTypes);
    addTextFile('_rels/.rels', rootRels);
    addTextFile('word/document.xml', documentXml);

    final encoded = ZipEncoder().encode(archive);
    return Uint8List.fromList(encoded);
  }

  /// Creates a portable local `.speechie-backup.zip` archive containing full
  /// structured JSON metadata, transcripts, speakers, summaries, and Markdown.
  static Uint8List toLocalBackupZipBytes(RecordingDetail detail) {
    final archive = Archive();
    final payload = {
      'schema_version': 1,
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'recording': {
        'id': detail.recording.id,
        'title': detail.recording.title,
        'duration_ms': detail.recording.durationMs,
        'language_code': detail.recording.languageCode,
        'created_at': detail.recording.createdAt.toUtc().toIso8601String(),
      },
      'speakers': detail.speakers
          .map(
            (s) => {
              'id': s.id,
              'index': s.speakerIndex,
              'default_label': s.defaultLabel,
              'custom_name': s.customName,
            },
          )
          .toList(),
      'segments': detail.segments
          .map(
            (seg) => {
              'id': seg.id,
              'speaker_id': seg.speakerId,
              'start_ms': seg.startMs,
              'end_ms': seg.endMs,
              'text': seg.text,
            },
          )
          .toList(),
      'summaries': detail.summaries
          .map(
            (sum) => {
              'id': sum.id,
              'style_key': sum.styleKey,
              'style_title': sum.styleTitle,
              'target_language': sum.targetLanguage,
              'content_markdown': sum.contentMarkdown,
              'action_items': sum.actionItems
                  .map(
                    (a) => {
                      'text': a.text,
                      'is_completed': a.isCompleted,
                    },
                  )
                  .toList(),
            },
          )
          .toList(),
    };

    final jsonBytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(payload),
    );
    archive.addFile(ArchiveFile('recording.json', jsonBytes.length, jsonBytes));

    final mdBytes = utf8.encode(toMarkdown(detail));
    archive.addFile(ArchiveFile('transcript.md', mdBytes.length, mdBytes));

    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  static Future<Uint8List> toBytes({
    required RecordingDetail detail,
    required ExportFormat format,
  }) async {
    switch (format) {
      case ExportFormat.markdown:
        return Uint8List.fromList(utf8.encode(toMarkdown(detail)));
      case ExportFormat.plainText:
        return Uint8List.fromList(utf8.encode(toPlainText(detail)));
      case ExportFormat.srt:
        return Uint8List.fromList(utf8.encode(toSrt(detail)));
      case ExportFormat.vtt:
        return Uint8List.fromList(utf8.encode(toVtt(detail)));
      case ExportFormat.pdf:
        return toPdfBytes(detail);
      case ExportFormat.docx:
        return toDocxBytes(detail);
      case ExportFormat.backupZip:
        return toLocalBackupZipBytes(detail);
    }
  }

  static Future<File> writeExportToFile({
    required RecordingDetail detail,
    required ExportFormat format,
    required String targetPath,
  }) async {
    final file = File(targetPath);
    switch (format) {
      case ExportFormat.markdown:
        await file.writeAsString(toMarkdown(detail));
      case ExportFormat.plainText:
        await file.writeAsString(toPlainText(detail));
      case ExportFormat.srt:
        await file.writeAsString(toSrt(detail));
      case ExportFormat.vtt:
        await file.writeAsString(toVtt(detail));
      case ExportFormat.pdf:
        await file.writeAsBytes(await toPdfBytes(detail));
      case ExportFormat.docx:
        await file.writeAsBytes(toDocxBytes(detail));
      case ExportFormat.backupZip:
        await file.writeAsBytes(toLocalBackupZipBytes(detail));
    }
    return file;
  }

  static String _docxParagraph(
    String text, {
    bool bold = false,
    int sizeHalfPt = 22,
  }) {
    final escaped = _escapeXml(text);
    final boldXml = bold ? '<w:b/>' : '';
    return '<w:p><w:r><w:rPr>$boldXml<w:sz w:val="$sizeHalfPt"/></w:rPr>'
        '<w:t xml:space="preserve">$escaped</w:t></w:r></w:p>';
  }

  static String _escapeXml(String input) {
    return input
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }
}
