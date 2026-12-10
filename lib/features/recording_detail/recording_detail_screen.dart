import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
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

class _RecordingDetailScreenState extends ConsumerState<RecordingDetailScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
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
    _tabController = TabController(length: 2, vsync: this);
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
    _tabController.dispose();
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
                    radius: 6,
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
              icon: Icons.short_text,
            ),
            (
              key: BuiltInSummaryStyle.keyPoints.key,
              title: l10n.styleKeyPoints,
              description: l10n.styleKeyPointsDesc,
              icon: Icons.format_list_bulleted,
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
              icon: Icons.accessibility_new_outlined,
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
    final theme = Theme.of(context);
    final detailAsync = ref.watch(recordingDetailProvider(widget.recordingId));
    final customStyles = ref.watch(customStylesProvider).asData?.value ?? const [];

    return detailAsync.when(
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Scaffold(body: Center(child: Text('$err'))),
      data: (detail) {
        if (detail == null) {
          return const Scaffold(body: Center(child: Text('Opname niet gevonden')));
        }

        final rec = detail.recording;
        final hasPlayableAudio = !rec.audioDeleted &&
            rec.audioPath != null &&
            File(rec.audioPath!).existsSync();

        return Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: !widget.embedded,
            title: Text(rec.title, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(
                tooltip: l10n.copy,
                icon: const Icon(Icons.copy_outlined),
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: ExportService.toMarkdown(detail)),
                  );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(l10n.copiedToClipboard)),
                    );
                  }
                },
              ),
              PopupMenuButton<String>(
                tooltip: l10n.export,
                icon: const Icon(Icons.ios_share_outlined),
                onSelected: (value) async {
                  switch (value) {
                    case 'md':
                      await _exportRecording(detail, ExportFormat.markdown);
                    case 'txt':
                      await _exportRecording(detail, ExportFormat.plainText);
                    case 'pdf':
                      await _exportRecording(detail, ExportFormat.pdf);
                    case 'docx':
                      await _exportRecording(detail, ExportFormat.docx);
                    case 'srt':
                      await _exportRecording(detail, ExportFormat.srt);
                    case 'vtt':
                      await _exportRecording(detail, ExportFormat.vtt);
                    case 'backup':
                      await _exportRecording(detail, ExportFormat.backupZip);
                    case 'delete_audio':
                      await ref
                          .read(recordingRepositoryProvider)
                          .deleteAudioOnly(rec.id);
                      ref.read(dataRevisionProvider.notifier).bump();
                    case 'delete_recording':
                      await ref
                          .read(recordingRepositoryProvider)
                          .deleteRecording(rec.id);
                      ref.read(dataRevisionProvider.notifier).bump();
                      if (widget.embedded) {
                        ref
                            .read(selectedRecordingIdProvider.notifier)
                            .select(null);
                      } else if (context.mounted) {
                        Navigator.of(context).pop();
                      }
                  }
                },
                itemBuilder: (ctx) => [
                  PopupMenuItem(value: 'md', child: Text(l10n.exportMarkdown)),
                  PopupMenuItem(value: 'txt', child: Text(l10n.exportText)),
                  PopupMenuItem(value: 'pdf', child: Text(l10n.exportPdf)),
                  PopupMenuItem(value: 'docx', child: Text(l10n.exportDocx)),
                  PopupMenuItem(value: 'srt', child: Text(l10n.exportSrt)),
                  PopupMenuItem(value: 'vtt', child: Text(l10n.exportVtt)),
                  PopupMenuItem(value: 'backup', child: Text(l10n.exportBackup)),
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
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ],
              ),
            ],
            bottom: TabBar(
              controller: _tabController,
              tabs: [
                Tab(text: l10n.tabTranscript),
                Tab(
                  text:
                      '${l10n.tabSummaries} (${detail.summaries.length})',
                ),
              ],
            ),
          ),
          body: Column(
            children: [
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
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: theme.dividerColor)),
                  ),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final speaker in detail.speakers)
                        ActionChip(
                          avatar: CircleAvatar(
                            radius: 6,
                            backgroundColor: SpeechieTheme.speakerColor(
                              speaker.colorIndex,
                              theme.brightness,
                            ),
                          ),
                          label: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(speaker.displayName),
                              const SizedBox(width: 4),
                              const Icon(Icons.edit_outlined, size: 13),
                            ],
                          ),
                          onPressed: () => _renameSpeakerDialog(detail, speaker),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _buildTranscriptTab(detail, hasPlayableAudio),
                    _buildSummariesTab(detail, customStyles),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTranscriptTab(RecordingDetail detail, bool hasPlayableAudio) {
    final theme = Theme.of(context);
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: detail.segments.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final seg = detail.segments[index];
        final speaker = detail.speakerById(seg.speakerId);
        final speakerColor = speaker != null
            ? SpeechieTheme.speakerColor(speaker.colorIndex, theme.brightness)
            : theme.colorScheme.primary;

        return Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (speaker != null)
                      InkWell(
                        onTap: () => _renameSpeakerDialog(detail, speaker),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: speakerColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            speaker.displayName,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: speakerColor,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: hasPlayableAudio
                          ? () => _seekToMs(detail.recording.audioPath, seg.startMs)
                          : null,
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (hasPlayableAudio) ...[
                              Icon(
                                Icons.play_circle_outline,
                                size: 15,
                                color: theme.colorScheme.primary,
                              ),
                              const SizedBox(width: 4),
                            ],
                            Text(
                              SpeakerNameSyncService.formatTimestamp(seg.startMs),
                              style: theme.textTheme.bodySmall?.copyWith(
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
                        tooltip: AppLocalizations.of(context)!.reassignTurnTitle,
                        icon: const Icon(Icons.swap_horiz, size: 18),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _reassignTurnDialog(detail, seg),
                      ),
                    IconButton(
                      tooltip: AppLocalizations.of(context)!.editSegmentTitle,
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _editSegmentDialog(detail, seg),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SelectableText(seg.text, style: theme.textTheme.bodyLarge),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSummariesTab(
    RecordingDetail detail,
    List<CustomSummaryStyle> customStyles,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final styles = _builtInStyles(l10n);

    final activeBuiltIn = styles.firstWhere(
      (s) => s.key == _selectedStyleKey,
      orElse: () => styles.first,
    );
    final activeCustom = _selectedCustomStyleId == null
        ? null
        : customStyles.where((c) => c.id == _selectedCustomStyleId).firstOrNull;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final style in styles)
                      ChoiceChip(
                        avatar: Icon(style.icon, size: 16),
                        label: Text(style.title),
                        selected: _selectedCustomStyleId == null &&
                            _selectedStyleKey == style.key,
                        onSelected: (_) {
                          setState(() {
                            _selectedCustomStyleId = null;
                            _selectedStyleKey = style.key;
                          });
                        },
                      ),
                    for (final custom in customStyles)
                      ChoiceChip(
                        avatar: const Icon(Icons.bookmark_outline, size: 16),
                        label: Text(custom.name),
                        selected: _selectedCustomStyleId == custom.id,
                        onSelected: (_) {
                          setState(() {
                            _selectedCustomStyleId = custom.id;
                            _selectedStyleKey = BuiltInSummaryStyle.custom.key;
                            _customPromptController.text = custom.prompt;
                          });
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  activeCustom != null
                      ? activeCustom.prompt
                      : activeBuiltIn.description,
                  style: theme.textTheme.bodySmall,
                ),
                if (_selectedStyleKey == BuiltInSummaryStyle.custom.key) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _customPromptController,
                    maxLines: 3,
                    decoration: InputDecoration(
                      hintText: l10n.customPromptHint,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: _saveCustomStyleDialog,
                      icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                      label: Text(l10n.saveAsCustomStyle),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${l10n.summaryLanguageLabel}: ',
                          style: theme.textTheme.bodySmall,
                        ),
                        DropdownButton<String>(
                          value: _targetLanguage,
                          underline: const SizedBox.shrink(),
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
                            if (v != null) setState(() => _targetLanguage = v);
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
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.auto_awesome_outlined, size: 18),
                      label: Text(l10n.generateSummary),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (detail.summaries.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: Column(
                children: [
                  Text(l10n.noSummariesYet, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    l10n.chooseStylePrompt,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          )
        else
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
    final theme = Theme.of(context);
    final maxMs = duration.inMilliseconds > 0 ? duration.inMilliseconds : 1;
    final posMs = position.inMilliseconds.clamp(0, maxMs);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
        border: Border(bottom: BorderSide(color: theme.dividerColor)),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: onPlayPause,
            icon: Icon(isPlaying ? Icons.pause_circle : Icons.play_circle),
            iconSize: 32,
            color: theme.colorScheme.primary,
          ),
          Text(
            SpeakerNameSyncService.formatTimestamp(posMs),
            style: theme.textTheme.bodySmall,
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
            style: theme.textTheme.bodySmall,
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
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        summary.styleTitle,
                        style: theme.textTheme.titleMedium,
                      ),
                      Text(
                        summary.modelName,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: l10n.copy,
                  icon: const Icon(Icons.copy_outlined, size: 18),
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
                  icon: const Icon(Icons.refresh, size: 18),
                  onPressed: onRegenerate,
                ),
                IconButton(
                  tooltip: l10n.delete,
                  icon: const Icon(Icons.delete_outline, size: 18),
                  onPressed: onDelete,
                ),
              ],
            ),
            const Divider(height: 20),
            if (summary.actionItems.isNotEmpty)
              Column(
                children: summary.actionItems.map((item) {
                  return CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: item.isCompleted,
                    onChanged: (v) => onToggleActionItem(item, v ?? false),
                    title: Text(
                      item.text,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        decoration: item.isCompleted
                            ? TextDecoration.lineThrough
                            : null,
                        color: item.isCompleted
                            ? theme.textTheme.bodySmall?.color
                            : null,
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
      ),
    );
  }
}
