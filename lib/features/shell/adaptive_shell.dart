import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../app/widgets/modern_ui.dart';
import '../../domain/models/recording.dart';
import '../../l10n/app_localizations.dart';
import '../library/library_screen.dart';
import '../models/models_screen.dart';
import '../recorder/recorder_screen.dart';
import '../recording_detail/recording_detail_screen.dart';
import '../settings/settings_screen.dart';

/// Adaptive cross-platform workspace shell:
/// - Wide Desktop (>= 1080px): Full 228px Linear/Notion sidebar + master/detail split view.
/// - Compact Desktop (840–1079px): 72px icon rail + master/detail split view.
/// - Mobile (< 840px): Sleek bottom navigation bar + Android Share Intent receiver.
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
      const allowed = {
        '.wav',
        '.mp3',
        '.m4a',
        '.ogg',
        '.flac',
        '.mp4',
        '.webm',
        '.opus',
        '.aac',
      };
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

  void _cycleThemeMode() {
    final settings = ref.read(appSettingsProvider);
    final notifier = ref.read(appSettingsProvider.notifier);
    final isDarkNow = Theme.of(context).brightness == Brightness.dark;
    if (settings.themeMode == ThemeMode.system) {
      notifier.setThemeMode(isDarkNow ? ThemeMode.light : ThemeMode.dark);
    } else if (settings.themeMode == ThemeMode.dark) {
      notifier.setThemeMode(ThemeMode.light);
    } else {
      notifier.setThemeMode(ThemeMode.dark);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final c = SpeechieColors.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 840;
    final isExpandedSidebar = width >= 1080;
    final selectedId = ref.watch(selectedRecordingIdProvider);

    final destinations = [
      (
        icon: Icons.library_books_outlined,
        active: Icons.library_books_rounded,
        label: l10n.navLibrary,
      ),
      (
        icon: Icons.mic_none_rounded,
        active: Icons.mic_rounded,
        label: l10n.navRecord,
      ),
      (
        icon: Icons.memory_outlined,
        active: Icons.memory_rounded,
        label: l10n.navModels,
      ),
      (
        icon: Icons.tune_outlined,
        active: Icons.tune_rounded,
        label: l10n.navSettings,
      ),
    ];

    Widget bodyContent;
    if (_tabIndex == 0) {
      if (isDesktop) {
        final listWidth = width >= 1360 ? 356.0 : 324.0;
        bodyContent = Row(
          children: [
            SizedBox(
              width: listWidth,
              child: LibraryScreen(
                isSplitPane: true,
                onOpenRecording: (id) =>
                    ref.read(selectedRecordingIdProvider.notifier).select(id),
                onGoToRecord: () => setState(() => _tabIndex = 1),
              ),
            ),
            VerticalDivider(width: 1, thickness: 1, color: c.border),
            Expanded(
              child: Container(
                color: c.surface,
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
            ),
          ],
        );
      } else {
        bodyContent = LibraryScreen(
          isSplitPane: false,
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
          if (!isDesktop) {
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
      backgroundColor: c.canvas,
      body: isDesktop
          ? Row(
              children: [
                _DesktopSidebar(
                  expanded: isExpandedSidebar,
                  selectedIndex: _tabIndex,
                  destinations: destinations,
                  appName: l10n.appName,
                  recordCtaLabel: l10n.actionRecord,
                  onSelect: (i) => setState(() => _tabIndex = i),
                  onQuickRecord: () => setState(() => _tabIndex = 1),
                  onToggleTheme: _cycleThemeMode,
                ),
                VerticalDivider(width: 1, thickness: 1, color: c.border),
                Expanded(child: bodyContent),
              ],
            )
          : bodyContent,
      bottomNavigationBar: isDesktop
          ? null
          : Container(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.border)),
              ),
              child: NavigationBar(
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
                  color: c.accent.withValues(alpha: 0.12),
                  child: Center(
                    child: SpeechieSurface(
                      elevated: true,
                      borderColor: c.accent,
                      radius: 18,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 36,
                        vertical: 28,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SpeechieIconBox(
                            icon: Icons.file_upload_rounded,
                            color: c.accent,
                            backgroundColor: c.accentSoft,
                            size: 52,
                          ),
                          const SizedBox(height: 14),
                          Text(
                            l10n.dropAudioHere,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'WAV · MP3 · M4A · OGG · FLAC · MP4',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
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

class _DesktopSidebar extends StatelessWidget {
  const _DesktopSidebar({
    required this.expanded,
    required this.selectedIndex,
    required this.destinations,
    required this.appName,
    required this.recordCtaLabel,
    required this.onSelect,
    required this.onQuickRecord,
    required this.onToggleTheme,
  });

  final bool expanded;
  final int selectedIndex;
  final List<({IconData icon, IconData active, String label})> destinations;
  final String appName;
  final String recordCtaLabel;
  final ValueChanged<int> onSelect;
  final VoidCallback onQuickRecord;
  final VoidCallback onToggleTheme;

  @override
  Widget build(BuildContext context) {
    final c = SpeechieColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      width: expanded ? 228 : 72,
      color: c.sidebarBg,
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: expanded ? 12 : 10,
            vertical: 14,
          ),
          child: Column(
            crossAxisAlignment:
                expanded ? CrossAxisAlignment.stretch : CrossAxisAlignment.center,
            children: [
              // Brand header
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: expanded ? 6 : 0,
                  vertical: 4,
                ),
                child: Row(
                  mainAxisAlignment: expanded
                      ? MainAxisAlignment.start
                      : MainAxisAlignment.center,
                  children: [
                    const SpeechieBrandMark(size: 30),
                    if (expanded) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              appName,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                                color: c.inkPrimary,
                              ),
                            ),
                            Row(
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: c.success,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  '100% lokaal',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                    color: c.inkMuted,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Primary quick-record CTA
              if (expanded)
                FilledButton.icon(
                  onPressed: onQuickRecord,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  icon: const Icon(Icons.mic_rounded, size: 17),
                  label: Text(recordCtaLabel),
                )
              else
                Tooltip(
                  message: recordCtaLabel,
                  child: FilledButton(
                    onPressed: onQuickRecord,
                    style: FilledButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(44, 42),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: const Icon(Icons.mic_rounded, size: 19),
                  ),
                ),

              const SizedBox(height: 18),
              if (expanded)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                  child: Text(
                    'WERKRUIMTE',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.7,
                      color: c.inkMuted,
                    ),
                  ),
                ),

              // Navigation items
              for (var i = 0; i < destinations.length; i++) ...[
                _SidebarNavItem(
                  expanded: expanded,
                  selected: selectedIndex == i,
                  icon: destinations[i].icon,
                  activeIcon: destinations[i].active,
                  label: destinations[i].label,
                  onTap: () => onSelect(i),
                ),
                const SizedBox(height: 3),
              ],

              const Spacer(),

              // Footer privacy pill + theme switch
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: expanded ? 10 : 0,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: c.border),
                ),
                child: expanded
                    ? Row(
                        children: [
                          Icon(
                            Icons.shield_outlined,
                            size: 16,
                            color: c.success,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Geen cloud',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: c.inkSecondary,
                              ),
                            ),
                          ),
                          Tooltip(
                            message: isDark ? 'Lichte modus' : 'Donkere modus',
                            child: InkWell(
                              onTap: onToggleTheme,
                              borderRadius: BorderRadius.circular(7),
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: Icon(
                                  isDark
                                      ? Icons.light_mode_outlined
                                      : Icons.dark_mode_outlined,
                                  size: 16,
                                  color: c.inkSecondary,
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                    : Center(
                        child: Tooltip(
                          message: isDark ? 'Lichte modus' : 'Donkere modus',
                          child: InkWell(
                            onTap: onToggleTheme,
                            borderRadius: BorderRadius.circular(8),
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Icon(
                                isDark
                                    ? Icons.light_mode_outlined
                                    : Icons.dark_mode_outlined,
                                size: 18,
                                color: c.inkSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarNavItem extends StatefulWidget {
  const _SidebarNavItem({
    required this.expanded,
    required this.selected,
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.onTap,
  });

  final bool expanded;
  final bool selected;
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final VoidCallback onTap;

  @override
  State<_SidebarNavItem> createState() => _SidebarNavItemState();
}

class _SidebarNavItemState extends State<_SidebarNavItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = SpeechieColors.of(context);
    final bg = widget.selected
        ? c.accentSoft
        : (_hovered ? c.surfaceHover.withValues(alpha: 0.55) : Colors.transparent);
    final fg = widget.selected ? c.accent : c.inkSecondary;

    final content = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(9),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: EdgeInsets.symmetric(
            horizontal: widget.expanded ? 10 : 0,
            vertical: 9,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            mainAxisAlignment: widget.expanded
                ? MainAxisAlignment.start
                : MainAxisAlignment.center,
            children: [
              Icon(
                widget.selected ? widget.activeIcon : widget.icon,
                size: 19,
                color: fg,
              ),
              if (widget.expanded) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight:
                          widget.selected ? FontWeight.w600 : FontWeight.w500,
                      color: widget.selected ? c.inkPrimary : c.inkSecondary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (widget.expanded) return content;
    return Tooltip(message: widget.label, child: content);
  }
}

class _DesktopEmptyDetailPane extends StatelessWidget {
  const _DesktopEmptyDetailPane({required this.onRecord});

  final VoidCallback onRecord;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final c = SpeechieColors.of(context);
    final theme = Theme.of(context);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.all(36),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SpeechieBrandMark(size: 52),
              const SizedBox(height: 18),
              SpeechiePill(
                label: l10n.privacyTagline,
                dotColor: c.success,
                foregroundColor: c.success,
                backgroundColor: c.successSoft,
                borderColor: c.success.withValues(alpha: 0.25),
              ),
              const SizedBox(height: 14),
              Text(
                'Selecteer een opname of start een nieuwe',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                l10n.emptyLibrarySubtitle,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: c.inkSecondary,
                ),
              ),
              const SizedBox(height: 22),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: onRecord,
                    icon: const Icon(Icons.mic_rounded, size: 18),
                    label: Text(l10n.actionRecord),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              SpeechieSurface(
                color: c.surfaceSubtle,
                radius: 12,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.drag_indicator_rounded,
                      size: 16,
                      color: c.inkMuted,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Tip: sleep een audio- of videobestand rechtstreeks in dit venster',
                        style: theme.textTheme.bodySmall,
                      ),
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
