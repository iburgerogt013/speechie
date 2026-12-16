import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../app/widgets/modern_ui.dart';
import '../../domain/models/recording.dart';
import '../../domain/services/speaker_name_sync.dart';
import '../../l10n/app_localizations.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({
    super.key,
    required this.onOpenRecording,
    required this.onGoToRecord,
    this.isSplitPane = false,
  });

  final ValueChanged<String> onOpenRecording;
  final VoidCallback onGoToRecord;
  final bool isSplitPane;

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _importAudioFile() async {
    final l10n = AppLocalizations.of(context)!;
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const [
        'wav',
        'mp3',
        'm4a',
        'ogg',
        'flac',
        'mp4',
        'webm',
      ],
    );
    final path = picked.isNotEmpty ? picked.first.path : null;
    if (path == null) return;

    final pipeline = ref.read(aiPipelineProvider);
    final repo = ref.read(recordingRepositoryProvider);
    final settings = ref.read(appSettingsProvider);
    final installed = await repo.listInstalledModelPaths();
    final result = await pipeline.processAudioFile(
      filePath: path,
      title: p.basenameWithoutExtension(path),
      source: RecordingSource.importedFile,
      diarizationEnabled: true,
      defaultSpeakerPrefix: l10n.speakerDefaultLabel(1).replaceAll(' 1', ''),
      installedModelPaths: installed,
      useGpu: settings.gpuAcceleration,
    );
    await repo.saveFullRecording(
      recording: result.recording,
      speakers: result.speakers,
      segments: result.segments,
    );
    ref.read(dataRevisionProvider.notifier).bump();
    widget.onOpenRecording(result.recording.id);
  }

  Future<void> _addSampleConversation() async {
    final l10n = AppLocalizations.of(context)!;
    final pipeline = ref.read(aiPipelineProvider);
    final repo = ref.read(recordingRepositoryProvider);

    final sample = pipeline.createSampleConversation(
      speakerPrefix: l10n.speakerDefaultLabel(1).replaceAll(' 1', ''),
    );
    final detail = RecordingDetail(
      recording: sample.recording,
      speakers: sample.speakers,
      segments: sample.segments,
      summaries: const [],
    );

    final shortSummary = await pipeline.generateSummary(
      detail: detail,
      styleKey: 'short',
      styleTitle: l10n.styleShort,
    );
    final actionSummary = await pipeline.generateSummary(
      detail: detail,
      styleKey: 'action_items',
      styleTitle: l10n.styleActionItems,
    );

    await repo.saveFullRecording(
      recording: sample.recording,
      speakers: sample.speakers,
      segments: sample.segments,
      summaries: [shortSummary, actionSummary],
    );
    ref.read(dataRevisionProvider.notifier).bump();
    widget.onOpenRecording(sample.recording.id);
  }

  Future<void> _createFolderDialog() async {
    final l10n = AppLocalizations.of(context)!;
    final controller = TextEditingController();
    final created = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.newFolder),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(hintText: l10n.folderNameHint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: Text(l10n.save),
          ),
        ],
      ),
    );
    controller.dispose();
    if (created != null && created.isNotEmpty) {
      await ref.read(recordingRepositoryProvider).createFolder(created);
      ref.read(dataRevisionProvider.notifier).bump();
    }
  }

  String _formatDate(DateTime dt) {
    final now = DateTime.now();
    final sameDay =
        dt.year == now.year && dt.month == now.month && dt.day == now.day;
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    if (sameDay) return 'Vandaag · $hh:$mm';
    return '${dt.day.toString().padLeft(2, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final c = SpeechieColors.of(context);
    final theme = Theme.of(context);
    final filter = ref.watch(libraryFilterProvider);
    final foldersAsync = ref.watch(foldersProvider);
    final recordingsAsync = ref.watch(recordingsListProvider);
    final selectedId = ref.watch(selectedRecordingIdProvider);
    final count = recordingsAsync.asData?.value.length;

    return Container(
      color: widget.isSplitPane ? c.listPaneBg : c.canvas,
      child: Column(
        children: [
          // Sleek header bar
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 14, 10),
              child: Row(
                children: [
                  Text(l10n.navLibrary, style: theme.textTheme.titleLarge),
                  if (count != null && count > 0) ...[
                    const SizedBox(width: 8),
                    SpeechiePill(label: '$count'),
                  ],
                  const Spacer(),
                  SpeechieToolbarIconButton(
                    icon: Icons.file_upload_outlined,
                    tooltip: l10n.actionImport,
                    onPressed: _importAudioFile,
                  ),
                  const SizedBox(width: 6),
                  SpeechieToolbarIconButton(
                    icon: Icons.create_new_folder_outlined,
                    tooltip: l10n.newFolder,
                    onPressed: _createFolderDialog,
                  ),
                ],
              ),
            ),
          ),

          // Search bar
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: TextField(
              controller: _searchController,
              onChanged: (val) =>
                  ref.read(libraryFilterProvider.notifier).setSearchQuery(val),
              style: theme.textTheme.bodyMedium,
              decoration: InputDecoration(
                hintText: l10n.searchHint,
                prefixIcon: Icon(Icons.search_rounded, size: 18, color: c.inkMuted),
                prefixIconConstraints: const BoxConstraints(minWidth: 38),
                suffixIcon: filter.searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded, size: 16),
                        onPressed: () {
                          _searchController.clear();
                          ref
                              .read(libraryFilterProvider.notifier)
                              .setSearchQuery('');
                        },
                      )
                    : null,
              ),
            ),
          ),

          // Folder filter strip
          foldersAsync.when(
            data: (folders) {
              if (folders.isEmpty) return const SizedBox.shrink();
              return SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  children: [
                    _FolderFilterChip(
                      label: l10n.allRecordings,
                      selected: filter.folderId == null,
                      onTap: () => ref
                          .read(libraryFilterProvider.notifier)
                          .setFolder(null),
                    ),
                    const SizedBox(width: 6),
                    for (final folder in folders) ...[
                      _FolderFilterChip(
                        label: folder.name,
                        selected: filter.folderId == folder.id,
                        onTap: () => ref
                            .read(libraryFilterProvider.notifier)
                            .setFolder(folder.id),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              );
            },
            loading: () => const SizedBox.shrink(),
            error: (_, _) => const SizedBox.shrink(),
          ),
          const SizedBox(height: 4),
          Divider(height: 1, color: c.border),

          // Recordings list
          Expanded(
            child: recordingsAsync.when(
              data: (recordings) {
                if (recordings.isEmpty) {
                  return Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SpeechieIconBox(
                            icon: Icons.mic_none_rounded,
                            color: c.accent,
                            backgroundColor: c.accentSoft,
                            size: 48,
                          ),
                          const SizedBox(height: 14),
                          Text(
                            l10n.emptyLibraryTitle,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            l10n.emptyLibrarySubtitle,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 18),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.center,
                            children: [
                              FilledButton.icon(
                                onPressed: widget.onGoToRecord,
                                icon: const Icon(Icons.mic_rounded, size: 17),
                                label: Text(l10n.actionRecord),
                              ),
                              OutlinedButton.icon(
                                onPressed: _importAudioFile,
                                icon: const Icon(
                                  Icons.file_upload_outlined,
                                  size: 17,
                                ),
                                label: Text(l10n.actionImport),
                              ),
                              TextButton.icon(
                                onPressed: _addSampleConversation,
                                icon: const Icon(
                                  Icons.auto_stories_outlined,
                                  size: 17,
                                ),
                                label: Text(l10n.actionNewDemo),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
                  itemCount: recordings.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, index) {
                    final rec = recordings[index];
                    final isSelected = rec.id == selectedId;
                    return _RecordingListTile(
                      recording: rec,
                      dateLabel: _formatDate(rec.createdAt),
                      audioDeletedLabel: l10n.settingsAudioDeletedBadge,
                      selected: isSelected,
                      onTap: () => widget.onOpenRecording(rec.id),
                    );
                  },
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(child: Text('$err')),
            ),
          ),
        ],
      ),
    );
  }
}

class _FolderFilterChip extends StatelessWidget {
  const _FolderFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = SpeechieColors.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? c.accentSoft : c.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? c.accent.withValues(alpha: 0.45) : c.border,
          ),
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? c.accent : c.inkSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _RecordingListTile extends StatefulWidget {
  const _RecordingListTile({
    required this.recording,
    required this.dateLabel,
    required this.audioDeletedLabel,
    required this.selected,
    required this.onTap,
  });

  final Recording recording;
  final String dateLabel;
  final String audioDeletedLabel;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_RecordingListTile> createState() => _RecordingListTileState();
}

class _RecordingListTileState extends State<_RecordingListTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = SpeechieColors.of(context);
    final theme = Theme.of(context);
    final rec = widget.recording;

    final bg = widget.selected
        ? c.accentSoft.withValues(alpha: 0.75)
        : (_hovered ? c.surfaceHover.withValues(alpha: 0.45) : c.surface);
    final border = widget.selected
        ? c.accent.withValues(alpha: 0.55)
        : (_hovered ? c.borderStrong : c.border);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Subtle active accent indicator bar
              AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                width: 3,
                height: 38,
                margin: const EdgeInsets.only(right: 10, top: 2),
                decoration: BoxDecoration(
                  color: widget.selected ? c.accent : Colors.transparent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            rec.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontSize: 13.5,
                              color: c.inkPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          SpeakerNameSyncService.formatTimestamp(
                            rec.durationMs,
                          ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: widget.selected ? c.accent : c.inkMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      widget.dateLabel,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 11.5,
                        color: c.inkMuted,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _TinyMeta(
                          icon: Icons.language_rounded,
                          label: rec.languageCode.toUpperCase(),
                        ),
                        if (rec.speakerCount > 0)
                          _TinyMeta(
                            icon: Icons.people_outline_rounded,
                            label: '${rec.speakerCount}',
                          ),
                        if (rec.summaryCount > 0)
                          _TinyMeta(
                            icon: Icons.auto_awesome_rounded,
                            label: '${rec.summaryCount}',
                            highlight: true,
                          ),
                        if (rec.audioDeleted)
                          _TinyMeta(
                            icon: Icons.volume_off_outlined,
                            label: widget.audioDeletedLabel,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TinyMeta extends StatelessWidget {
  const _TinyMeta({
    required this.icon,
    required this.label,
    this.highlight = false,
  });

  final IconData icon;
  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final c = SpeechieColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: highlight ? c.accentSoft : c.surfaceSubtle,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 11.5,
            color: highlight ? c.accent : c.inkMuted,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: highlight ? c.accent : c.inkSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
