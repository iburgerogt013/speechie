import '../models/recording.dart';

/// Built-in summarization style identifiers matching the 7 core styles.
enum BuiltInSummaryStyle {
  short('short'),
  keyPoints('key_points'),
  actionItems('action_items'),
  minutes('minutes'),
  plainB1('plain_b1'),
  detailed('detailed'),
  custom('custom');

  const BuiltInSummaryStyle(this.key);
  final String key;

  static BuiltInSummaryStyle? fromKey(String key) {
    for (final value in values) {
      if (value.key == key) return value;
    }
    return null;
  }
}

class SummaryPrompt {
  const SummaryPrompt({
    required this.systemPrompt,
    required this.userPrompt,
  });

  final String systemPrompt;
  final String userPrompt;
}

/// Builds deterministic multilingual prompts for all 7 built-in styles + custom
/// user styles, and handles map-reduce chunking when transcripts exceed the
/// context window of small on-device LLMs.
class SummaryPromptEngine {
  static const Map<String, String> supportedOutputLanguages = {
    'auto': 'Auto',
    'nl': 'Nederlands',
    'en': 'English',
    'de': 'Deutsch',
    'fr': 'Français',
    'es': 'Español',
  };

  static String _languageDirective(String targetLanguage) {
    if (targetLanguage == 'auto' || targetLanguage.trim().isEmpty) {
      return 'Write your entire response in the SAME language as the transcript.';
    }
    final label = supportedOutputLanguages[targetLanguage] ?? targetLanguage;
    return 'Write your entire response in $label.';
  }

  static String _styleInstruction(String styleKey, {String? customPrompt}) {
    switch (styleKey) {
      case 'short':
        return 'Summarize the essence of the conversation in 2 to 3 concise, clear sentences. '
            'Preserve exact speaker names when referencing who said or decided something.';
      case 'key_points':
        return 'Extract the most important points as a concise bulleted list (- item). '
            'Preserve speaker names where relevant. Avoid filler.';
      case 'action_items':
        return 'Extract all concrete tasks, agreements, follow-ups, and deadlines as a Markdown checklist:\n'
            '- [ ] Task description (Owner: <name if known>, Deadline: <date/time if known>)\n'
            'Only include real commitments or next steps mentioned in the text.';
      case 'minutes':
        return 'Write structured meeting minutes with clear Markdown headings:\n'
            '## Topics Discussed\n'
            '## Decisions Made\n'
            '## Action Items\n'
            'Keep speaker attribution accurate and factual.';
      case 'plain_b1':
        return 'Explain the content in plain, accessible language at CEFR B1 level. '
            'Use short sentences, everyday words, clear structure, and avoid unnecessary jargon.';
      case 'detailed':
        return 'Write a comprehensive summary organized by topic with Markdown subheadings. '
            'Include important arguments, context, nuances, figures, and speaker positions.';
      case 'custom':
      default:
        final prompt = customPrompt?.trim();
        if (prompt != null && prompt.isNotEmpty) {
          return prompt;
        }
        return 'Summarize the transcript clearly and accurately, preserving speaker names.';
    }
  }

  static SummaryPrompt buildPrompt({
    required String styleKey,
    required String transcriptText,
    String targetLanguage = 'auto',
    String? customPrompt,
  }) {
    final system = [
      'You are Speechie, a private, strictly factual on-device assistant.',
      'Never invent facts, names, dates, or decisions not grounded in the transcript.',
      'Always keep exact speaker names as provided in the transcript.',
      _languageDirective(targetLanguage),
    ].join(' ');

    final instruction = _styleInstruction(styleKey, customPrompt: customPrompt);
    final user = '$instruction\n\n---\nTRANSCRIPT:\n$transcriptText';
    return SummaryPrompt(systemPrompt: system, userPrompt: user);
  }

  static SummaryPrompt buildMapChunkPrompt({
    required String chunkText,
    required int chunkIndex,
    required int totalChunks,
    String targetLanguage = 'auto',
  }) {
    final system = [
      'You are Speechie summarizing part ${chunkIndex + 1} of $totalChunks of a longer transcript.',
      'Preserve all speaker names, key facts, decisions, tasks, and deadlines without fabricating details.',
      _languageDirective(targetLanguage),
    ].join(' ');

    return SummaryPrompt(
      systemPrompt: system,
      userPrompt:
          'Summarize this section concisely in structured bullet points keeping speaker attribution:\n\n$chunkText',
    );
  }

  static SummaryPrompt buildReducePrompt({
    required String styleKey,
    required List<String> partialSummaries,
    String targetLanguage = 'auto',
    String? customPrompt,
  }) {
    final combined = StringBuffer();
    for (var i = 0; i < partialSummaries.length; i++) {
      combined.writeln('### Part ${i + 1}');
      combined.writeln(partialSummaries[i]);
      combined.writeln();
    }
    return buildPrompt(
      styleKey: styleKey,
      transcriptText: combined.toString().trim(),
      targetLanguage: targetLanguage,
      customPrompt: customPrompt,
    );
  }

  /// Splits long transcripts on turn/paragraph boundaries so each chunk fits
  /// safely inside a small local LLM's context window (approx. 4 chars/token).
  static List<String> chunkTranscript(
    String transcriptText, {
    int maxCharsPerChunk = 8000,
    int overlapChars = 400,
  }) {
    final normalized = transcriptText.trim();
    if (normalized.isEmpty) return const [];
    if (normalized.length <= maxCharsPerChunk) return [normalized];

    final lines = normalized.split('\n');
    final chunks = <String>[];
    final current = StringBuffer();

    for (final line in lines) {
      if (current.isNotEmpty &&
          current.length + line.length + 1 > maxCharsPerChunk) {
        final chunkStr = current.toString().trim();
        chunks.add(chunkStr);
        current.clear();

        if (overlapChars > 0 && chunkStr.length > overlapChars) {
          final tail = chunkStr.substring(chunkStr.length - overlapChars);
          final firstBreak = tail.indexOf('\n');
          final cleanTail =
              firstBreak >= 0 ? tail.substring(firstBreak + 1) : tail;
          if (cleanTail.trim().isNotEmpty) {
            current.writeln(cleanTail.trim());
          }
        }
      }
      current.writeln(line);
    }

    if (current.toString().trim().isNotEmpty) {
      chunks.add(current.toString().trim());
    }
    return chunks;
  }

  /// Parses Markdown checklist lines (`- [ ] ...` / `- [x] ...`) into
  /// interactive [ActionItem] records for the Actiepunten style.
  static List<ActionItem> extractActionItems({
    required String summaryId,
    required String markdown,
    required String Function() idGenerator,
  }) {
    final items = <ActionItem>[];
    final checkboxRegex = RegExp(r'^\s*[-*]\s+\[([ xX])\]\s+(.+)$');
    final bulletRegex = RegExp(r'^\s*[-*]\s+(.+)$');
    final lines = markdown.split('\n');

    var order = 0;
    for (final line in lines) {
      final cbMatch = checkboxRegex.firstMatch(line);
      if (cbMatch != null) {
        final completed = cbMatch.group(1)!.toLowerCase() == 'x';
        final rawText = cbMatch.group(2)!.trim();
        items.add(
          ActionItem(
            id: idGenerator(),
            summaryId: summaryId,
            text: rawText,
            isCompleted: completed,
            sortOrder: order++,
          ),
        );
      }
    }

    // Fallback if the local LLM emitted plain bullets instead of `- [ ]`.
    if (items.isEmpty) {
      for (final line in lines) {
        final bMatch = bulletRegex.firstMatch(line);
        if (bMatch != null) {
          final rawText = bMatch.group(1)!.trim();
          if (rawText.isNotEmpty) {
            items.add(
              ActionItem(
                id: idGenerator(),
                summaryId: summaryId,
                text: rawText,
                sortOrder: order++,
              ),
            );
          }
        }
      }
    }
    return items;
  }
}
