import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/providers.dart';
import '../../domain/models/recording.dart';
import '../../domain/services/speaker_name_sync.dart';
import '../../l10n/app_localizations.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({
    super.key,
    required this.onOpenRecording,
    required this.onGoToRecord,
  });

  final ValueChanged<String> onOpenRecording;
  final VoidCallback onGoToRecord;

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
      allowedExtensions: const ['wav', 'mp3', 'm4a', 'ogg', 'flac', 'mp4', 'webm'],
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final filter = ref.watch(libraryFilterProvider);
    final foldersAsync = ref.watch(foldersProvider);
    final recordingsAsync = ref.watch(recordingsListProvider);
    final selectedId = ref.watch(selectedRecordingIdProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.navLibrary),
        actions: [
          IconButton(
            tooltip: l10n.actionImport,
            icon: const Icon(Icons.file_upload_outlined),
            onPressed: _importAudioFile,
          ),
          IconButton(
            tooltip: l10n.newFolder,
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: _createFolderDialog,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: TextField(
              controller: _searchController,
              onChanged: (val) =>
                  ref.read(libraryFilterProvider.notifier).setSearchQuery(val),
              decoration: InputDecoration(
                hintText: l10n.searchHint,
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: filter.searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close, size: 18),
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
          foldersAsync.when(
            data: (folders) {
              if (folders.isEmpty) return const SizedBox.shrink();
              return SizedBox(
                height: 40,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    ChoiceChip(
                      label: Text(l10n.allRecordings),
                      selected: filter.folderId == null,
                      onSelected: (_) => ref
                          .read(libraryFilterProvider.notifier)
                          .setFolder(null),
                    ),
                    const SizedBox(width: 8),
                    for (final folder in folders) ...[
                      ChoiceChip(
                        label: Text(folder.name),
                        selected: filter.folderId == folder.id,
                        onSelected: (_) => ref
                            .read(libraryFilterProvider.notifier)
                            .setFolder(folder.id),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              );
            },
            loading: () => const SizedBox.shrink(),
            error: (_, _) => const SizedBox.shrink(),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: recordingsAsync.when(
              data: (recordings) {
                if (recordings.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.mic_none_rounded,
                            size: 44,
                            color: theme.colorScheme.primary.withValues(alpha: 0.6),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            l10n.emptyLibraryTitle,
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
                            spacing: 10,
                            runSpacing: 10,
                            alignment: WrapAlignment.center,
                            children: [
                              FilledButton.icon(
                                onPressed: widget.onGoToRecord,
                                icon: const Icon(Icons.mic),
                                label: Text(l10n.actionRecord),
                              ),
                              OutlinedButton.icon(
                                onPressed: _importAudioFile,
                                icon: const Icon(Icons.file_upload_outlined),
                                label: Text(l10n.actionImport),
                              ),
                              TextButton.icon(
                                onPressed: _addSampleConversation,
                                icon: const Icon(Icons.auto_stories_outlined),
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
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  itemCount: recordings.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final rec = recordings[index];
                    final isSelected = rec.id == selectedId;
                    return InkWell(
                      onTap: () => widget.onOpenRecording(rec.id),
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? theme.colorScheme.primary.withValues(alpha: 0.08)
                              : theme.colorScheme.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isSelected
                                ? theme.colorScheme.primary
                                : theme.dividerColor,
                          ),
                        ),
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
                                    style: theme.textTheme.titleMedium,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  SpeakerNameSyncService.formatTimestamp(
                                    rec.durationMs,
                                  ),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _MiniBadge(
                                  icon: Icons.language,
                                  label: rec.languageCode.toUpperCase(),
                                ),
                                if (rec.speakerCount > 0)
                                  _MiniBadge(
                                    icon: Icons.people_outline,
                                    label: '${rec.speakerCount}',
                                  ),
                                if (rec.summaryCount > 0)
                                  _MiniBadge(
                                    icon: Icons.auto_awesome_outlined,
                                    label: '${rec.summaryCount}',
                                  ),
                                if (rec.audioDeleted)
                                  _MiniBadge(
                                    icon: Icons.volume_off_outlined,
                                    label: l10n.settingsAudioDeletedBadge,
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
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

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: theme.textTheme.bodySmall?.color),
          const SizedBox(width: 4),
          Text(label, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}
