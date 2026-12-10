import 'package:flutter/foundation.dart';

enum RecordingSource {
  microphone,
  importedFile,
  desktopSystemAudio,
}

enum RecordingStatus {
  recording,
  processing,
  ready,
  error,
}

enum ModelKind {
  whisperAsr,
  diarizationSegmentation,
  diarizationEmbedding,
  llmSummarizer,
}

enum ModelProfileTier {
  light,
  balanced,
  highQuality,
}

@immutable
class Folder {
  const Folder({
    required this.id,
    required this.name,
    required this.createdAt,
  });

  final String id;
  final String name;
  final DateTime createdAt;

  Folder copyWith({String? name}) => Folder(
        id: id,
        name: name ?? this.name,
        createdAt: createdAt,
      );
}

@immutable
class Recording {
  const Recording({
    required this.id,
    required this.title,
    this.folderId,
    this.audioPath,
    this.audioDeleted = false,
    required this.durationMs,
    this.languageCode = 'nl',
    this.source = RecordingSource.microphone,
    this.status = RecordingStatus.ready,
    this.diarizationEnabled = true,
    required this.createdAt,
    required this.updatedAt,
    this.tags = const [],
    this.speakerCount = 0,
    this.summaryCount = 0,
  });

  final String id;
  final String title;
  final String? folderId;
  final String? audioPath;
  final bool audioDeleted;
  final int durationMs;
  final String languageCode;
  final RecordingSource source;
  final RecordingStatus status;
  final bool diarizationEnabled;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<String> tags;
  final int speakerCount;
  final int summaryCount;

  Recording copyWith({
    String? title,
    String? folderId,
    bool clearFolder = false,
    String? audioPath,
    bool clearAudioPath = false,
    bool? audioDeleted,
    int? durationMs,
    String? languageCode,
    RecordingSource? source,
    RecordingStatus? status,
    bool? diarizationEnabled,
    DateTime? updatedAt,
    List<String>? tags,
    int? speakerCount,
    int? summaryCount,
  }) {
    return Recording(
      id: id,
      title: title ?? this.title,
      folderId: clearFolder ? null : (folderId ?? this.folderId),
      audioPath: clearAudioPath ? null : (audioPath ?? this.audioPath),
      audioDeleted: audioDeleted ?? this.audioDeleted,
      durationMs: durationMs ?? this.durationMs,
      languageCode: languageCode ?? this.languageCode,
      source: source ?? this.source,
      status: status ?? this.status,
      diarizationEnabled: diarizationEnabled ?? this.diarizationEnabled,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      tags: tags ?? this.tags,
      speakerCount: speakerCount ?? this.speakerCount,
      summaryCount: summaryCount ?? this.summaryCount,
    );
  }
}

@immutable
class Speaker {
  const Speaker({
    required this.id,
    required this.recordingId,
    required this.speakerIndex,
    required this.defaultLabel,
    this.customName,
    required this.colorIndex,
  });

  final String id;
  final String recordingId;
  final int speakerIndex;
  final String defaultLabel;
  final String? customName;
  final int colorIndex;

  String get displayName =>
      (customName != null && customName!.trim().isNotEmpty)
          ? customName!.trim()
          : defaultLabel;

  Speaker copyWith({
    String? defaultLabel,
    String? customName,
    bool clearCustomName = false,
    int? colorIndex,
  }) {
    return Speaker(
      id: id,
      recordingId: recordingId,
      speakerIndex: speakerIndex,
      defaultLabel: defaultLabel ?? this.defaultLabel,
      customName: clearCustomName ? null : (customName ?? this.customName),
      colorIndex: colorIndex ?? this.colorIndex,
    );
  }
}

@immutable
class TranscriptSegment {
  const TranscriptSegment({
    required this.id,
    required this.recordingId,
    this.speakerId,
    required this.startMs,
    required this.endMs,
    required this.text,
    this.isEdited = false,
    required this.sortOrder,
  });

  final String id;
  final String recordingId;
  final String? speakerId;
  final int startMs;
  final int endMs;
  final String text;
  final bool isEdited;
  final int sortOrder;

  TranscriptSegment copyWith({
    String? speakerId,
    bool clearSpeaker = false,
    int? startMs,
    int? endMs,
    String? text,
    bool? isEdited,
    int? sortOrder,
  }) {
    return TranscriptSegment(
      id: id,
      recordingId: recordingId,
      speakerId: clearSpeaker ? null : (speakerId ?? this.speakerId),
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      text: text ?? this.text,
      isEdited: isEdited ?? this.isEdited,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }
}

@immutable
class ActionItem {
  const ActionItem({
    required this.id,
    required this.summaryId,
    required this.text,
    this.assignee,
    this.deadline,
    this.isCompleted = false,
    required this.sortOrder,
  });

  final String id;
  final String summaryId;
  final String text;
  final String? assignee;
  final String? deadline;
  final bool isCompleted;
  final int sortOrder;

  ActionItem copyWith({
    String? text,
    String? assignee,
    String? deadline,
    bool? isCompleted,
    int? sortOrder,
  }) {
    return ActionItem(
      id: id,
      summaryId: summaryId,
      text: text ?? this.text,
      assignee: assignee ?? this.assignee,
      deadline: deadline ?? this.deadline,
      isCompleted: isCompleted ?? this.isCompleted,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }
}

@immutable
class SummaryRecord {
  const SummaryRecord({
    required this.id,
    required this.recordingId,
    required this.styleKey,
    required this.styleTitle,
    this.customPrompt,
    this.targetLanguage = 'auto',
    required this.contentMarkdown,
    required this.modelName,
    required this.createdAt,
    this.actionItems = const [],
  });

  final String id;
  final String recordingId;
  final String styleKey;
  final String styleTitle;
  final String? customPrompt;
  final String targetLanguage;
  final String contentMarkdown;
  final String modelName;
  final DateTime createdAt;
  final List<ActionItem> actionItems;

  SummaryRecord copyWith({
    String? contentMarkdown,
    String? modelName,
    DateTime? createdAt,
    List<ActionItem>? actionItems,
  }) {
    return SummaryRecord(
      id: id,
      recordingId: recordingId,
      styleKey: styleKey,
      styleTitle: styleTitle,
      customPrompt: customPrompt,
      targetLanguage: targetLanguage,
      contentMarkdown: contentMarkdown ?? this.contentMarkdown,
      modelName: modelName ?? this.modelName,
      createdAt: createdAt ?? this.createdAt,
      actionItems: actionItems ?? this.actionItems,
    );
  }
}

@immutable
class CustomSummaryStyle {
  const CustomSummaryStyle({
    required this.id,
    required this.name,
    required this.prompt,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String prompt;
  final DateTime createdAt;
}

@immutable
class RecordingDetail {
  const RecordingDetail({
    required this.recording,
    required this.speakers,
    required this.segments,
    required this.summaries,
  });

  final Recording recording;
  final List<Speaker> speakers;
  final List<TranscriptSegment> segments;
  final List<SummaryRecord> summaries;

  Speaker? speakerById(String? id) {
    if (id == null) return null;
    for (final s in speakers) {
      if (s.id == id) return s;
    }
    return null;
  }
}

@immutable
class LocalModelSpec {
  const LocalModelSpec({
    required this.id,
    required this.name,
    required this.kind,
    required this.profile,
    required this.fileName,
    required this.sizeBytes,
    required this.downloadUrl,
    required this.sha256,
    required this.license,
    this.localPath,
    this.isInstalled = false,
  });

  final String id;
  final String name;
  final ModelKind kind;
  final ModelProfileTier profile;
  final String fileName;
  final int sizeBytes;
  final String downloadUrl;
  final String sha256;
  final String license;
  final String? localPath;
  final bool isInstalled;

  LocalModelSpec copyWith({
    String? localPath,
    bool? isInstalled,
  }) {
    return LocalModelSpec(
      id: id,
      name: name,
      kind: kind,
      profile: profile,
      fileName: fileName,
      sizeBytes: sizeBytes,
      downloadUrl: downloadUrl,
      sha256: sha256,
      license: license,
      localPath: localPath ?? this.localPath,
      isInstalled: isInstalled ?? this.isInstalled,
    );
  }
}
