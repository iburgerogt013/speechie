import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/providers.dart';
import 'app/theme.dart';
import 'core/security/app_lock_service.dart';
import 'data/database/speechie_database.dart';
import 'data/repositories/recording_repository.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/security/lock_screen.dart';
import 'features/shell/adaptive_shell.dart';
import 'l10n/app_localizations.dart';
import 'services/storage/audio_retention_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final prefs = await SharedPreferences.getInstance();
  final database = await SpeechieDatabase.open();
  final lockService = AppLockService();
  final repo = RecordingRepository(database);

  if (prefs.getBool('encryption_enabled') ?? false) {
    final dek = await lockService.getOrCreateDataKey();
    repo.configureEncryption(key: dek);
  }

  final retentionPolicy = AudioRetentionPolicy.fromName(
    prefs.getString('audio_retention_policy'),
  );
  if (retentionPolicy != AudioRetentionPolicy.keepForever) {
    await AudioRetentionService.pruneExpiredAudio(
      repo: repo,
      policy: retentionPolicy,
    );
  }

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        databaseProvider.overrideWithValue(database),
        appLockServiceProvider.overrideWithValue(lockService),
        recordingRepositoryProvider.overrideWithValue(repo),
      ],
      child: const SpeechieApp(),
    ),
  );
}

class SpeechieApp extends ConsumerWidget {
  const SpeechieApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final isUnlocked = ref.watch(appUnlockedProvider);
    final lockService = ref.watch(appLockServiceProvider);

    Widget home;
    if (!settings.onboardingDone) {
      home = const OnboardingScreen();
    } else if (settings.appLockEnabled && !isUnlocked) {
      home = LockScreen(
        lockService: lockService,
        biometricsEnabled: settings.biometricsEnabled,
        onUnlocked: () => ref.read(appUnlockedProvider.notifier).unlock(),
      );
    } else {
      home = const AdaptiveShell();
    }

    return MaterialApp(
      title: 'Speechie',
      debugShowCheckedModeBanner: false,
      theme: SpeechieTheme.light(),
      darkTheme: SpeechieTheme.dark(),
      themeMode: settings.themeMode,
      locale: Locale(settings.localeCode),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      home: home,
    );
  }
}
