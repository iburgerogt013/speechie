import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/providers.dart';
import 'app/theme.dart';
import 'data/database/speechie_database.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/shell/adaptive_shell.dart';
import 'l10n/app_localizations.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final prefs = await SharedPreferences.getInstance();
  final database = await SpeechieDatabase.open();

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        databaseProvider.overrideWithValue(database),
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
      home: settings.onboardingDone
          ? const AdaptiveShell()
          : const OnboardingScreen(),
    );
  }
}
