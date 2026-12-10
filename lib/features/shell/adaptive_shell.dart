import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/providers.dart';
import '../../domain/models/recording.dart';
import '../../l10n/app_localizations.dart';
import '../library/library_screen.dart';
import '../models/models_screen.dart';
import '../recorder/recorder_screen.dart';
import '../recording_detail/recording_detail_screen.dart';
import '../settings/settings_screen.dart';

/// Adaptive cross-platform shell:
/// - Desktop (>= 840px): Editorial navigation rail + master/detail split view
///   + drag-and-drop audio import anywhere in the window.
/// - Mobile (< 840px): Compact focus-flow with bottom navigation bar + Android
///   Share Intent receiver.
class AdaptiveShell extends ConsumerStatefulWidget {
  const AdaptiveShell({super.key});

  @override
  ConsumerState<AdaptiveShell> createState() => _AdaptiveShellState();
}

class _AdaptiveShellState extends ConsumerState<AdaptiveShell> {
  int _tabIndex = 0;
  bool _isDragging = false;
  StreamSubscription<List<String>>? _shareSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initAndroidShare());
  }

  @override
  void dispose() {
    _shareSub?.cancel();
    super.dispose();
  }

  Future<void> _initAndroidShare() async {
    final androidPlatform = ref.read(androidPlatformServiceProvider);
    if (!androidPlatform.isSupported) return;

    final initialPaths = await androidPlatform.getInitialSharedAudioPaths();
    if (initialPaths.isNotEmpty && mounted) {
      await _importExternalPaths(initialPaths);
    }

    _shareSub = androidPlatform.sharedAudioPathsStream.listen((paths) {
      if (paths.isNotEmpty && mounted) {
        _importExternalPaths(paths);
      }
    });
  }

  Future<void> _handleDroppedFiles(DropDoneDetails details) async {
    setState(() => _isDragging = false);
    if (details.files.isEmpty) return;
    await _importExternalPaths(details.files.map((f) => f.path).toList());
  }

  Future<void> _importExternalPaths(List<String> paths) async {
    final l10n = AppLocalizations.of(context)!;
    final pipeline = ref.read(aiPipelineProvider);
    final repo = ref.read(recordingRepositoryProvider);
    final settings = ref.read(appSettingsProvider);
    final installed = await repo.listInstalledModelPaths();

    String? lastImportedId;
    for (final path in paths) {
      final ext = p.extension(path).toLowerCase();
      const allowed = {'.wav', '.mp3', '.m4a', '.ogg', '.flac', '.mp4', '.webm', '.opus', '.aac'};
      if (!allowed.contains(ext)) continue;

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
      lastImportedId = result.recording.id;
    }

    if (lastImportedId != null && mounted) {
      ref.read(dataRevisionProvider.notifier).bump();
      ref.read(selectedRecordingIdProvider.notifier).select(lastImportedId);
      setState(() => _tabIndex = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isWide = MediaQuery.sizeOf(context).width >= 840;
    final selectedId = ref.watch(selectedRecordingIdProvider);

    final destinations = [
      (icon: Icons.library_books_outlined, active: Icons.library_books, label: l10n.navLibrary),
      (icon: Icons.mic_none_outlined, active: Icons.mic, label: l10n.navRecord),
      (icon: Icons.memory_outlined, active: Icons.memory, label: l10n.navModels),
      (icon: Icons.tune_outlined, active: Icons.tune, label: l10n.navSettings),
    ];

    Widget bodyContent;
    if (_tabIndex == 0) {
      if (isWide) {
        bodyContent = Row(
          children: [
            SizedBox(
              width: 360,
              child: LibraryScreen(
                onOpenRecording: (id) =>
                    ref.read(selectedRecordingIdProvider.notifier).select(id),
                onGoToRecord: () => setState(() => _tabIndex = 1),
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: selectedId != null
                  ? RecordingDetailScreen(
                      key: ValueKey(selectedId),
                      recordingId: selectedId,
                      embedded: true,
                    )
                  : _DesktopEmptyDetailPane(
                      onRecord: () => setState(() => _tabIndex = 1),
                    ),
            ),
          ],
        );
      } else {
        bodyContent = LibraryScreen(
          onOpenRecording: (id) {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => RecordingDetailScreen(recordingId: id),
              ),
            );
          },
          onGoToRecord: () => setState(() => _tabIndex = 1),
        );
      }
    } else if (_tabIndex == 1) {
      bodyContent = RecorderScreen(
        onRecordingCreated: (id) {
          ref.read(selectedRecordingIdProvider.notifier).select(id);
          setState(() => _tabIndex = 0);
          if (!isWide) {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => RecordingDetailScreen(recordingId: id),
              ),
            );
          }
        },
      );
    } else if (_tabIndex == 2) {
      bodyContent = const ModelsScreen();
    } else {
      bodyContent = const SettingsScreen();
    }

    final scaffold = Scaffold(
      body: isWide
          ? Row(
              children: [
                NavigationRail(
                  selectedIndex: _tabIndex,
                  onDestinationSelected: (i) => setState(() => _tabIndex = i),
                  labelType: NavigationRailLabelType.all,
                  leading: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Column(
                      children: [
                        Icon(
                          Icons.graphic_eq_rounded,
                          size: 28,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          l10n.appName,
                          style: Theme.of(context)
                              .textTheme
                              .labelSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
                  destinations: destinations
                      .map(
                        (d) => NavigationRailDestination(
                          icon: Icon(d.icon),
                          selectedIcon: Icon(d.active),
                          label: Text(d.label),
                        ),
                      )
                      .toList(),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: bodyContent),
              ],
            )
          : bodyContent,
      bottomNavigationBar: isWide
          ? null
          : NavigationBar(
              selectedIndex: _tabIndex,
              onDestinationSelected: (i) => setState(() => _tabIndex = i),
              destinations: destinations
                  .map(
                    (d) => NavigationDestination(
                      icon: Icon(d.icon),
                      selectedIcon: Icon(d.active),
                      label: d.label,
                    ),
                  )
                  .toList(),
            ),
    );

    return DropTarget(
      onDragEntered: (_) => setState(() => _isDragging = true),
      onDragExited: (_) => setState(() => _isDragging = false),
      onDragDone: _handleDroppedFiles,
      child: Stack(
        children: [
          scaffold,
          if (_isDragging)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  color: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.14),
                  child: Center(
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 28,
                          vertical: 20,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.file_upload_outlined,
                              size: 40,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              l10n.dropAudioHere,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DesktopEmptyDetailPane extends StatelessWidget {
  const _DesktopEmptyDetailPane({required this.onRecord});

  final VoidCallback onRecord;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.graphic_eq_rounded,
                size: 48,
                color: theme.colorScheme.primary.withValues(alpha: 0.65),
              ),
              const SizedBox(height: 16),
              Text(
                l10n.privacyTagline,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                l10n.emptyLibrarySubtitle,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.textTheme.bodySmall?.color,
                ),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: onRecord,
                icon: const Icon(Icons.mic),
                label: Text(l10n.actionRecord),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
