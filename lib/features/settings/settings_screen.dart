import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../app/providers.dart';
import '../../core/security/app_lock_service.dart';
import '../../l10n/app_localizations.dart';
import '../../services/backup/encrypted_backup_service.dart';
import '../../services/storage/audio_retention_service.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _busy = false;
  bool _biometricsAvailable = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final available =
          await ref.read(appLockServiceProvider).canUseBiometrics();
      if (mounted) {
        setState(() => _biometricsAvailable = available);
      }
    });
  }

  Future<void> _toggleEncryption(bool enable) async {
    setState(() => _busy = true);
    try {
      final lockService = ref.read(appLockServiceProvider);
      final repo = ref.read(recordingRepositoryProvider);
      final dek = await lockService.getOrCreateDataKey();
      await repo.migrateEncryption(enable: enable, key: dek);
      await ref.read(appSettingsProvider.notifier).setEncryptionEnabled(enable);
      ref.read(dataRevisionProvider.notifier).bump();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              enable
                  ? 'Lokale AES-256-GCM versleuteling ingeschakeld voor alle opnames.'
                  : 'Lokale versleuteling uitgeschakeld en zoekindex hersteld.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Versleuteling mislukt: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleAppLock(bool enable) async {
    final lockService = ref.read(appLockServiceProvider);
    final notifier = ref.read(appSettingsProvider.notifier);

    if (!enable) {
      await lockService.clearPin();
      await notifier.setAppLockEnabled(false);
      ref.read(appUnlockedProvider.notifier).unlock();
      return;
    }

    final pinController = TextEditingController();
    final confirmController = TextEditingController();
    String? dialogError;

    final confirmedPin = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('PIN-code instellen'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: pinController,
                obscureText: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Nieuwe PIN (4–12 cijfers)',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: confirmController,
                obscureText: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Herhaal PIN',
                ),
              ),
              if (dialogError != null) ...[
                const SizedBox(height: 8),
                Text(
                  dialogError!,
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuleren'),
            ),
            FilledButton(
              onPressed: () {
                final pin = pinController.text.trim();
                final confirm = confirmController.text.trim();
                if (!AppLockService.isValidPinFormat(pin)) {
                  setDialogState(
                    () => dialogError = 'Gebruik 4 tot 12 cijfers.',
                  );
                  return;
                }
                if (pin != confirm) {
                  setDialogState(
                    () => dialogError = 'PIN-codes komen niet overeen.',
                  );
                  return;
                }
                Navigator.pop(ctx, pin);
              },
              child: const Text('Opslaan'),
            ),
          ],
        ),
      ),
    );
    pinController.dispose();
    confirmController.dispose();

    if (confirmedPin != null) {
      await lockService.setPin(confirmedPin);
      await notifier.setAppLockEnabled(true);
      ref.read(appUnlockedProvider.notifier).unlock();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('App-vergrendeling ingeschakeld.')),
        );
      }
    }
  }

  Future<void> _exportEncryptedBackup() async {
    final passCtrl = TextEditingController();
    var includeAudio = false;

    final config = await showDialog<({String passphrase, bool includeAudio})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Versleutelde lokale back-up'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Kies een sterk wachtwoord (AES-256-GCM). Zonder dit wachtwoord kan de back-up niet worden geopend.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: passCtrl,
                obscureText: true,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Wachtwoord',
                ),
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: includeAudio,
                onChanged: (v) =>
                    setDialogState(() => includeAudio = v ?? false),
                title: const Text('Ook originele audiobestanden meenemen'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuleren'),
            ),
            FilledButton(
              onPressed: () {
                if (passCtrl.text.trim().isEmpty) return;
                Navigator.pop(
                  ctx,
                  (passphrase: passCtrl.text, includeAudio: includeAudio),
                );
              },
              child: const Text('Exporteren'),
            ),
          ],
        ),
      ),
    );
    passCtrl.dispose();
    if (config == null) return;

    setState(() => _busy = true);
    try {
      final bytes = await EncryptedBackupService.exportEncryptedBackup(
        repo: ref.read(recordingRepositoryProvider),
        passphrase: config.passphrase,
        includeAudio: config.includeAudio,
      );
      final stamp = DateTime.now()
          .toIso8601String()
          .substring(0, 10)
          .replaceAll('-', '');
      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Versleutelde back-up opslaan',
        fileName: 'speechie_$stamp.speechie-backup.zip',
        bytes: bytes,
      );
      if (savedUri != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Versleutelde back-up opgeslagen: $savedUri')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Back-up exporteren mislukt: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importEncryptedBackup() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['zip'],
    );
    final path = picked.isNotEmpty ? picked.first.path : null;
    if (path == null) return;

    final bytes = await File(path).readAsBytes();
    final info = EncryptedBackupService.inspectArchive(bytes);
    var passphrase = '';

    if (info.isEncrypted && mounted) {
      final passCtrl = TextEditingController();
      final entered = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Back-up ontgrendelen'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Bevat ${info.recordingCount} opname(s)${info.includesAudio ? ' inclusief audio' : ''}.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: passCtrl,
                obscureText: true,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Wachtwoord'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuleren'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, passCtrl.text),
              child: const Text('Importeren'),
            ),
          ],
        ),
      );
      passCtrl.dispose();
      if (entered == null) return;
      passphrase = entered;
    }

    setState(() => _busy = true);
    try {
      final support = await getApplicationSupportDirectory();
      final audioDir = Directory(p.join(support.path, 'recordings'));
      final result = await EncryptedBackupService.importEncryptedBackup(
        repo: ref.read(recordingRepositoryProvider),
        archiveBytes: bytes,
        passphrase: passphrase,
        audioRestoreDir: audioDir,
      );
      ref.read(dataRevisionProvider.notifier).bump();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${result.importedRecordings} opname(s) geïmporteerd '
              '(${result.skippedDuplicates} overgeslagen).',
            ),
          ),
        );
      }
    } on BackupDecryptionException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Onjuist wachtwoord of beschadigde back-up: ${e.message}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Importeren mislukt: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pruneAudio({required bool all}) async {
    final repo = ref.read(recordingRepositoryProvider);
    final policy = ref.read(appSettingsProvider).audioRetentionPolicy;

    final result = all
        ? await AudioRetentionService.pruneAllAudio(repo: repo)
        : await AudioRetentionService.pruneExpiredAudio(
            repo: repo,
            policy: policy,
          );
    ref.read(dataRevisionProvider.notifier).bump();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.prunedCount == 0
                ? 'Geen audiobestanden om op te ruimen.'
                : '${result.prunedCount} audiobestand(en) verwijderd (${result.formattedFreedSize} vrijgemaakt); tekst en samenvattingen zijn bewaard.',
          ),
        ),
      );
    }
  }

  String _retentionLabel(AudioRetentionPolicy policy) {
    switch (policy) {
      case AudioRetentionPolicy.keepForever:
        return 'Altijd bewaren';
      case AudioRetentionPolicy.deleteAfter7Days:
        return 'Na 7 dagen opruimen';
      case AudioRetentionPolicy.deleteAfter30Days:
        return 'Na 30 dagen opruimen';
      case AudioRetentionPolicy.deleteAfter90Days:
        return 'Na 90 dagen opruimen';
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final settings = ref.watch(appSettingsProvider);
    final notifier = ref.read(appSettingsProvider.notifier);
    final caps = ref.watch(nativeBridgeProvider).getCapabilities();
    final storageAsync = ref.watch(audioStorageReportProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (_busy) const LinearProgressIndicator(),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.language),
                  title: Text(l10n.settingsLanguage),
                  trailing: DropdownButton<String>(
                    value: settings.localeCode,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(value: 'nl', child: Text('Nederlands')),
                      DropdownMenuItem(value: 'en', child: Text('English')),
                    ],
                    onChanged: (code) {
                      if (code != null) notifier.setLocale(code);
                    },
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.palette_outlined),
                  title: Text(l10n.settingsTheme),
                  trailing: DropdownButton<ThemeMode>(
                    value: settings.themeMode,
                    underline: const SizedBox.shrink(),
                    items: [
                      DropdownMenuItem(
                        value: ThemeMode.system,
                        child: Text(l10n.themeSystem),
                      ),
                      DropdownMenuItem(
                        value: ThemeMode.light,
                        child: Text(l10n.themeLight),
                      ),
                      DropdownMenuItem(
                        value: ThemeMode.dark,
                        child: Text(l10n.themeDark),
                      ),
                    ],
                    onChanged: (mode) {
                      if (mode != null) notifier.setThemeMode(mode);
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.subtitles_outlined),
                  title: Text(l10n.settingsLiveTranscription),
                  subtitle: Text(
                    l10n.settingsLiveTranscriptionHint,
                    style: theme.textTheme.bodySmall,
                  ),
                  value: settings.liveTranscription,
                  onChanged: notifier.setLiveTranscription,
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.speed_outlined),
                  title: Text(l10n.settingsGpuAcceleration),
                  subtitle: Text(
                    l10n.settingsGpuAccelerationHint,
                    style: theme.textTheme.bodySmall,
                  ),
                  value: settings.gpuAcceleration,
                  onChanged: notifier.setGpuAcceleration,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Text(
                    l10n.settingsSecurityTitle,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.enhanced_encryption_outlined),
                  title: Text(l10n.settingsEncryption),
                  subtitle: Text(
                    'AES-256-GCM at-rest versleuteling met sleutel in OS Keystore.',
                    style: theme.textTheme.bodySmall,
                  ),
                  value: settings.encryptionEnabled,
                  onChanged: _busy ? null : _toggleEncryption,
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.pin_outlined),
                  title: const Text('App-vergrendeling (PIN)'),
                  subtitle: Text(
                    'Vraagt om je lokale PIN-code bij het openen van Speechie.',
                    style: theme.textTheme.bodySmall,
                  ),
                  value: settings.appLockEnabled,
                  onChanged: _busy ? null : _toggleAppLock,
                ),
                if (settings.appLockEnabled && _biometricsAvailable) ...[
                  const Divider(height: 1),
                  SwitchListTile(
                    secondary: const Icon(Icons.fingerprint),
                    title: const Text('Ontgrendelen met biometrie'),
                    subtitle: Text(
                      'Gebruik vingerafdruk, FaceID, Touch ID of Windows Hello.',
                      style: theme.textTheme.bodySmall,
                    ),
                    value: settings.biometricsEnabled,
                    onChanged: notifier.setBiometricsEnabled,
                  ),
                ],
                if (settings.appLockEnabled) ...[
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.lock_outline),
                    title: const Text('Speechie nu vergrendelen'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => ref.read(appUnlockedProvider.notifier).lock(),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Text(
                    'Opslag & Audio-opruiming',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.auto_delete_outlined),
                  title: const Text('Automatisch audio opruimen'),
                  subtitle: Text(
                    'Transcripties, sprekers en samenvattingen blijven altijd bewaard.',
                    style: theme.textTheme.bodySmall,
                  ),
                  trailing: DropdownButton<AudioRetentionPolicy>(
                    value: settings.audioRetentionPolicy,
                    underline: const SizedBox.shrink(),
                    items: AudioRetentionPolicy.values
                        .map(
                          (p) => DropdownMenuItem(
                            value: p,
                            child: Text(_retentionLabel(p)),
                          ),
                        )
                        .toList(),
                    onChanged: (p) {
                      if (p != null) notifier.setAudioRetentionPolicy(p);
                    },
                  ),
                ),
                const Divider(height: 1),
                storageAsync.when(
                  data: (report) => ListTile(
                    leading: const Icon(Icons.storage_outlined),
                    title: Text(
                      'Audiobestanden: ${report.formattedTotalSize} (${report.fileCount})',
                    ),
                    subtitle: Text(
                      report.prunableCount > 0
                          ? '${report.prunableCount} verlopen (${report.formattedPrunableSize} vrij te maken)'
                          : 'Alle bewaarde audio valt binnen je retentiebeleid.',
                      style: theme.textTheme.bodySmall,
                    ),
                    trailing: Wrap(
                      spacing: 6,
                      children: [
                        if (report.prunableCount > 0)
                          TextButton(
                            onPressed: () => _pruneAudio(all: false),
                            child: const Text('Verlopen opruimen'),
                          ),
                        if (report.fileCount > 0)
                          TextButton(
                            onPressed: () => _pruneAudio(all: true),
                            child: const Text('Alles opruimen'),
                          ),
                      ],
                    ),
                  ),
                  loading: () => const ListTile(
                    title: Text('Opslag berekenen…'),
                  ),
                  error: (_, _) => const SizedBox.shrink(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Text(
                    'Versleutelde Lokale Back-up (zonder cloud)',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.archive_outlined),
                  title: const Text('Versleutelde back-up exporteren'),
                  subtitle: Text(
                    'Maak een wachtwoord-versleuteld .speechie-backup.zip archief voor overdracht naar een ander apparaat.',
                    style: theme.textTheme.bodySmall,
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _busy ? null : _exportEncryptedBackup,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.unarchive_outlined),
                  title: const Text('Lokale back-up importeren'),
                  subtitle: Text(
                    'Herstel opnames, sprekers, samenvattingen en mappen uit een .speechie-backup.zip.',
                    style: theme.textTheme.bodySmall,
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _busy ? null : _importEncryptedBackup,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: ListTile(
              leading: const Icon(Icons.developer_board_outlined),
              title: Text(l10n.nativeCoreStatus),
              subtitle: Text(
                caps.libraryLoaded
                    ? 'speechie_core v${caps.version} · Whisper: ${caps.whisperEnabled ? 'ON' : 'stub'} · Sherpa: ${caps.sherpaEnabled ? 'ON' : 'stub'} · Llama: ${caps.llamaEnabled ? 'ON' : 'stub'} · ${caps.gpuSummary}'
                    : 'Native library not loaded (pure-Dart fallback active)',
                style: theme.textTheme.bodySmall,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
