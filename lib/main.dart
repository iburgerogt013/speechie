import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/providers.dart';
import 'app/theme.dart';
import 'app/widgets/modern_ui.dart';
import 'core/security/app_lock_service.dart';
import 'data/database/speechie_database.dart';
import 'data/repositories/recording_repository.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/security/lock_screen.dart';
import 'features/shell/adaptive_shell.dart';
import 'l10n/app_localizations.dart';
import 'services/storage/audio_retention_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Render frame 1 immediately so Android/desktop never hang on the OS launch
  // splash screen while local storage initializes (and surface any startup
  // error cleanly with a retry option).
  runApp(const SpeechieBootstrapApp());
}

class _BootstrapBundle {
  const _BootstrapBundle({
    required this.prefs,
    required this.database,
    required this.lockService,
    required this.repo,
  });

  final SharedPreferences prefs;
  final SpeechieDatabase database;
  final AppLockService lockService;
  final RecordingRepository repo;
}

class SpeechieBootstrapApp extends StatefulWidget {
  const SpeechieBootstrapApp({super.key});

  @override
  State<SpeechieBootstrapApp> createState() => _SpeechieBootstrapAppState();
}

class _SpeechieBootstrapAppState extends State<SpeechieBootstrapApp> {
  _BootstrapBundle? _bundle;
  Object? _startupError;

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize() async {
    setState(() {
      _startupError = null;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final database = await SpeechieDatabase.open();
      final lockService = AppLockService();
      final repo = RecordingRepository(database);

      if (prefs.getBool('encryption_enabled') ?? false) {
        try {
          final dek = await lockService.getOrCreateDataKey();
          repo.configureEncryption(key: dek);
        } catch (_) {
          // Keep app usable even if OS keystore is temporarily unavailable.
        }
      }

      final retentionPolicy = AudioRetentionPolicy.fromName(
        prefs.getString('audio_retention_policy'),
      );
      if (retentionPolicy != AudioRetentionPolicy.keepForever) {
        try {
          await AudioRetentionService.pruneExpiredAudio(
            repo: repo,
            policy: retentionPolicy,
          );
        } catch (_) {
          // Non-fatal background cleanup error.
        }
      }

      if (!mounted) return;
      setState(() {
        _bundle = _BootstrapBundle(
          prefs: prefs,
          database: database,
          lockService: lockService,
          repo: repo,
        );
      });
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _startupError = err;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bundle = _bundle;
    if (bundle != null) {
      return ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(bundle.prefs),
          databaseProvider.overrideWithValue(bundle.database),
          appLockServiceProvider.overrideWithValue(bundle.lockService),
          recordingRepositoryProvider.overrideWithValue(bundle.repo),
        ],
        child: const SpeechieApp(),
      );
    }

    return MaterialApp(
      title: 'Speechie',
      debugShowCheckedModeBanner: false,
      theme: SpeechieTheme.light(),
      darkTheme: SpeechieTheme.dark(),
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: _startupError == null
                ? const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SpeechieBrandMark(size: 52),
                      SizedBox(height: 18),
                      SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                      SizedBox(height: 14),
                      Text('Speechie wordt gestart…'),
                    ],
                  )
                : ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: SpeechieSurface(
                      elevated: true,
                      radius: 18,
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.error_outline_rounded, size: 40),
                          const SizedBox(height: 12),
                          const Text(
                            'Kon lokale opslag niet starten',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          SelectableText(
                            '$_startupError',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 18),
                          FilledButton.icon(
                            onPressed: _initialize,
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('Opnieuw proberen'),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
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
