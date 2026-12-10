import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../l10n/app_localizations.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final settings = ref.watch(appSettingsProvider);
    final notifier = ref.read(appSettingsProvider.notifier);
    final caps = ref.watch(nativeBridgeProvider).getCapabilities();

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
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
                  secondary: const Icon(Icons.lock_outline),
                  title: Text(l10n.settingsEncryption),
                  subtitle: Text(
                    l10n.settingsEncryptionHint,
                    style: theme.textTheme.bodySmall,
                  ),
                  value: settings.encryptionEnabled,
                  onChanged: notifier.setEncryptionEnabled,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.developer_board_outlined),
                  title: Text(l10n.nativeCoreStatus),
                  subtitle: Text(
                    caps.libraryLoaded
                        ? 'speechie_core v${caps.version} · Whisper: ${caps.whisperEnabled ? 'ON' : 'stub'} · Sherpa: ${caps.sherpaEnabled ? 'ON' : 'stub'} · Llama: ${caps.llamaEnabled ? 'ON' : 'stub'} · ${caps.gpuSummary}'
                        : 'Native library not loaded (pure-Dart fallback active)',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
