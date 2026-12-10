import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../domain/models/recording.dart';
import '../../domain/services/speaker_name_sync.dart';
import '../../domain/services/summary_styles.dart';
import '../../ffi/speechie_core_bindings.dart';
import '../audio/desktop_loopback_service.dart';
import '../platform/android_platform_service.dart';
import 'live_transcription_service.dart';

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

class ResolvedLocalModels {
  const ResolvedLocalModels({
    this.whisperModelPath,
    this.diarizerSegmentationPath,
    this.diarizerEmbeddingPath,
    this.llmModelPath,
  });

  final String? whisperModelPath;
  final String? diarizerSegmentationPath;
  final String? diarizerEmbeddingPath;
  final String? llmModelPath;

  static ResolvedLocalModels fromInstalledPaths(
    Map<String, String> installedModelPaths,
  ) {
    String? whisper;
    String? seg;
    String? embed;
    String? llm;

    for (final entry in installedModelPaths.entries) {
      final path = entry.value;
      if (path.isEmpty || !File(path).existsSync()) continue;
      final lowerId = entry.key.toLowerCase();
      final lowerPath = path.toLowerCase();

      if (lowerPath.endsWith('.gguf') || lowerId.contains('qwen') || lowerId.contains('llm')) {
        llm ??= path;
      } else if (lowerPath.endsWith('.onnx')) {
        if (lowerId.contains('seg') || lowerPath.contains('segmentation')) {
          seg ??= path;
        } else {
          embed ??= path;
        }
      } else if (lowerPath.endsWith('.bin') || lowerId.contains('whisper')) {
        whisper ??= path;
      }
    }

    return ResolvedLocalModels(
      whisperModelPath: whisper,
      diarizerSegmentationPath: seg,
      diarizerEmbeddingPath: embed,
      llmModelPath: llm,
    );
  }
}

/// Orchestrates the 100% local pipeline:
/// Platform Decode (if non-WAV) -> Audio Decode -> Whisper ASR -> Optional
/// Sherpa Diarization + Alignment -> Llama.cpp GGUF Summarization (with
/// Map-Reduce chunking for long transcripts).
class LocalAiPipeline {
  LocalAiPipeline(
    this._bridge, {
    this.androidPlatform,
    this.desktopLoopback,
  });

  final SpeechieCoreBridge _bridge;
  final AndroidPlatformService? androidPlatform;
  final DesktopLoopbackService? desktopLoopback;
  final _uuid = const Uuid();

  NativeCoreCapabilities get capabilities => _bridge.getCapabilities();

  /// Converts non-WAV audio/video files (M4A, MP4, MP3, OGG, etc.) to 16 kHz
  /// mono WAV using strictly permissive platform-native decoders (Android
  /// MediaCodec or macOS AVAssetReader) when needed.
  Future<String> _ensureWav16k(String inputPath) async {
    if (inputPath.toLowerCase().endsWith('.wav')) {
      return inputPath;
    }

    final targetPath = p.join(
      Directory.systemTemp.path,
      'speechie_decode_${_uuid.v4()}.wav',
    );

    final android = androidPlatform;
    if (android != null && android.isSupported) {
      final decoded = await android.decodeAudioToWav16k(
        inputPath: inputPath,
        outputPath: targetPath,
      );
      if (decoded != null && File(decoded.path).existsSync()) {
        return decoded.path;
      }
    }

    final desktop = desktopLoopback;
    if (desktop != null && Platform.isMacOS) {
      final decodedPath = await desktop.decodeAudioToWav16k(
        inputPath: inputPath,
        outputPath: targetPath,
      );
      if (decodedPath != null && File(decodedPath).existsSync()) {
        return decodedPath;
      }
    }

    return inputPath;
  }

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
    Map<String, String> installedModelPaths = const {},
    bool useGpu = true,
  }) async {
    final recordingId = _uuid.v4();
    final now = DateTime.now();

    final wavPath = await _ensureWav16k(filePath);
    final models = ResolvedLocalModels.fromInstalledPaths(installedModelPaths);

    var durationMs = fallbackDurationMs;
    var detectedLanguage = languageCode;
    List<AlignedSegmentResult>? nativeSegments;

    // 1. Run real Whisper (+ optional Sherpa-ONNX diarization) in a background
    //    isolate when the native engine and model weights are present.
    if (capabilities.whisperEnabled &&
        models.whisperModelPath != null &&
        wavPath.toLowerCase().endsWith('.wav') &&
        File(wavPath).existsSync()) {
      final whisperModel = models.whisperModelPath!;
      final segModel = diarizationEnabled ? models.diarizerSegmentationPath : null;
      final embedModel = diarizationEnabled ? models.diarizerEmbeddingPath : null;

      final result = await Isolate.run(() {
        final bridge = SpeechieCoreBridge.tryLoad();
        if (!bridge.isAvailable) return null;
        return bridge.transcribeWavFile(
          wavPath: wavPath,
          whisperModelPath: whisperModel,
          useGpu: useGpu,
          diarizerSegmentationModelPath: segModel,
          diarizerEmbeddingModelPath: embedModel,
        );
      });

      if (result != null && result.segments.isNotEmpty) {
        nativeSegments = result.segments;
        if (result.durationMs > 0) durationMs = result.durationMs;
        if (result.detectedLanguage.isNotEmpty &&
            result.detectedLanguage != 'und') {
          detectedLanguage = result.detectedLanguage;
        }
      }
    }

    // 2. Otherwise probe WAV duration via native C++ core when available.
    if (durationMs <= 0 &&
        wavPath.toLowerCase().endsWith('.wav') &&
        File(wavPath).existsSync()) {
      final info = _bridge.decodeWavInfo(wavPath);
      if (info != null && info.durationMs > 0) {
        durationMs = info.durationMs;
      }
    }
    if (durationMs <= 0) {
      durationMs = 15000;
    }

    // 3. Fallback editable segment when Whisper weights aren't installed yet.
    final aligned = nativeSegments ??
        [
          AlignedSegmentResult(
            startMs: 0,
            endMs: durationMs,
            speakerIndex: diarizationEnabled ? 0 : -1,
            text: capabilities.whisperEnabled
                ? 'Audio verwerkt (${p.basename(filePath)}). Download of importeer een Whisper-model in Modellen voor automatische transcriptie.'
                : 'Audio geïmporteerd (${p.basename(filePath)}). Installeer een lokaal Whisper-model in Modellen of bewerk dit segment direct.',
          ),
        ];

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
      title: title.trim().isEmpty
          ? p.basenameWithoutExtension(filePath)
          : title.trim(),
      audioPath: filePath,
      durationMs: durationMs,
      languageCode: detectedLanguage,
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

  /// Transcribes a rolling WAV chunk for optional live transcription during
  /// recording (when enabled in Settings on capable devices).
  Future<List<LiveTranscriptSegment>> transcribeLiveChunk(
    LiveTranscriptionChunk chunk, {
    required Map<String, String> installedModelPaths,
    bool useGpu = true,
  }) async {
    final models = ResolvedLocalModels.fromInstalledPaths(installedModelPaths);
    final whisperModel = models.whisperModelPath;
    if (!capabilities.whisperEnabled || whisperModel == null) {
      return const [];
    }

    final result = await Isolate.run(() {
      final bridge = SpeechieCoreBridge.tryLoad();
      if (!bridge.isAvailable) return null;
      return bridge.transcribeWavFile(
        wavPath: chunk.chunkWavPath,
        whisperModelPath: whisperModel,
        useGpu: useGpu,
      );
    });

    if (result == null || result.segments.isEmpty) {
      return const [];
    }

    return result.segments
        .where((s) => s.text.trim().isNotEmpty)
        .map(
          (s) => LiveTranscriptSegment(
            startMs: chunk.windowStartMs + s.startMs,
            endMs: chunk.windowStartMs + s.endMs,
            text: s.text.trim(),
            isInterim: true,
          ),
        )
        .toList();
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
    Map<String, String> installedModelPaths = const {},
    bool useGpu = true,
  }) async {
    final transcript = SpeakerNameSyncService.formatTranscript(
      detail.segments,
      detail.speakers,
    );

    final chunks = SummaryPromptEngine.chunkTranscript(
      transcript,
      maxCharsPerChunk: maxCharsPerChunk,
    );

    final models = ResolvedLocalModels.fromInstalledPaths(installedModelPaths);
    String? generatedMarkdown;
    String modelLabel =
        'Lokaal extractiemodel (download GGUF voor volledig taalmodel)';

    // Run real llama.cpp GGUF inference in a background isolate when available.
    if (capabilities.llamaEnabled &&
        models.llmModelPath != null &&
        chunks.isNotEmpty) {
      final llmPath = models.llmModelPath!;
      final nGpuLayers = useGpu ? 99 : 0;

      generatedMarkdown = await Isolate.run(() {
        final bridge = SpeechieCoreBridge.tryLoad();
        if (!bridge.isAvailable) return null;

        if (chunks.length == 1) {
          final prompt = SummaryPromptEngine.buildPrompt(
            styleKey: styleKey,
            transcriptText: chunks.first,
            targetLanguage: targetLanguage,
            customPrompt: customPrompt,
          );
          return bridge.generateSummaryText(
            modelPath: llmPath,
            systemPrompt: prompt.systemPrompt,
            userPrompt: prompt.userPrompt,
            nGpuLayers: nGpuLayers,
          );
        }

        // Hierarchical Map-Reduce for long transcripts.
        final partials = <String>[];
        for (var i = 0; i < chunks.length; i++) {
          final mapPrompt = SummaryPromptEngine.buildMapChunkPrompt(
            chunkText: chunks[i],
            chunkIndex: i,
            totalChunks: chunks.length,
            targetLanguage: targetLanguage,
          );
          final part = bridge.generateSummaryText(
            modelPath: llmPath,
            systemPrompt: mapPrompt.systemPrompt,
            userPrompt: mapPrompt.userPrompt,
            nGpuLayers: nGpuLayers,
            maxTokens: 384,
          );
          if (part != null && part.trim().isNotEmpty) {
            partials.add(part.trim());
          }
        }
        if (partials.isEmpty) return null;

        final reducePrompt = SummaryPromptEngine.buildReducePrompt(
          styleKey: styleKey,
          partialSummaries: partials,
          targetLanguage: targetLanguage,
          customPrompt: customPrompt,
        );
        return bridge.generateSummaryText(
          modelPath: llmPath,
          systemPrompt: reducePrompt.systemPrompt,
          userPrompt: reducePrompt.userPrompt,
          nGpuLayers: nGpuLayers,
          maxTokens: 768,
        );
      });

      if (generatedMarkdown != null && generatedMarkdown.trim().isNotEmpty) {
        modelLabel = 'llama.cpp · ${p.basename(llmPath)}';
      }
    }

    final markdown =
        (generatedMarkdown != null && generatedMarkdown.trim().isNotEmpty)
            ? generatedMarkdown.trim()
            : _synthesizeLocally(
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
      modelName: modelLabel,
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
