import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../app/widgets/modern_ui.dart';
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
          SnackBar(
            content: Text(
              'Onjuist wachtwoord of beschadigde back-up: ${e.message}',
            ),
          ),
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
    final c = SpeechieColors.of(context);
    final theme = Theme.of(context);
    final settings = ref.watch(appSettingsProvider);
    final notifier = ref.read(appSettingsProvider.notifier);
    final caps = ref.watch(nativeBridgeProvider).getCapabilities();
    final storageAsync = ref.watch(audioStorageReportProvider);

    return Scaffold(
      backgroundColor: c.canvas,
      body: Column(
        children: [
          SpeechiePageHeader(
            title: l10n.settingsTitle,
            subtitle: 'Beheer weergave, lokale AI-prestaties, privacy en back-ups',
            trailing: SpeechiePill(
              label: 'Geen tracking',
              dotColor: c.success,
              foregroundColor: c.success,
              backgroundColor: c.successSoft,
              borderColor: c.success.withValues(alpha: 0.25),
            ),
          ),
          if (_busy) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 22),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SpeechieSectionHeader(title: 'Weergave & Taal'),
                      SpeechieSurface(
                        radius: 14,
                        child: Column(
                          children: [
                            _SettingsRow(
                              icon: Icons.language_rounded,
                              title: l10n.settingsLanguage,
                              trailing: SpeechieDropdownPill<String>(
                                value: settings.localeCode,
                                items: const [
                                  DropdownMenuItem(
                                    value: 'nl',
                                    child: Text('Nederlands'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'en',
                                    child: Text('English'),
                                  ),
                                ],
                                onChanged: (code) {
                                  if (code != null) notifier.setLocale(code);
                                },
                              ),
                            ),
                            Divider(height: 1, color: c.border),
                            _SettingsRow(
                              icon: Icons.palette_outlined,
                              title: l10n.settingsTheme,
                              trailing: SpeechieDropdownPill<ThemeMode>(
                                value: settings.themeMode,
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
                      const SizedBox(height: 22),

                      const SpeechieSectionHeader(title: 'Lokale AI & Prestaties'),
                      SpeechieSurface(
                        radius: 14,
                        child: Column(
                          children: [
                            _SettingsSwitchRow(
                              icon: Icons.subtitles_outlined,
                              title: l10n.settingsLiveTranscription,
                              subtitle: l10n.settingsLiveTranscriptionHint,
                              value: settings.liveTranscription,
                              onChanged: notifier.setLiveTranscription,
                            ),
                            Divider(height: 1, color: c.border),
                            _SettingsSwitchRow(
                              icon: Icons.speed_rounded,
                              title: l10n.settingsGpuAcceleration,
                              subtitle: l10n.settingsGpuAccelerationHint,
                              value: settings.gpuAcceleration,
                              onChanged: notifier.setGpuAcceleration,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),

                      SpeechieSectionHeader(title: l10n.settingsSecurityTitle),
                      SpeechieSurface(
                        radius: 14,
                        child: Column(
                          children: [
                            _SettingsSwitchRow(
                              icon: Icons.enhanced_encryption_outlined,
                              iconColor: c.success,
                              iconBg: c.successSoft,
                              title: l10n.settingsEncryption,
                              subtitle:
                                  'AES-256-GCM at-rest versleuteling met sleutel in OS Keystore.',
                              value: settings.encryptionEnabled,
                              onChanged: _busy ? null : _toggleEncryption,
                            ),
                            Divider(height: 1, color: c.border),
                            _SettingsSwitchRow(
                              icon: Icons.pin_outlined,
                              title: 'App-vergrendeling (PIN)',
                              subtitle:
                                  'Vraagt om je lokale PIN-code bij het openen van Speechie.',
                              value: settings.appLockEnabled,
                              onChanged: _busy ? null : _toggleAppLock,
                            ),
                            if (settings.appLockEnabled &&
                                _biometricsAvailable) ...[
                              Divider(height: 1, color: c.border),
                              _SettingsSwitchRow(
                                icon: Icons.fingerprint_rounded,
                                title: 'Ontgrendelen met biometrie',
                                subtitle:
                                    'Gebruik vingerafdruk, FaceID, Touch ID of Windows Hello.',
                                value: settings.biometricsEnabled,
                                onChanged: notifier.setBiometricsEnabled,
                              ),
                            ],
                            if (settings.appLockEnabled) ...[
                              Divider(height: 1, color: c.border),
                              _SettingsRow(
                                icon: Icons.lock_outline_rounded,
                                title: 'Speechie nu vergrendelen',
                                trailing: Icon(
                                  Icons.chevron_right_rounded,
                                  color: c.inkMuted,
                                ),
                                onTap: () => ref
                                    .read(appUnlockedProvider.notifier)
                                    .lock(),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),

                      const SpeechieSectionHeader(
                        title: 'Opslag & Audio-opruiming',
                      ),
                      SpeechieSurface(
                        radius: 14,
                        child: Column(
                          children: [
                            _SettingsRow(
                              icon: Icons.auto_delete_outlined,
                              title: 'Automatisch audio opruimen',
                              subtitle:
                                  'Transcripties, sprekers en samenvattingen blijven altijd bewaard.',
                              trailing:
                                  SpeechieDropdownPill<AudioRetentionPolicy>(
                                value: settings.audioRetentionPolicy,
                                items: AudioRetentionPolicy.values
                                    .map(
                                      (policy) => DropdownMenuItem(
                                        value: policy,
                                        child: Text(_retentionLabel(policy)),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (policy) {
                                  if (policy != null) {
                                    notifier.setAudioRetentionPolicy(policy);
                                  }
                                },
                              ),
                            ),
                            Divider(height: 1, color: c.border),
                            storageAsync.when(
                              data: (report) => _SettingsRow(
                                icon: Icons.storage_rounded,
                                title:
                                    'Audiobestanden: ${report.formattedTotalSize} (${report.fileCount})',
                                subtitle: report.prunableCount > 0
                                    ? '${report.prunableCount} verlopen (${report.formattedPrunableSize} vrij te maken)'
                                    : 'Alle bewaarde audio valt binnen je retentiebeleid.',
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
                                        style: TextButton.styleFrom(
                                          foregroundColor: c.danger,
                                        ),
                                        child: const Text('Alles opruimen'),
                                      ),
                                  ],
                                ),
                              ),
                              loading: () => const _SettingsRow(
                                icon: Icons.storage_rounded,
                                title: 'Opslag berekenen…',
                              ),
                              error: (_, _) => const SizedBox.shrink(),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),

                      const SpeechieSectionHeader(
                        title: 'Versleutelde Lokale Back-up (zonder cloud)',
                      ),
                      SpeechieSurface(
                        radius: 14,
                        child: Column(
                          children: [
                            _SettingsRow(
                              icon: Icons.archive_outlined,
                              iconColor: c.accent,
                              iconBg: c.accentSoft,
                              title: 'Versleutelde back-up exporteren',
                              subtitle:
                                  'Maak een wachtwoord-versleuteld .speechie-backup.zip archief voor overdracht naar een ander apparaat.',
                              trailing: Icon(
                                Icons.chevron_right_rounded,
                                color: c.inkMuted,
                              ),
                              onTap: _busy ? null : _exportEncryptedBackup,
                            ),
                            Divider(height: 1, color: c.border),
                            _SettingsRow(
                              icon: Icons.unarchive_outlined,
                              title: 'Lokale back-up importeren',
                              subtitle:
                                  'Herstel opnames, sprekers, samenvattingen en mappen uit een .speechie-backup.zip.',
                              trailing: Icon(
                                Icons.chevron_right_rounded,
                                color: c.inkMuted,
                              ),
                              onTap: _busy ? null : _importEncryptedBackup,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),

                      const SpeechieSectionHeader(title: 'Systeem & Engine'),
                      SpeechieSurface(
                        radius: 14,
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            SpeechieIconBox(
                              icon: Icons.developer_board_rounded,
                              color: caps.libraryLoaded ? c.success : c.inkMuted,
                              backgroundColor: caps.libraryLoaded
                                  ? c.successSoft
                                  : c.surfaceSubtle,
                              size: 38,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    l10n.nativeCoreStatus,
                                    style: theme.textTheme.titleSmall,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    caps.libraryLoaded
                                        ? 'speechie_core v${caps.version} · Whisper: ${caps.whisperEnabled ? 'ON' : 'stub'} · Sherpa: ${caps.sherpaEnabled ? 'ON' : 'stub'} · Llama: ${caps.llamaEnabled ? 'ON' : 'stub'} · ${caps.gpuSummary}'
                                        : 'Native library not loaded (pure-Dart fallback active)',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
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

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.iconColor,
    this.iconBg,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? iconColor;
  final Color? iconBg;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isCompactTrailing = trailing is Switch || trailing is Icon;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stackTrailing =
              trailing != null && !isCompactTrailing && constraints.maxWidth < 420;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    SpeechieIconBox(
                      icon: icon,
                      color: iconColor,
                      backgroundColor: iconBg,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: theme.textTheme.titleSmall),
                          if (subtitle != null) ...[
                            const SizedBox(height: 2),
                            Text(subtitle!, style: theme.textTheme.bodySmall),
                          ],
                        ],
                      ),
                    ),
                    if (trailing != null && !stackTrailing) ...[
                      const SizedBox(width: 12),
                      trailing!,
                    ],
                  ],
                ),
                if (stackTrailing) ...[
                  const SizedBox(height: 10),
                  trailing!,
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SettingsSwitchRow extends StatelessWidget {
  const _SettingsSwitchRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.iconColor,
    this.iconBg,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? iconColor;
  final Color? iconBg;

  @override
  Widget build(BuildContext context) {
    return _SettingsRow(
      icon: icon,
      iconColor: iconColor,
      iconBg: iconBg,
      title: title,
      subtitle: subtitle,
      onTap: onChanged != null ? () => onChanged!(!value) : null,
      trailing: Switch(value: value, onChanged: onChanged),
    );
  }
}
