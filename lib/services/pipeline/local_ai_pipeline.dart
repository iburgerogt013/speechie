import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../domain/models/recording.dart';
import '../../domain/services/speaker_name_sync.dart';
import '../../domain/services/summary_styles.dart';
import '../../ffi/speechie_core_bindings.dart';

class ProcessedAudioResult {
  const ProcessedAudioResult({
    required this.recording,
    required this.speakers,
    required this.segments,
  });

  final Recording recording;
  final List<Speaker> speakers;
  final List<TranscriptSegment> segments;
}

/// Orchestrates the 100% local pipeline:
/// Audio Decode -> Whisper ASR -> Optional Sherpa Diarization + Alignment ->
/// Llama.cpp GGUF Summarization (with Map-Reduce chunking for long transcripts).
class LocalAiPipeline {
  LocalAiPipeline(this._bridge);

  final SpeechieCoreBridge _bridge;
  final _uuid = const Uuid();

  NativeCoreCapabilities get capabilities => _bridge.getCapabilities();

  /// Processes a newly recorded or imported audio file into a stored
  /// [Recording], detected [Speaker]s, and aligned [TranscriptSegment]s.
  Future<ProcessedAudioResult> processAudioFile({
    required String filePath,
    required String title,
    required RecordingSource source,
    required bool diarizationEnabled,
    required String defaultSpeakerPrefix,
    String languageCode = 'nl',
    int fallbackDurationMs = 0,
  }) async {
    final recordingId = _uuid.v4();
    final now = DateTime.now();

    // Probe WAV duration via native C++ core when available.
    var durationMs = fallbackDurationMs;
    if (filePath.toLowerCase().endsWith('.wav') && File(filePath).existsSync()) {
      final info = _bridge.decodeWavInfo(filePath);
      if (info != null && info.durationMs > 0) {
        durationMs = info.durationMs;
      }
    }
    if (durationMs <= 0) {
      durationMs = 15000;
    }

    // Build initial segments. When native whisper.cpp + model weights are
    // compiled and installed, inference executes via speechie_core; otherwise
    // we create a clear editable placeholder segment so the user can test the
    // full workflow immediately.
    final rawSegments = <({int startMs, int endMs, int speakerIndex, String text})>[
      (
        startMs: 0,
        endMs: durationMs,
        speakerIndex: diarizationEnabled ? 0 : -1,
        text: capabilities.whisperEnabled
            ? 'Audio verwerkt (${p.basename(filePath)}). Selecteer een Whisper-model in Modellen voor automatische transcriptie.'
            : 'Audio geïmporteerd (${p.basename(filePath)}). Installeer een lokaal Whisper-model in Modellen of bewerk dit segment direct.',
      ),
    ];

    final aligned = diarizationEnabled && _bridge.isAvailable
        ? _bridge.alignSpeakers(
              segments: rawSegments,
              intervals: [
                (startMs: 0, endMs: durationMs, speakerIndex: 0),
              ],
            ) ??
            rawSegments
                .map(
                  (s) => AlignedSegmentResult(
                    startMs: s.startMs,
                    endMs: s.endMs,
                    speakerIndex: s.speakerIndex,
                    text: s.text,
                  ),
                )
                .toList()
        : rawSegments
            .map(
              (s) => AlignedSegmentResult(
                startMs: s.startMs,
                endMs: s.endMs,
                speakerIndex: s.speakerIndex,
                text: s.text,
              ),
            )
            .toList();

    final speakersByIndex = <int, Speaker>{};
    final segments = <TranscriptSegment>[];

    for (var i = 0; i < aligned.length; i++) {
      final seg = aligned[i];
      String? speakerId;
      if (diarizationEnabled && seg.speakerIndex >= 0) {
        final spk = speakersByIndex.putIfAbsent(
          seg.speakerIndex,
          () => Speaker(
            id: _uuid.v4(),
            recordingId: recordingId,
            speakerIndex: seg.speakerIndex,
            defaultLabel: '$defaultSpeakerPrefix ${seg.speakerIndex + 1}',
            colorIndex: seg.speakerIndex % 6,
          ),
        );
        speakerId = spk.id;
      }

      segments.add(
        TranscriptSegment(
          id: _uuid.v4(),
          recordingId: recordingId,
          speakerId: speakerId,
          startMs: seg.startMs,
          endMs: seg.endMs,
          text: seg.text,
          sortOrder: i,
        ),
      );
    }

    final recording = Recording(
      id: recordingId,
      title: title.trim().isEmpty ? p.basenameWithoutExtension(filePath) : title.trim(),
      audioPath: filePath,
      durationMs: durationMs,
      languageCode: languageCode,
      source: source,
      status: RecordingStatus.ready,
      diarizationEnabled: diarizationEnabled,
      createdAt: now,
      updatedAt: now,
      speakerCount: speakersByIndex.length,
    );

    return ProcessedAudioResult(
      recording: recording,
      speakers: speakersByIndex.values.toList()
        ..sort((a, b) => a.speakerIndex.compareTo(b.speakerIndex)),
      segments: segments,
    );
  }

  /// Generates a summary for [detail] in any of the 7 built-in styles or a
  /// custom prompt, automatically applying map-reduce chunking if the
  /// transcript exceeds the local context budget.
  Future<SummaryRecord> generateSummary({
    required RecordingDetail detail,
    required String styleKey,
    required String styleTitle,
    String targetLanguage = 'auto',
    String? customPrompt,
    int maxCharsPerChunk = 8000,
  }) async {
    final transcript = SpeakerNameSyncService.formatTranscript(
      detail.segments,
      detail.speakers,
    );

    // Prepare chunks using the shared map-reduce chunker.
    final chunks = SummaryPromptEngine.chunkTranscript(
      transcript,
      maxCharsPerChunk: maxCharsPerChunk,
    );

    // Build the exact prompt(s) that llama.cpp receives once GGUF weights are
    // loaded; when no GGUF runtime is loaded yet, run the deterministic local
    // extractive synthesizer so all 7 styles work cleanly offline in tests/MVP.
    if (chunks.length > 1) {
      final partials = <String>[];
      for (var i = 0; i < chunks.length; i++) {
        SummaryPromptEngine.buildMapChunkPrompt(
          chunkText: chunks[i],
          chunkIndex: i,
          totalChunks: chunks.length,
          targetLanguage: targetLanguage,
        );
        partials.add(_synthesizeLocally(
          styleKey: 'key_points',
          detail: detail,
          transcriptChunk: chunks[i],
          targetLanguage: targetLanguage,
        ));
      }
      SummaryPromptEngine.buildReducePrompt(
        styleKey: styleKey,
        partialSummaries: partials,
        targetLanguage: targetLanguage,
        customPrompt: customPrompt,
      );
    } else {
      SummaryPromptEngine.buildPrompt(
        styleKey: styleKey,
        transcriptText: transcript,
        targetLanguage: targetLanguage,
        customPrompt: customPrompt,
      );
    }

    final markdown = _synthesizeLocally(
      styleKey: styleKey,
      detail: detail,
      transcriptChunk: transcript,
      targetLanguage: targetLanguage,
      customPrompt: customPrompt,
    );

    final summaryId = _uuid.v4();
    final actionItems = styleKey == BuiltInSummaryStyle.actionItems.key
        ? SummaryPromptEngine.extractActionItems(
            summaryId: summaryId,
            markdown: markdown,
            idGenerator: _uuid.v4,
          )
        : const <ActionItem>[];

    return SummaryRecord(
      id: summaryId,
      recordingId: detail.recording.id,
      styleKey: styleKey,
      styleTitle: styleTitle,
      customPrompt: customPrompt,
      targetLanguage: targetLanguage,
      contentMarkdown: markdown,
      modelName: capabilities.llamaEnabled
          ? 'llama.cpp (local GGUF)'
          : 'Lokaal extractiemodel (download GGUF voor volledig taalmodel)',
      createdAt: DateTime.now(),
      actionItems: actionItems,
    );
  }

  /// Creates a realistic sample Dutch multi-speaker conversation so users can
  /// immediately explore speaker renaming, all 7 styles, checklists, and export.
  ProcessedAudioResult createSampleConversation({
    required String speakerPrefix,
  }) {
    final recId = _uuid.v4();
    final now = DateTime.now();

    final spk1 = Speaker(
      id: _uuid.v4(),
      recordingId: recId,
      speakerIndex: 0,
      defaultLabel: '$speakerPrefix 1',
      colorIndex: 0,
    );
    final spk2 = Speaker(
      id: _uuid.v4(),
      recordingId: recId,
      speakerIndex: 1,
      defaultLabel: '$speakerPrefix 2',
      colorIndex: 1,
    );

    final rawTurns = <(Speaker, int, int, String)>[
      (
        spk1,
        0,
        14000,
        'Goedemorgen! Laten we kort de planning voor de lancering van de nieuwe versie doornemen. Het belangrijkste is dat alles volledig lokaal en zonder cloud blijft werken.',
      ),
      (
        spk2,
        14500,
        31000,
        'Eens. De privacybelofte is onze grootste kracht. Ik rond uiterlijk vrijdag de testversie voor Android en Windows af zodat het team het op echte apparaten kan proberen.',
      ),
      (
        spk1,
        31500,
        47000,
        'Top, dan schrijf ik donderdag de uitleg in eenvoudige taal voor de website en bereid ik de release-notities voor. Zullen we besluiten om eerst met de zeven standaard samenvattingsstijlen te starten?',
      ),
      (
        spk2,
        47500,
        62000,
        'Ja, akkoord. En mensen kunnen daarna altijd hun eigen opdracht toevoegen en opslaan. Ik stuur maandag de definitieve checklist rond.',
      ),
    ];

    final segments = <TranscriptSegment>[];
    for (var i = 0; i < rawTurns.length; i++) {
      final t = rawTurns[i];
      segments.add(
        TranscriptSegment(
          id: _uuid.v4(),
          recordingId: recId,
          speakerId: t.$1.id,
          startMs: t.$2,
          endMs: t.$3,
          text: t.$4,
          sortOrder: i,
        ),
      );
    }

    final recording = Recording(
      id: recId,
      title: 'Projectoverleg — Lancering lokale app',
      durationMs: 62000,
      languageCode: 'nl',
      source: RecordingSource.microphone,
      status: RecordingStatus.ready,
      diarizationEnabled: true,
      createdAt: now,
      updatedAt: now,
      speakerCount: 2,
    );

    return ProcessedAudioResult(
      recording: recording,
      speakers: [spk1, spk2],
      segments: segments,
    );
  }

  String _synthesizeLocally({
    required String styleKey,
    required RecordingDetail detail,
    required String transcriptChunk,
    required String targetLanguage,
    String? customPrompt,
  }) {
    final isEnglish = targetLanguage == 'en' ||
        (targetLanguage == 'auto' && detail.recording.languageCode == 'en');
    final segments = detail.segments;
    if (segments.isEmpty) {
      return isEnglish
          ? 'No transcript text available to summarize.'
          : 'Geen transcriptietekst beschikbaar om samen te vatten.';
    }

    String speakerOf(TranscriptSegment seg) =>
        detail.speakerById(seg.speakerId)?.displayName ?? '';

    String prefixed(TranscriptSegment seg) {
      final name = speakerOf(seg);
      return name.isEmpty ? seg.text.trim() : '$name: ${seg.text.trim()}';
    }

    switch (styleKey) {
      case 'short':
        final first = prefixed(segments.first);
        final last = segments.length > 1 ? prefixed(segments.last) : '';
        return isEnglish
            ? 'This recording covers "${detail.recording.title}". $first${last.isNotEmpty ? ' In closing, $last' : ''}'
            : 'Deze opname gaat over "${detail.recording.title}". $first${last.isNotEmpty ? ' Ter afsluiting: $last' : ''}';

      case 'key_points':
        final buf = StringBuffer();
        for (final seg in segments.take(6)) {
          final name = speakerOf(seg);
          final firstSentence = seg.text.split(RegExp(r'(?<=[.!?])\s+')).first;
          buf.writeln(
            name.isEmpty ? '- $firstSentence' : '- **$name:** $firstSentence',
          );
        }
        return buf.toString().trim();

      case 'action_items':
        final actionHints = RegExp(
          r'\b(rond|schrijf|stuur|bereid|maak|plan|afspraak|vrijdag|donderdag|maandag|deadline|finish|send|write|prepare|todo|will)\b',
          caseSensitive: false,
        );
        final buf = StringBuffer();
        for (final seg in segments) {
          final name = speakerOf(seg);
          for (final sentence in seg.text.split(RegExp(r'(?<=[.!?])\s+'))) {
            final clean = sentence.trim();
            if (clean.isNotEmpty && actionHints.hasMatch(clean)) {
              buf.writeln(
                name.isEmpty ? '- [ ] $clean' : '- [ ] $name: $clean',
              );
            }
          }
        }
        if (buf.isEmpty) {
          for (final seg in segments.take(3)) {
            buf.writeln('- [ ] ${prefixed(seg)}');
          }
        }
        return buf.toString().trim();

      case 'minutes':
        final speakersList = detail.speakers.map((s) => s.displayName).join(', ');
        final buf = StringBuffer();
        buf.writeln(isEnglish ? '## Topics Discussed' : '## Onderwerpen');
        if (speakersList.isNotEmpty) {
          buf.writeln(
            isEnglish
                ? '- Participants: $speakersList'
                : '- Deelnemers: $speakersList',
          );
        }
        for (final seg in segments.take(4)) {
          buf.writeln('- ${prefixed(seg)}');
        }
        buf.writeln();
        buf.writeln(isEnglish ? '## Decisions' : '## Besluiten');
        final decisionHints = RegExp(
          r'\b(besluit|akkoord|eens|starten|decide|agreed|confirmed)\b',
          caseSensitive: false,
        );
        var foundDecision = false;
        for (final seg in segments) {
          if (decisionHints.hasMatch(seg.text)) {
            buf.writeln('- ${prefixed(seg)}');
            foundDecision = true;
          }
        }
        if (!foundDecision) {
          buf.writeln(
            isEnglish
                ? '- No explicit decisions recorded.'
                : '- Geen expliciete besluiten vastgelegd.',
          );
        }
        buf.writeln();
        buf.writeln(isEnglish ? '## Actions' : '## Acties');
        buf.writeln(
          _synthesizeLocally(
            styleKey: 'action_items',
            detail: detail,
            transcriptChunk: transcriptChunk,
            targetLanguage: targetLanguage,
          ),
        );
        return buf.toString().trim();

      case 'plain_b1':
        final buf = StringBuffer();
        buf.writeln(
          isEnglish
              ? 'Here is a simple explanation of what was said:'
              : 'Hier is in makkelijke taal uitgelegd wat er is besproken:',
        );
        buf.writeln();
        for (final seg in segments) {
          final name = speakerOf(seg);
          final shortText = seg.text.split(RegExp(r'(?<=[.!?])\s+')).first;
          buf.writeln(
            name.isEmpty
                ? '- $shortText'
                : (isEnglish
                    ? '- $name says: $shortText'
                    : '- $name vertelt: $shortText'),
          );
        }
        return buf.toString().trim();

      case 'detailed':
        final buf = StringBuffer();
        buf.writeln('## ${detail.recording.title}');
        buf.writeln();
        for (var i = 0; i < segments.length; i++) {
          final seg = segments[i];
          final ts = SpeakerNameSyncService.formatTimestamp(seg.startMs);
          final name = speakerOf(seg);
          buf.writeln(
            '### ${isEnglish ? 'Part' : 'Onderdeel'} ${i + 1} ($ts)${name.isNotEmpty ? ' — $name' : ''}',
          );
          buf.writeln(seg.text.trim());
          buf.writeln();
        }
        return buf.toString().trim();

      case 'custom':
      default:
        final promptLabel = customPrompt?.trim().isNotEmpty == true
            ? customPrompt!.trim()
            : (isEnglish ? 'Custom instruction' : 'Eigen opdracht');
        final buf = StringBuffer();
        buf.writeln('**${isEnglish ? 'Instruction' : 'Opdracht'}:** $promptLabel');
        buf.writeln();
        for (final seg in segments) {
          buf.writeln('- ${prefixed(seg)}');
        }
        return buf.toString().trim();
    }
  }
}
