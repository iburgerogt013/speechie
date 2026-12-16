import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speechie/app/providers.dart';
import 'package:speechie/data/database/speechie_database.dart';
import 'package:speechie/main.dart';

void main() {
  testWidgets('Onboarding -> Library -> Sample conversation -> 7 summary styles',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = await SpeechieDatabase.openInMemory();
    addTearDown(db.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          databaseProvider.overrideWithValue(db),
        ],
        child: const SpeechieApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Onboarding renders Dutch privacy-first welcome + 3 model profiles.
    expect(find.text('Welkom bij Speechie'), findsOneWidget);
    expect(find.text('Licht'), findsOneWidget);
    expect(find.text('Gebalanceerd'), findsOneWidget);
    expect(find.text('Hoge kwaliteit'), findsOneWidget);

    await tester.tap(find.text('Verder naar Speechie'));
    await tester.pumpAndSettle();

    // Library screen shows sample conversation button when empty.
    expect(find.text('Voorbeeldgesprek toevoegen'), findsOneWidget);
    await tester.tap(find.text('Voorbeeldgesprek toevoegen'));
    await tester.pumpAndSettle();

    // Recording detail opens in split view with speakers and transcript.
    expect(find.text('Projectoverleg — Lancering lokale app'), findsWidgets);
    expect(find.text('Spreker 1'), findsWidgets);
    expect(find.text('Spreker 2'), findsWidgets);

    // Switch to Samenvattingen tab and verify all 7 core styles are available.
    await tester.tap(find.textContaining('Samenvattingen'));
    await tester.pumpAndSettle();

    expect(find.text('Kort'), findsWidgets);
    expect(find.text('Kernpunten'), findsOneWidget);
    expect(find.text('Actiepunten'), findsWidgets);
    expect(find.text('Notulen'), findsOneWidget);
    expect(find.text('Eenvoudige taal'), findsOneWidget);
    expect(find.text('Uitgebreid'), findsOneWidget);
    expect(find.text('Eigen opdracht'), findsOneWidget);
  });

  testWidgets('Redesigned workspace renders all 4 tabs cleanly on desktop and mobile',
      (tester) async {
    SharedPreferences.setMockInitialValues({'onboarding_done': true});
    final prefs = await SharedPreferences.getInstance();
    final db = await SpeechieDatabase.openInMemory();
    addTearDown(db.close);

    for (final size in const [Size(1360, 840), Size(390, 844)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            databaseProvider.overrideWithValue(db),
          ],
          child: const SpeechieApp(),
        ),
      );
      await tester.pumpAndSettle();

      for (final tab in const ['Opnemen', 'Modellen', 'Instellingen', 'Opnames']) {
        await tester.tap(find.text(tab).first);
        await tester.pumpAndSettle();
      }
    }
    addTearDown(tester.view.resetPhysicalSize);
  });
}
