import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../app/widgets/modern_ui.dart';
import '../../data/catalog/model_catalog.dart';
import '../../domain/models/recording.dart';
import '../../l10n/app_localizations.dart';

class ModelsScreen extends ConsumerStatefulWidget {
  const ModelsScreen({super.key});

  @override
  ConsumerState<ModelsScreen> createState() => _ModelsScreenState();
}

class _ModelsScreenState extends ConsumerState<ModelsScreen> {
  final Map<String, double> _downloadProgress = {};

  Future<void> _downloadModel(LocalModelSpec spec) async {
    setState(() => _downloadProgress[spec.id] = 0.01);
    try {
      final result = await ModelCatalog.downloadModel(
        spec,
        onProgress: (progress) {
          if (mounted) {
            setState(() => _downloadProgress[spec.id] = progress);
          }
        },
      );
      await ref.read(recordingRepositoryProvider).recordInstalledModel(
            id: spec.id,
            name: spec.name,
            kind: spec.kind,
            localPath: result.localPath,
            sizeBytes: result.sizeBytes,
            sha256: result.sha256,
          );
      ref.read(dataRevisionProvider.notifier).bump();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Download mislukt: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _downloadProgress.remove(spec.id));
      }
    }
  }

  Future<void> _importLocalModel() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['bin', 'gguf', 'onnx'],
    );
    final path = picked.isNotEmpty ? picked.first.path : null;
    if (path == null) return;

    final file = File(path);
    final stat = await file.stat();
    final sha = await ModelCatalog.computeFileSha256(path);
    final ext = p.extension(path).toLowerCase();
    final kind = switch (ext) {
      '.gguf' => ModelKind.llmSummarizer,
      '.onnx' => ModelKind.diarizationEmbedding,
      _ => ModelKind.whisperAsr,
    };

    await ref.read(recordingRepositoryProvider).recordInstalledModel(
          id: 'custom-${p.basename(path)}',
          name: p.basename(path),
          kind: kind,
          localPath: path,
          sizeBytes: stat.size,
          sha256: sha,
        );
    ref.read(dataRevisionProvider.notifier).bump();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Model geïmporteerd (${p.basename(path)}, SHA-256: ${sha.substring(0, 12)}…)',
          ),
        ),
      );
    }
  }

  Future<void> _removeModel(LocalModelSpec spec, String? localPath) async {
    if (localPath != null) {
      final f = File(localPath);
      if (await f.exists()) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
    await ref.read(recordingRepositoryProvider).removeInstalledModel(spec.id);
    ref.read(dataRevisionProvider.notifier).bump();
  }

  String _kindTitle(ModelKind kind) {
    return switch (kind) {
      ModelKind.whisperAsr => 'Spraakherkenning (Whisper)',
      ModelKind.diarizationSegmentation ||
      ModelKind.diarizationEmbedding =>
        'Sprekerherkenning (Sherpa-ONNX)',
      ModelKind.llmSummarizer => 'Samenvatten (Lokaal taalmodel)',
    };
  }

  IconData _kindIcon(ModelKind kind) {
    return switch (kind) {
      ModelKind.whisperAsr => Icons.graphic_eq_rounded,
      ModelKind.diarizationSegmentation ||
      ModelKind.diarizationEmbedding =>
        Icons.record_voice_over_outlined,
      ModelKind.llmSummarizer => Icons.auto_awesome_outlined,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final c = SpeechieColors.of(context);
    final theme = Theme.of(context);
    final installedAsync = ref.watch(installedModelsProvider);
    final caps = ref.watch(nativeBridgeProvider).getCapabilities();
    final settings = ref.watch(appSettingsProvider);

    final grouped = <ModelKind, List<LocalModelSpec>>{
      ModelKind.whisperAsr: [],
      ModelKind.diarizationEmbedding: [],
      ModelKind.llmSummarizer: [],
    };
    for (final spec in ModelCatalog.defaultModels) {
      final bucket = spec.kind == ModelKind.diarizationSegmentation
          ? ModelKind.diarizationEmbedding
          : spec.kind;
      grouped[bucket]?.add(spec);
    }

    return Scaffold(
      backgroundColor: c.canvas,
      body: Column(
        children: [
          SpeechiePageHeader(
            title: l10n.modelsTitle,
            subtitle: l10n.modelsSubtitle,
            trailing: OutlinedButton.icon(
              onPressed: _importLocalModel,
              icon: const Icon(Icons.folder_open_outlined, size: 17),
              label: Text(l10n.importLocalModel),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 22),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 960),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Compact engine & hardware overview bar
                      SpeechieSurface(
                        radius: 14,
                        padding: const EdgeInsets.all(16),
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SpeechiePill(
                              dotColor:
                                  caps.libraryLoaded ? c.success : c.warning,
                              foregroundColor:
                                  caps.libraryLoaded ? c.success : c.warning,
                              backgroundColor: caps.libraryLoaded
                                  ? c.successSoft
                                  : c.warningSoft,
                              borderColor:
                                  (caps.libraryLoaded ? c.success : c.warning)
                                      .withValues(alpha: 0.28),
                              label:
                                  '${l10n.nativeCoreStatus}: ${caps.libraryLoaded ? 'v${caps.version}' : 'standby'}',
                            ),
                            SpeechiePill(
                              icon: Icons.memory_rounded,
                              label: 'GPU: ${caps.gpuSummary}',
                            ),
                            SpeechiePill(
                              icon: Icons.tune_rounded,
                              label: 'Profiel: ${settings.selectedProfile.name}',
                            ),
                            SpeechiePill(
                              icon: Icons.verified_user_outlined,
                              label: 'Alleen open-source · 100% offline',
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),

                      installedAsync.when(
                        data: (installed) {
                          return LayoutBuilder(
                            builder: (context, constraints) {
                              final columns =
                                  constraints.maxWidth >= 680 ? 2 : 1;
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  for (final entry in grouped.entries)
                                    if (entry.value.isNotEmpty) ...[
                                      SpeechieSectionHeader(
                                        title: _kindTitle(entry.key),
                                        trailing: Text(
                                          '${entry.value.where((m) => installed.containsKey(m.id)).length}/${entry.value.length} geïnstalleerd',
                                          style: theme.textTheme.bodySmall,
                                        ),
                                      ),
                                      _ResponsiveModelGrid(
                                        columns: columns,
                                        children: entry.value.map((spec) {
                                          final localPath = installed[spec.id];
                                          final isInstalled = localPath != null;
                                          final progress =
                                              _downloadProgress[spec.id];
                                          return _ModelSpecCard(
                                            spec: spec,
                                            icon: _kindIcon(spec.kind),
                                            isInstalled: isInstalled,
                                            progress: progress,
                                            downloadLabel: l10n.modelDownload,
                                            removeLabel: l10n.modelRemove,
                                            onDownload: () =>
                                                _downloadModel(spec),
                                            onRemove: () =>
                                                _removeModel(spec, localPath),
                                          );
                                        }).toList(),
                                      ),
                                      const SizedBox(height: 22),
                                    ],
                                ],
                              );
                            },
                          );
                        },
                        loading: () => const Padding(
                          padding: EdgeInsets.all(40),
                          child: Center(child: CircularProgressIndicator()),
                        ),
                        error: (e, _) => Text('$e'),
                      ),
                    ],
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

class _ResponsiveModelGrid extends StatelessWidget {
  const _ResponsiveModelGrid({
    required this.columns,
    required this.children,
  });

  final int columns;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (columns <= 1) {
      return Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            children[i],
            if (i < children.length - 1) const SizedBox(height: 10),
          ],
        ],
      );
    }

    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += columns) {
      final rowChildren = <Widget>[];
      for (var col = 0; col < columns; col++) {
        if (col > 0) rowChildren.add(const SizedBox(width: 12));
        final idx = i + col;
        if (idx < children.length) {
          rowChildren.add(Expanded(child: children[idx]));
        } else {
          rowChildren.add(const Expanded(child: SizedBox.shrink()));
        }
      }
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: rowChildren,
          ),
        ),
      );
      if (i + columns < children.length) {
        rows.add(const SizedBox(height: 12));
      }
    }
    return Column(children: rows);
  }
}

class _ModelSpecCard extends StatelessWidget {
  const _ModelSpecCard({
    required this.spec,
    required this.icon,
    required this.isInstalled,
    required this.progress,
    required this.downloadLabel,
    required this.removeLabel,
    required this.onDownload,
    required this.onRemove,
  });

  final LocalModelSpec spec;
  final IconData icon;
  final bool isInstalled;
  final double? progress;
  final String downloadLabel;
  final String removeLabel;
  final VoidCallback onDownload;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final c = SpeechieColors.of(context);
    final theme = Theme.of(context);

    return SpeechieSurface(
      radius: 14,
      borderColor: isInstalled ? c.success.withValues(alpha: 0.4) : c.border,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SpeechieIconBox(
                icon: icon,
                color: isInstalled ? c.success : c.accent,
                backgroundColor: isInstalled ? c.successSoft : c.accentSoft,
                size: 36,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      spec.name,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        SpeechiePill(
                          label: ModelCatalog.formatBytes(spec.sizeBytes),
                        ),
                        SpeechiePill(label: spec.license),
                        SpeechiePill(label: spec.profile.name),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (progress != null) ...[
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 6,
                      backgroundColor: c.surfaceSubtle,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '${(progress! * 100).round()}%',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: c.accent,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ] else
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: isInstalled
                        ? SpeechiePill(
                            label: 'Geïnstalleerd',
                            dotColor: c.success,
                            foregroundColor: c.success,
                            backgroundColor: c.successSoft,
                            borderColor: c.success.withValues(alpha: 0.25),
                          )
                        : Text(
                            'Beschikbaar',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                  ),
                ),
                const SizedBox(width: 8),
                if (isInstalled)
                  TextButton.icon(
                    onPressed: onRemove,
                    style: TextButton.styleFrom(foregroundColor: c.danger),
                    icon: const Icon(Icons.delete_outline_rounded, size: 17),
                    label: Text(removeLabel),
                  )
                else
                  FilledButton.icon(
                    onPressed: onDownload,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                    ),
                    icon: const Icon(Icons.download_rounded, size: 17),
                    label: Text(downloadLabel),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
