import '../models/recording.dart';

/// Keeps speaker names consistent across transcripts, existing summaries, and
/// action items whenever a user renames a speaker.
class SpeakerNameSyncService {
  /// Formats a list of transcript segments into a readable speaker-attributed
  /// transcript string for LLM prompts or exports.
  static String formatTranscript(
    List<TranscriptSegment> segments,
    List<Speaker> speakers, {
    bool includeTimestamps = false,
  }) {
    final byId = {for (final s in speakers) s.id: s};
    final buffer = StringBuffer();

    for (final seg in segments) {
      final speaker = seg.speakerId != null ? byId[seg.speakerId] : null;
      final prefix = StringBuffer();
      if (includeTimestamps) {
        prefix.write('[${formatTimestamp(seg.startMs)}] ');
      }
      if (speaker != null) {
        prefix.write('${speaker.displayName}: ');
      }
      buffer.writeln('$prefix${seg.text.trim()}');
    }
    return buffer.toString().trim();
  }

  /// Replaces occurrences of [oldName] with [newName] inside existing summary
  /// Markdown or action item text using Unicode-safe word boundaries so e.g.
  /// renaming "Spreker 1" to "Sanne" never corrupts "Spreker 10".
  static String replaceSpeakerName(
    String text, {
    required String oldName,
    required String newName,
  }) {
    final trimmedOld = oldName.trim();
    final trimmedNew = newName.trim();
    if (trimmedOld.isEmpty ||
        trimmedNew.isEmpty ||
        trimmedOld == trimmedNew ||
        text.isEmpty) {
      return text;
    }

    final escaped = RegExp.escape(trimmedOld);
    final pattern = RegExp(
      '(?<![\\p{L}\\p{N}_])$escaped(?![\\p{L}\\p{N}_])',
      unicode: true,
    );
    return text.replaceAll(pattern, trimmedNew);
  }

  static String formatTimestamp(int ms) {
    final safeMs = ms < 0 ? 0 : ms;
    final totalSeconds = safeMs ~/ 1000;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final m = minutes.toString().padLeft(2, '0');
    final s = seconds.toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:$m:$s';
    }
    return '$m:$s';
  }

  static String formatSrtTimestamp(int ms) {
    final safeMs = ms < 0 ? 0 : ms;
    final hours = (safeMs ~/ 3600000).toString().padLeft(2, '0');
    final minutes = ((safeMs % 3600000) ~/ 60000).toString().padLeft(2, '0');
    final seconds = ((safeMs % 60000) ~/ 1000).toString().padLeft(2, '0');
    final millis = (safeMs % 1000).toString().padLeft(3, '0');
    return '$hours:$minutes:$seconds,$millis';
  }

  static String formatVttTimestamp(int ms) =>
      formatSrtTimestamp(ms).replaceAll(',', '.');
}
