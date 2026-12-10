import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/providers.dart';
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final installedAsync = ref.watch(installedModelsProvider);
    final caps = ref.watch(nativeBridgeProvider).getCapabilities();
    final settings = ref.watch(appSettingsProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.modelsTitle)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.shield_outlined,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          l10n.modelsSubtitle,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      Chip(
                        avatar: Icon(
                          caps.libraryLoaded
                              ? Icons.check_circle_outline
                              : Icons.info_outline,
                          size: 16,
                        ),
                        label: Text(
                          '${l10n.nativeCoreStatus}: ${caps.libraryLoaded ? 'v${caps.version}' : 'standby'}',
                        ),
                      ),
                      Chip(label: Text('GPU: ${caps.gpuSummary}')),
                      Chip(
                        label: Text(
                          'Profiel: ${settings.selectedProfile.name}',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _importLocalModel,
            icon: const Icon(Icons.folder_open_outlined),
            label: Text(l10n.importLocalModel),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          const SizedBox(height: 18),
          installedAsync.when(
            data: (installed) {
              return Column(
                children: ModelCatalog.defaultModels.map((spec) {
                  final localPath = installed[spec.id];
                  final isInstalled = localPath != null;
                  final progress = _downloadProgress[spec.id];

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        spec.name,
                                        style: theme.textTheme.titleMedium,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${ModelCatalog.formatBytes(spec.sizeBytes)} · ${spec.license} · ${spec.profile.name}',
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                                if (progress != null)
                                  SizedBox(
                                    width: 84,
                                    child: Text(
                                      '${(progress * 100).round()}%',
                                      textAlign: TextAlign.end,
                                      style: theme.textTheme.titleMedium,
                                    ),
                                  )
                                else if (isInstalled)
                                  TextButton.icon(
                                    onPressed: () =>
                                        _removeModel(spec, localPath),
                                    icon: const Icon(Icons.delete_outline, size: 18),
                                    label: Text(l10n.modelRemove),
                                  )
                                else
                                  FilledButton.tonalIcon(
                                    onPressed: () => _downloadModel(spec),
                                    icon: const Icon(Icons.download_outlined, size: 18),
                                    label: Text(l10n.modelDownload),
                                  ),
                              ],
                            ),
                            if (progress != null) ...[
                              const SizedBox(height: 10),
                              LinearProgressIndicator(value: progress),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              );
            },
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Text('$e'),
          ),
        ],
      ),
    );
  }
}
