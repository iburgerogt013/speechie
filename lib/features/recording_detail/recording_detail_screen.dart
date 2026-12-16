import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../app/widgets/modern_ui.dart';
import '../../domain/models/recording.dart';
import '../../domain/services/speaker_name_sync.dart';
import '../../domain/services/summary_styles.dart';
import '../../l10n/app_localizations.dart';
import '../../services/export/export_service.dart';

class RecordingDetailScreen extends ConsumerStatefulWidget {
  const RecordingDetailScreen({
    super.key,
    required this.recordingId,
    this.embedded = false,
  });

  final String recordingId;
  final bool embedded;

  @override
  ConsumerState<RecordingDetailScreen> createState() =>
      _RecordingDetailScreenState();
}

class _RecordingDetailScreenState extends ConsumerState<RecordingDetailScreen> {
  int _activeTab = 0;
  final _player = AudioPlayer();
  final _customPromptController = TextEditingController();

  String _selectedStyleKey = BuiltInSummaryStyle.short.key;
  String? _selectedCustomStyleId;
  String _targetLanguage = 'auto';
  bool _isGenerating = false;

  PlayerState _playerState = PlayerState.stopped;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String? _loadedAudioPath;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;

  @override
  void initState() {
    super.initState();
    _stateSub = _player.onPlayerStateChanged.listen((s) {
      if (mounted) setState(() => _playerState = s);
    });
    _posSub = _player.onPositionChanged.listen((d) {
      if (mounted) setState(() => _position = d);
    });
    _durSub = _player.onDurationChanged.listen((d) {
      if (mounted) setState(() => _duration = d);
    });
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _player.dispose();
    _customPromptController.dispose();
    super.dispose();
  }

  Future<void> _ensureAudioLoaded(String audioPath) async {
    if (_loadedAudioPath == audioPath) return;
    if (!File(audioPath).existsSync()) return;
    await _player.setSourceDeviceFile(audioPath);
    _loadedAudioPath = audioPath;
  }

  Future<void> _togglePlay(String audioPath) async {
    try {
      await _ensureAudioLoaded(audioPath);
      if (_playerState == PlayerState.playing) {
        await _player.pause();
      } else {
        await _player.resume();
      }
    } catch (_) {}
  }

  Future<void> _seekToMs(String? audioPath, int ms) async {
    if (audioPath == null || !File(audioPath).existsSync()) return;
    try {
      await _ensureAudioLoaded(audioPath);
      await _player.seek(Duration(milliseconds: ms));
      await _player.resume();
    } catch (_) {}
  }

  Future<void> _renameSpeakerDialog(
    RecordingDetail detail,
    Speaker speaker,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final controller = TextEditingController(
      text: speaker.customName ?? '',
    );
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${l10n.renameSpeakerTitle} (${speaker.defaultLabel})'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(
            hintText: l10n.renameSpeakerHint,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: Text(l10n.save),
          ),
        ],
      ),
    );
    controller.dispose();

    if (newName == null) return;
    await ref.read(recordingRepositoryProvider).renameSpeaker(
          recordingId: detail.recording.id,
          speakerId: speaker.id,
          newName: newName,
        );
    ref.read(dataRevisionProvider.notifier).bump();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.speakerRenamedNotice)),
      );
    }
  }

  Future<void> _editSegmentDialog(
    RecordingDetail detail,
    TranscriptSegment segment,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final controller = TextEditingController(text: segment.text);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.editSegmentTitle),
        content: SizedBox(
          width: 460,
          child: TextField(
            controller: controller,
            maxLines: 5,
            autofocus: true,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: Text(l10n.save),
          ),
        ],
      ),
    );
    controller.dispose();

    if (updated != null && updated.trim().isNotEmpty) {
      await ref.read(recordingRepositoryProvider).updateSegmentText(
            recordingId: detail.recording.id,
            segmentId: segment.id,
            newText: updated,
          );
      ref.read(dataRevisionProvider.notifier).bump();
    }
  }

  Future<void> _reassignTurnDialog(
    RecordingDetail detail,
    TranscriptSegment segment,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final chosenSpeakerId = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(l10n.reassignTurnTitle),
        children: [
          for (final spk in detail.speakers)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, spk.id),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 5,
                    backgroundColor: SpeechieTheme.speakerColor(
                      spk.colorIndex,
                      Theme.of(context).brightness,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(spk.displayName),
                ],
              ),
            ),
          const Divider(),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, '__new__'),
            child: Row(
              children: [
                const Icon(Icons.person_add_outlined, size: 18),
                const SizedBox(width: 10),
                Text(
                  '+ ${l10n.speakerDefaultLabel(detail.speakers.length + 1)}',
                ),
              ],
            ),
          ),
        ],
      ),
    );

    if (chosenSpeakerId == null) return;
    final repo = ref.read(recordingRepositoryProvider);
    var targetSpeakerId = chosenSpeakerId;
    if (chosenSpeakerId == '__new__') {
      final created = await repo.addSpeaker(
        recordingId: detail.recording.id,
        defaultLabel: l10n.speakerDefaultLabel(detail.speakers.length + 1),
      );
      targetSpeakerId = created.id;
    }

    await repo.reassignSegmentSpeaker(
      recordingId: detail.recording.id,
      segmentId: segment.id,
      speakerId: targetSpeakerId,
    );
    ref.read(dataRevisionProvider.notifier).bump();
  }

  Future<void> _generateSummary(
    RecordingDetail detail, {
    required String styleKey,
    required String styleTitle,
    String? customPrompt,
  }) async {
    setState(() => _isGenerating = true);
    try {
      final repo = ref.read(recordingRepositoryProvider);
      final settings = ref.read(appSettingsProvider);
      final installed = await repo.listInstalledModelPaths();

      final summary = await ref.read(aiPipelineProvider).generateSummary(
            detail: detail,
            styleKey: styleKey,
            styleTitle: styleTitle,
            targetLanguage: _targetLanguage,
            customPrompt: customPrompt,
            installedModelPaths: installed,
            useGpu: settings.gpuAcceleration,
          );
      await repo.saveSummary(summary);
      ref.read(dataRevisionProvider.notifier).bump();
    } finally {
      if (mounted) {
        setState(() => _isGenerating = false);
      }
    }
  }

  Future<void> _saveCustomStyleDialog() async {
    final prompt = _customPromptController.text.trim();
    if (prompt.isEmpty) return;

    final l10n = AppLocalizations.of(context)!;
    final nameCtrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.saveAsCustomStyle),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          decoration: InputDecoration(hintText: l10n.customStyleNameHint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, nameCtrl.text.trim()),
            child: Text(l10n.save),
          ),
        ],
      ),
    );
    nameCtrl.dispose();

    if (name != null && name.isNotEmpty) {
      await ref
          .read(recordingRepositoryProvider)
          .saveCustomStyle(name: name, prompt: prompt);
      ref.read(dataRevisionProvider.notifier).bump();
    }
  }

  Future<void> _exportRecording(
    RecordingDetail detail,
    ExportFormat format,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final safeBase = detail.recording.title
        .replaceAll(RegExp(r'[^\p{L}\p{N}_-]+', unicode: true), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final fileName =
        '${safeBase.isEmpty ? 'speechie' : safeBase}.${format.extension}';

    final bytes = await ExportService.toBytes(detail: detail, format: format);
    final savedUri = await FilePicker.saveFile(
      dialogTitle: l10n.export,
      fileName: fileName,
      bytes: bytes,
    );
    if (savedUri == null) return;

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.exportSuccess(savedUri.toString()))),
      );
    }
  }

  List<({String key, String title, String description, IconData icon})>
      _builtInStyles(AppLocalizations l10n) => [
            (
              key: BuiltInSummaryStyle.short.key,
              title: l10n.styleShort,
              description: l10n.styleShortDesc,
              icon: Icons.short_text_rounded,
            ),
            (
              key: BuiltInSummaryStyle.keyPoints.key,
              title: l10n.styleKeyPoints,
              description: l10n.styleKeyPointsDesc,
              icon: Icons.format_list_bulleted_rounded,
            ),
            (
              key: BuiltInSummaryStyle.actionItems.key,
              title: l10n.styleActionItems,
              description: l10n.styleActionItemsDesc,
              icon: Icons.checklist_rounded,
            ),
            (
              key: BuiltInSummaryStyle.minutes.key,
              title: l10n.styleMinutes,
              description: l10n.styleMinutesDesc,
              icon: Icons.article_outlined,
            ),
            (
              key: BuiltInSummaryStyle.plainB1.key,
              title: l10n.stylePlainB1,
              description: l10n.stylePlainB1Desc,
              icon: Icons.accessibility_new_rounded,
            ),
            (
              key: BuiltInSummaryStyle.detailed.key,
              title: l10n.styleDetailed,
              description: l10n.styleDetailedDesc,
              icon: Icons.subject_rounded,
            ),
            (
              key: BuiltInSummaryStyle.custom.key,
              title: l10n.styleCustom,
              description: l10n.styleCustomDesc,
              icon: Icons.edit_note_rounded,
            ),
          ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final c = SpeechieColors.of(context);
    final theme = Theme.of(context);
    final detailAsync = ref.watch(recordingDetailProvider(widget.recordingId));
    final customStyles =
        ref.watch(customStylesProvider).asData?.value ?? const [];

    return detailAsync.when(
      loading: () => Scaffold(
        backgroundColor: c.surface,
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Scaffold(
        backgroundColor: c.surface,
        body: Center(child: Text('$err')),
      ),
      data: (detail) {
        if (detail == null) {
          return Scaffold(
            backgroundColor: c.surface,
            body: const Center(child: Text('Opname niet gevonden')),
          );
        }

        final rec = detail.recording;
        final hasPlayableAudio = !rec.audioDeleted &&
            rec.audioPath != null &&
            File(rec.audioPath!).existsSync();

        return Scaffold(
          backgroundColor: c.surface,
          body: Column(
            children: [
              // Modern workspace document header
              Container(
                decoration: BoxDecoration(
                  color: c.surface,
                  border: Border(bottom: BorderSide(color: c.border)),
                ),
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (!widget.embedded) ...[
                              SpeechieToolbarIconButton(
                                icon: Icons.arrow_back_rounded,
                                tooltip: 'Terug',
                                onPressed: () => Navigator.of(context).pop(),
                              ),
                              const SizedBox(width: 10),
                            ],
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    rec.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleLarge,
                                  ),
                                  const SizedBox(height: 5),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: [
                                      SpeechiePill(
                                        icon: Icons.schedule_rounded,
                                        label: SpeakerNameSyncService
                                            .formatTimestamp(rec.durationMs),
                                      ),
                                      SpeechiePill(
                                        icon: Icons.language_rounded,
                                        label: rec.languageCode.toUpperCase(),
                                      ),
                                      if (detail.speakers.isNotEmpty)
                                        SpeechiePill(
                                          icon: Icons.people_outline_rounded,
                                          label: '${detail.speakers.length}',
                                        ),
                                      if (rec.audioDeleted)
                                        SpeechiePill(
                                          icon: Icons.volume_off_outlined,
                                          label: l10n.settingsAudioDeletedBadge,
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            SpeechieToolbarIconButton(
                              icon: Icons.copy_rounded,
                              tooltip: l10n.copy,
                              onPressed: () async {
                                await Clipboard.setData(
                                  ClipboardData(
                                    text: ExportService.toMarkdown(detail),
                                  ),
                                );
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(l10n.copiedToClipboard),
                                    ),
                                  );
                                }
                              },
                            ),
                            const SizedBox(width: 6),
                            PopupMenuButton<String>(
                              tooltip: l10n.export,
                              onSelected: (value) async {
                                switch (value) {
                                  case 'md':
                                    await _exportRecording(
                                      detail,
                                      ExportFormat.markdown,
                                    );
                                  case 'txt':
                                    await _exportRecording(
                                      detail,
                                      ExportFormat.plainText,
                                    );
                                  case 'pdf':
                                    await _exportRecording(
                                      detail,
                                      ExportFormat.pdf,
                                    );
                                  case 'docx':
                                    await _exportRecording(
                                      detail,
                                      ExportFormat.docx,
                                    );
                                  case 'srt':
                                    await _exportRecording(
                                      detail,
                                      ExportFormat.srt,
                                    );
                                  case 'vtt':
                                    await _exportRecording(
                                      detail,
                                      ExportFormat.vtt,
                                    );
                                  case 'backup':
                                    await _exportRecording(
                                      detail,
                                      ExportFormat.backupZip,
                                    );
                                  case 'delete_audio':
                                    await ref
                                        .read(recordingRepositoryProvider)
                                        .deleteAudioOnly(rec.id);
                                    ref
                                        .read(dataRevisionProvider.notifier)
                                        .bump();
                                  case 'delete_recording':
                                    await ref
                                        .read(recordingRepositoryProvider)
                                        .deleteRecording(rec.id);
                                    ref
                                        .read(dataRevisionProvider.notifier)
                                        .bump();
                                    if (widget.embedded) {
                                      ref
                                          .read(
                                            selectedRecordingIdProvider
                                                .notifier,
                                          )
                                          .select(null);
                                    } else if (context.mounted) {
                                      Navigator.of(context).pop();
                                    }
                                }
                              },
                              itemBuilder: (ctx) => [
                                PopupMenuItem(
                                  value: 'md',
                                  child: Text(l10n.exportMarkdown),
                                ),
                                PopupMenuItem(
                                  value: 'txt',
                                  child: Text(l10n.exportText),
                                ),
                                PopupMenuItem(
                                  value: 'pdf',
                                  child: Text(l10n.exportPdf),
                                ),
                                PopupMenuItem(
                                  value: 'docx',
                                  child: Text(l10n.exportDocx),
                                ),
                                PopupMenuItem(
                                  value: 'srt',
                                  child: Text(l10n.exportSrt),
                                ),
                                PopupMenuItem(
                                  value: 'vtt',
                                  child: Text(l10n.exportVtt),
                                ),
                                PopupMenuItem(
                                  value: 'backup',
                                  child: Text(l10n.exportBackup),
                                ),
                                const PopupMenuDivider(),
                                if (!rec.audioDeleted && rec.audioPath != null)
                                  PopupMenuItem(
                                    value: 'delete_audio',
                                    child: Text(l10n.settingsDeleteAudioOnly),
                                  ),
                                PopupMenuItem(
                                  value: 'delete_recording',
                                  child: Text(
                                    l10n.delete,
                                    style: TextStyle(color: c.danger),
                                  ),
                                ),
                              ],
                              child: Container(
                                height: 34,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                ),
                                decoration: BoxDecoration(
                                  color: c.surfaceSubtle,
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(color: c.border),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.ios_share_rounded,
                                      size: 15,
                                      color: c.inkSecondary,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      l10n.export,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: c.inkPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        // Sleek pill segmented tab switcher
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(
                                color: c.surfaceSubtle,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: c.border),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _SegmentedTabButton(
                                    icon: Icons.notes_rounded,
                                    label: l10n.tabTranscript,
                                    selected: _activeTab == 0,
                                    onTap: () => setState(() => _activeTab = 0),
                                  ),
                                  const SizedBox(width: 2),
                                  _SegmentedTabButton(
                                    icon: Icons.auto_awesome_rounded,
                                    label:
                                        '${l10n.tabSummaries} (${detail.summaries.length})',
                                    selected: _activeTab == 1,
                                    onTap: () => setState(() => _activeTab = 1),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              if (hasPlayableAudio)
                _AudioPlayerBar(
                  isPlaying: _playerState == PlayerState.playing,
                  position: _position,
                  duration: _duration.inMilliseconds > 0
                      ? _duration
                      : Duration(milliseconds: rec.durationMs),
                  onPlayPause: () => _togglePlay(rec.audioPath!),
                  onSeek: (ms) => _seekToMs(rec.audioPath, ms),
                ),

              if (detail.speakers.isNotEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
                  decoration: BoxDecoration(
                    color: c.canvas.withValues(alpha: 0.6),
                    border: Border(bottom: BorderSide(color: c.border)),
                  ),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Sprekers:',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: c.inkMuted,
                        ),
                      ),
                      for (final speaker in detail.speakers)
                        _SpeakerPillButton(
                          name: speaker.displayName,
                          color: SpeechieTheme.speakerColor(
                            speaker.colorIndex,
                            theme.brightness,
                          ),
                          onTap: () => _renameSpeakerDialog(detail, speaker),
                        ),
                    ],
                  ),
                ),

              Expanded(
                child: Container(
                  color: c.canvas,
                  child: _activeTab == 0
                      ? _buildTranscriptTab(detail, hasPlayableAudio)
                      : _buildSummariesTab(detail, customStyles),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTranscriptTab(RecordingDetail detail, bool hasPlayableAudio) {
    final c = SpeechieColors.of(context);
    final theme = Theme.of(context);

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 840),
        child: ListView.separated(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
          itemCount: detail.segments.length,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            final seg = detail.segments[index];
            final speaker = detail.speakerById(seg.speakerId);
            final speakerColor = speaker != null
                ? SpeechieTheme.speakerColor(
                    speaker.colorIndex,
                    theme.brightness,
                  )
                : c.accent;

            return SpeechieSurface(
              radius: 13,
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 14),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      width: 3,
                      margin: const EdgeInsets.only(right: 12),
                      decoration: BoxDecoration(
                        color: speakerColor.withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              if (speaker != null)
                                InkWell(
                                  onTap: () =>
                                      _renameSpeakerDialog(detail, speaker),
                                  borderRadius: BorderRadius.circular(7),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          speakerColor.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(7),
                                    ),
                                    child: Text(
                                      speaker.displayName,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: speakerColor,
                                      ),
                                    ),
                                  ),
                                ),
                              const SizedBox(width: 8),
                              InkWell(
                                onTap: hasPlayableAudio
                                    ? () => _seekToMs(
                                          detail.recording.audioPath,
                                          seg.startMs,
                                        )
                                    : null,
                                borderRadius: BorderRadius.circular(6),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: c.surfaceSubtle,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (hasPlayableAudio) ...[
                                        Icon(
                                          Icons.play_arrow_rounded,
                                          size: 13,
                                          color: c.accent,
                                        ),
                                        const SizedBox(width: 3),
                                      ],
                                      Text(
                                        SpeakerNameSyncService.formatTimestamp(
                                          seg.startMs,
                                        ),
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: c.inkMuted,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const Spacer(),
                              if (detail.speakers.isNotEmpty)
                                IconButton(
                                  tooltip: AppLocalizations.of(context)!
                                      .reassignTurnTitle,
                                  icon: const Icon(Icons.swap_horiz_rounded,
                                      size: 17),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () =>
                                      _reassignTurnDialog(detail, seg),
                                ),
                              IconButton(
                                tooltip: AppLocalizations.of(context)!
                                    .editSegmentTitle,
                                icon:
                                    const Icon(Icons.edit_outlined, size: 17),
                                visualDensity: VisualDensity.compact,
                                onPressed: () =>
                                    _editSegmentDialog(detail, seg),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          SelectableText(
                            seg.text,
                            style: theme.textTheme.bodyLarge,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildSummariesTab(
    RecordingDetail detail,
    List<CustomSummaryStyle> customStyles,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final c = SpeechieColors.of(context);
    final theme = Theme.of(context);
    final styles = _builtInStyles(l10n);

    final activeBuiltIn = styles.firstWhere(
      (s) => s.key == _selectedStyleKey,
      orElse: () => styles.first,
    );
    final activeCustom = _selectedCustomStyleId == null
        ? null
        : customStyles.where((cs) => cs.id == _selectedCustomStyleId).firstOrNull;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
          children: [
            // AI Summary Studio generator card
            SpeechieSurface(
              elevated: true,
              radius: 16,
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SpeechieIconBox(
                        icon: Icons.auto_awesome_rounded,
                        color: c.accent,
                        backgroundColor: c.accentSoft,
                        size: 32,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Lokaal samenvatten',
                              style: theme.textTheme.titleMedium,
                            ),
                            Text(
                              activeCustom != null
                                  ? activeCustom.prompt
                                  : activeBuiltIn.description,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [
                      for (final style in styles)
                        _StyleSelectorPill(
                          icon: style.icon,
                          label: style.title,
                          selected: _selectedCustomStyleId == null &&
                              _selectedStyleKey == style.key,
                          onTap: () {
                            setState(() {
                              _selectedCustomStyleId = null;
                              _selectedStyleKey = style.key;
                            });
                          },
                        ),
                      for (final custom in customStyles)
                        _StyleSelectorPill(
                          icon: Icons.bookmark_outline_rounded,
                          label: custom.name,
                          selected: _selectedCustomStyleId == custom.id,
                          onTap: () {
                            setState(() {
                              _selectedCustomStyleId = custom.id;
                              _selectedStyleKey = BuiltInSummaryStyle.custom.key;
                              _customPromptController.text = custom.prompt;
                            });
                          },
                        ),
                    ],
                  ),
                  if (_selectedStyleKey == BuiltInSummaryStyle.custom.key) ...[
                    const SizedBox(height: 14),
                    TextField(
                      controller: _customPromptController,
                      maxLines: 3,
                      decoration: InputDecoration(
                        hintText: l10n.customPromptHint,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: _saveCustomStyleDialog,
                        icon: const Icon(Icons.bookmark_add_outlined, size: 17),
                        label: Text(l10n.saveAsCustomStyle),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Divider(height: 1, color: c.border),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            l10n.summaryLanguageLabel,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 8),
                          SpeechieDropdownPill<String>(
                            value: _targetLanguage,
                            items: SummaryPromptEngine
                                .supportedOutputLanguages.entries
                                .map(
                                  (e) => DropdownMenuItem(
                                    value: e.key,
                                    child: Text(
                                      e.key == 'auto'
                                          ? l10n.summaryLanguageAuto
                                          : e.value,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) {
                              if (v != null) {
                                setState(() => _targetLanguage = v);
                              }
                            },
                          ),
                        ],
                      ),
                      FilledButton.icon(
                        onPressed: _isGenerating
                            ? null
                            : () => _generateSummary(
                                  detail,
                                  styleKey: _selectedStyleKey,
                                  styleTitle:
                                      activeCustom?.name ?? activeBuiltIn.title,
                                  customPrompt: _selectedStyleKey ==
                                          BuiltInSummaryStyle.custom.key
                                      ? _customPromptController.text.trim()
                                      : null,
                                ),
                        icon: _isGenerating
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.auto_awesome_rounded, size: 17),
                        label: Text(l10n.generateSummary),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            if (detail.summaries.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 36),
                child: Center(
                  child: Column(
                    children: [
                      SpeechieIconBox(
                        icon: Icons.auto_awesome_outlined,
                        color: c.inkMuted,
                        size: 44,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        l10n.noSummariesYet,
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        l10n.chooseStylePrompt,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              SpeechieSectionHeader(
                title: '${l10n.tabSummaries} (${detail.summaries.length})',
              ),
              for (final summary in detail.summaries) ...[
                _SummaryCard(
                  summary: summary,
                  onToggleActionItem: (item, done) async {
                    await ref
                        .read(recordingRepositoryProvider)
                        .toggleActionItem(item.id, done);
                    ref.read(dataRevisionProvider.notifier).bump();
                  },
                  onRegenerate: () => _generateSummary(
                    detail,
                    styleKey: summary.styleKey,
                    styleTitle: summary.styleTitle,
                    customPrompt: summary.customPrompt,
                  ),
                  onDelete: () async {
                    await ref
                        .read(recordingRepositoryProvider)
                        .deleteSummary(detail.recording.id, summary.id);
                    ref.read(dataRevisionProvider.notifier).bump();
                  },
                ),
                const SizedBox(height: 12),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _SegmentedTabButton extends StatelessWidget {
  const _SegmentedTabButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = SpeechieColors.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? c.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: selected ? Border.all(color: c.border) : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: selected ? c.accent : c.inkMuted,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? c.inkPrimary : c.inkSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SpeakerPillButton extends StatelessWidget {
  const _SpeakerPillButton({
    required this.name,
    required this.color,
    required this.onTap,
  });

  final String name;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = SpeechieColors.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 7),
            Text(
              name,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: c.inkPrimary,
              ),
            ),
            const SizedBox(width: 5),
            Icon(Icons.edit_outlined, size: 12, color: c.inkMuted),
          ],
        ),
      ),
    );
  }
}

class _StyleSelectorPill extends StatelessWidget {
  const _StyleSelectorPill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = SpeechieColors.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? c.accentSoft : c.surfaceSubtle,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: selected ? c.accent.withValues(alpha: 0.55) : c.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: selected ? c.accent : c.inkMuted,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? c.accent : c.inkPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AudioPlayerBar extends StatelessWidget {
  const _AudioPlayerBar({
    required this.isPlaying,
    required this.position,
    required this.duration,
    required this.onPlayPause,
    required this.onSeek,
  });

  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final VoidCallback onPlayPause;
  final ValueChanged<int> onSeek;

  @override
  Widget build(BuildContext context) {
    final c = SpeechieColors.of(context);
    final maxMs = duration.inMilliseconds > 0 ? duration.inMilliseconds : 1;
    final posMs = position.inMilliseconds.clamp(0, maxMs);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      decoration: BoxDecoration(
        color: c.surfaceSubtle.withValues(alpha: 0.65),
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Row(
        children: [
          InkWell(
            onTap: onPlayPause,
            borderRadius: BorderRadius.circular(999),
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: c.accent,
                shape: BoxShape.circle,
              ),
              child: Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 20,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            SpeakerNameSyncService.formatTimestamp(posMs),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: c.inkSecondary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          Expanded(
            child: Slider(
              value: posMs.toDouble(),
              max: maxMs.toDouble(),
              onChanged: (v) => onSeek(v.round()),
            ),
          ),
          Text(
            SpeakerNameSyncService.formatTimestamp(maxMs),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: c.inkMuted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.summary,
    required this.onToggleActionItem,
    required this.onRegenerate,
    required this.onDelete,
  });

  final SummaryRecord summary;
  final void Function(ActionItem item, bool isCompleted) onToggleActionItem;
  final VoidCallback onRegenerate;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final c = SpeechieColors.of(context);
    final theme = Theme.of(context);

    return SpeechieSurface(
      radius: 14,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      summary.styleTitle,
                      style: theme.textTheme.titleMedium,
                    ),
                    SpeechiePill(label: summary.modelName),
                  ],
                ),
              ),
              IconButton(
                tooltip: l10n.copy,
                icon: const Icon(Icons.copy_rounded, size: 17),
                visualDensity: VisualDensity.compact,
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: summary.contentMarkdown),
                  );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(l10n.copiedToClipboard)),
                    );
                  }
                },
              ),
              IconButton(
                tooltip: l10n.regenerateSummary,
                icon: const Icon(Icons.refresh_rounded, size: 17),
                visualDensity: VisualDensity.compact,
                onPressed: onRegenerate,
              ),
              IconButton(
                tooltip: l10n.delete,
                icon: Icon(Icons.delete_outline_rounded, size: 17, color: c.danger),
                visualDensity: VisualDensity.compact,
                onPressed: onDelete,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1, color: c.border),
          ),
          if (summary.actionItems.isNotEmpty)
            Column(
              children: summary.actionItems.map((item) {
                return CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: item.isCompleted,
                  onChanged: (v) => onToggleActionItem(item, v ?? false),
                  title: Text(
                    item.text,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      decoration: item.isCompleted
                          ? TextDecoration.lineThrough
                          : null,
                      color: item.isCompleted ? c.inkMuted : c.inkPrimary,
                    ),
                  ),
                );
              }).toList(),
            )
          else
            SelectableText(
              summary.contentMarkdown,
              style: theme.textTheme.bodyLarge,
            ),
        ],
      ),
    );
  }
}
