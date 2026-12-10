import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:speechie/app/theme.dart';
import 'package:speechie/core/security/app_lock_service.dart';
import 'package:speechie/core/security/local_crypto_service.dart';
import 'package:speechie/features/security/lock_screen.dart';

void main() {
  group('LocalCryptoService', () {
    late LocalCryptoService crypto;

    setUp(() {
      crypto = LocalCryptoService();
    });

    test('generateDataKey returns unique 32-byte keys and base64 roundtrips',
        () async {
      final key1 = crypto.generateDataKey();
      final key2 = crypto.generateDataKey();

      expect(key1.length, 32);
      expect(key2.length, 32);
      expect(key1, isNot(equals(key2)));

      final b64 = crypto.generateDataKeyBase64();
      final secretKey = crypto.secretKeyFromBase64(b64);
      final encodedBack = await crypto.secretKeyToBase64(secretKey);
      expect(encodedBack, b64);
    });

    test('secretKeyFromBase64 rejects invalid base64 and wrong key length', () {
      expect(
        () => crypto.secretKeyFromBase64('%%%not-base64%%%'),
        throwsA(isA<LocalCryptoException>()),
      );
      expect(
        () => crypto.secretKeyFromBase64(base64Encode(Uint8List(16))),
        throwsA(isA<LocalCryptoException>()),
      );
    });

    test('deriveKeyFromPassphrase derives deterministic 32-byte keys',
        () async {
      final saltA = utf8.encode('speechie-salt-01');
      final saltB = utf8.encode('speechie-salt-02');

      final k1 = await crypto.deriveKeyFromPassphrase(
        'correct horse battery staple',
        saltA,
        iterations: 1000,
      );
      final k2 = await crypto.deriveKeyFromPassphrase(
        'correct horse battery staple',
        saltA,
        iterations: 1000,
      );
      final kDifferentPass = await crypto.deriveKeyFromPassphrase(
        'another passphrase',
        saltA,
        iterations: 1000,
      );
      final kDifferentSalt = await crypto.deriveKeyFromPassphrase(
        'correct horse battery staple',
        saltB,
        iterations: 1000,
      );

      final b1 = await k1.extractBytes();
      final b2 = await k2.extractBytes();
      final bDiffPass = await kDifferentPass.extractBytes();
      final bDiffSalt = await kDifferentSalt.extractBytes();

      expect(b1.length, 32);
      expect(b1, equals(b2));
      expect(b1, isNot(equals(bDiffPass)));
      expect(b1, isNot(equals(bDiffSalt)));
    });

    test('encryptText and decryptText roundtrip UTF-8 with unique nonces',
        () async {
      final key = SecretKey(crypto.generateDataKey());
      const plaintext =
          'Vergadering over privacy — één-op-één notities & actiepunten 🔒\nRegel 2';

      final enc1 = await crypto.encryptText(plaintext, key);
      final enc2 = await crypto.encryptText(plaintext, key);

      expect(enc1, startsWith('enc:v1:'));
      expect(enc2, startsWith('enc:v1:'));
      expect(crypto.isEncryptedEnvelope(enc1), isTrue);
      expect(crypto.isEncryptedEnvelope(plaintext), isFalse);
      expect(enc1, isNot(equals(enc2)));

      expect(await crypto.decryptText(enc1, key), plaintext);
      expect(await crypto.decryptText(enc2, key), plaintext);
    });

    test('encryptText handles empty string and is idempotent on enc:v1:',
        () async {
      final key = SecretKey(crypto.generateDataKey());

      final encryptedEmpty = await crypto.encryptText('', key);
      expect(encryptedEmpty, startsWith('enc:v1:'));
      expect(await crypto.decryptText(encryptedEmpty, key), '');

      final encrypted = await crypto.encryptText('Geheim transcript', key);
      final encryptedAgain = await crypto.encryptText(encrypted, key);
      expect(encryptedAgain, equals(encrypted));
      expect(await crypto.decryptText(encryptedAgain, key), 'Geheim transcript');
    });

    test('decryptText returns non-envelope legacy plaintext unchanged',
        () async {
      final key = SecretKey(crypto.generateDataKey());
      const legacyText = 'Oude onversleutelde samenvatting';
      expect(await crypto.decryptText(legacyText, key), legacyText);
    });

    test('decryptText throws LocalCryptoException on wrong key or tampering',
        () async {
      final key1 = SecretKey(crypto.generateDataKey());
      final key2 = SecretKey(crypto.generateDataKey());
      final encrypted = await crypto.encryptText('Vertrouwelijk bericht', key1);

      await expectLater(
        crypto.decryptText(encrypted, key2),
        throwsA(isA<LocalCryptoException>()),
      );

      // Flip a bit in the MAC (last byte of payload).
      final raw = base64Decode(encrypted.substring('enc:v1:'.length));
      raw[raw.length - 1] ^= 0x01;
      final tamperedMac = 'enc:v1:${base64Encode(raw)}';
      await expectLater(
        crypto.decryptText(tamperedMac, key1),
        throwsA(isA<LocalCryptoException>()),
      );

      // Malformed base64 & empty payload.
      await expectLater(
        crypto.decryptText('enc:v1:!!!invalid!!!', key1),
        throwsA(isA<LocalCryptoException>()),
      );
      await expectLater(
        crypto.decryptText('enc:v1:', key1),
        throwsA(isA<LocalCryptoException>()),
      );
    });

    test('encryptBytes and decryptBytes roundtrip, enforce nonce+MAC layout, '
        'and reject tampering', () async {
      final key = SecretKey(crypto.generateDataKey());
      final otherKey = SecretKey(crypto.generateDataKey());
      final plaintext = Uint8List.fromList(List<int>.generate(256, (i) => i));

      final payload1 = await crypto.encryptBytes(plaintext, key);
      final payload2 = await crypto.encryptBytes(plaintext, key);

      expect(payload1.length, 12 + plaintext.length + 16);
      expect(payload1.sublist(0, 12), isNot(equals(payload2.sublist(0, 12))));

      final decrypted = await crypto.decryptBytes(payload1, key);
      expect(decrypted, equals(plaintext));

      // Empty bytes roundtrip.
      final emptyPayload = await crypto.encryptBytes(Uint8List(0), key);
      expect(emptyPayload.length, 12 + 16);
      expect(await crypto.decryptBytes(emptyPayload, key), isEmpty);

      // Wrong key fails.
      await expectLater(
        crypto.decryptBytes(payload1, otherKey),
        throwsA(isA<LocalCryptoException>()),
      );

      // Tampered ciphertext fails.
      final tamperedCipher = Uint8List.fromList(payload1);
      tamperedCipher[20] ^= 0x80;
      await expectLater(
        crypto.decryptBytes(tamperedCipher, key),
        throwsA(isA<LocalCryptoException>()),
      );

      // Tampered nonce fails.
      final tamperedNonce = Uint8List.fromList(payload1);
      tamperedNonce[0] ^= 0x01;
      await expectLater(
        crypto.decryptBytes(tamperedNonce, key),
        throwsA(isA<LocalCryptoException>()),
      );

      // Too short payload fails.
      await expectLater(
        crypto.decryptBytes(Uint8List(27), key),
        throwsA(isA<LocalCryptoException>()),
      );

      // Wrong key length fails.
      await expectLater(
        crypto.encryptBytes(plaintext, SecretKey(Uint8List(16))),
        throwsA(isA<LocalCryptoException>()),
      );
    });

    test('hashPin uses pbkdf2:v1 with default 120000 iterations and verifies',
        () async {
      final stored = await crypto.hashPin('2468');
      final parts = stored.split(':');

      expect(parts.length, 5);
      expect(parts[0], 'pbkdf2');
      expect(parts[1], 'v1');
      expect(parts[2], '120000');
      expect(base64Decode(parts[3]).length, 16);
      expect(base64Decode(parts[4]).length, 32);

      expect(await crypto.verifyPin('2468', stored), isTrue);
      expect(await crypto.verifyPin('2469', stored), isFalse);
      expect(await crypto.verifyPin('', stored), isFalse);
    });

    test('hashPin randomizes salt and rejects malformed stored hashes',
        () async {
      final h1 = await crypto.hashPin('135790', iterations: 1000);
      final h2 = await crypto.hashPin('135790', iterations: 1000);
      expect(h1, isNot(equals(h2)));
      expect(await crypto.verifyPin('135790', h1), isTrue);
      expect(await crypto.verifyPin('135790', h2), isTrue);

      expect(await crypto.verifyPin('135790', 'invalid'), isFalse);
      expect(await crypto.verifyPin('135790', 'pbkdf2:v2:1000:AA==:BB=='),
          isFalse);
      expect(await crypto.verifyPin('135790', 'pbkdf2:v1:0:AA==:BB=='), isFalse);
      expect(
          await crypto.verifyPin('135790', 'pbkdf2:v1:1000:!!!:!!!'), isFalse);
    });

    test('constantTimeEquals compares byte lists accurately', () {
      expect(LocalCryptoService.constantTimeEquals([1, 2, 3], [1, 2, 3]),
          isTrue);
      expect(LocalCryptoService.constantTimeEquals([1, 2, 3], [1, 2, 4]),
          isFalse);
      expect(LocalCryptoService.constantTimeEquals([1, 2, 3], [1, 2]), isFalse);
      expect(LocalCryptoService.constantTimeEquals([], []), isTrue);
    });
  });

  group('AppLockService', () {
    late InMemorySecretStore secretStore;
    late FakeBiometricAuthenticator biometrics;
    late AppLockService service;

    setUp(() {
      secretStore = InMemorySecretStore();
      biometrics = FakeBiometricAuthenticator(
        available: true,
        shouldSucceed: true,
      );
      service = AppLockService(
        secretStore: secretStore,
        biometrics: biometrics,
        pinHashIterations: 1000,
      );
    });

    test('getOrCreateDataKey creates, persists under speechie_dek_v1, and '
        'reloads across instances', () async {
      expect(await secretStore.read('speechie_dek_v1'), isNull);

      final key1 = await service.getOrCreateDataKey();
      final storedBase64 = await secretStore.read('speechie_dek_v1');
      expect(storedBase64, isNotNull);
      expect(base64Decode(storedBase64!).length, 32);

      // Repeated call on same instance returns same bytes.
      final key2 = await service.getOrCreateDataKey();
      expect(await key2.extractBytes(), equals(await key1.extractBytes()));

      // Fresh service reading same store gets the exact same DEK.
      final reloadedService = AppLockService(
        secretStore: secretStore,
        biometrics: biometrics,
      );
      final key3 = await reloadedService.getOrCreateDataKey();
      expect(await key3.extractBytes(), equals(await key1.extractBytes()));
    });

    test('PIN lifecycle: validation, setPin, verifyPin, clearPin', () async {
      expect(await service.isPinConfigured(), isFalse);
      expect(await service.verifyPin('1234'), isFalse);

      // Invalid PINs rejected.
      await expectLater(service.setPin(''), throwsArgumentError);
      await expectLater(service.setPin('123'), throwsArgumentError);
      await expectLater(service.setPin('1234567890123'), throwsArgumentError);
      await expectLater(service.setPin('12a4'), throwsArgumentError);
      await expectLater(service.setPin(' 1234'), throwsArgumentError);

      // Valid 4-digit PIN.
      await service.setPin('4829');
      expect(await service.isPinConfigured(), isTrue);
      expect(await service.verifyPin('4829'), isTrue);
      expect(await service.verifyPin('0000'), isFalse);

      // Update to 12-digit PIN.
      await service.setPin('123456789012');
      expect(await service.verifyPin('4829'), isFalse);
      expect(await service.verifyPin('123456789012'), isTrue);

      // Clear PIN.
      await service.clearPin();
      expect(await service.isPinConfigured(), isFalse);
      expect(await service.verifyPin('123456789012'), isFalse);
    });

    test('biometric availability and authentication delegation', () async {
      expect(await service.canUseBiometrics(), isTrue);

      final ok = await service.authenticateWithBiometrics(
        localizedReason: 'Ontgrendel Speechie',
      );
      expect(ok, isTrue);
      expect(biometrics.authenticateCallCount, 1);
      expect(biometrics.lastLocalizedReason, 'Ontgrendel Speechie');

      biometrics.shouldSucceed = false;
      expect(
        await service.authenticateWithBiometrics(localizedReason: 'Retry'),
        isFalse,
      );
      expect(biometrics.authenticateCallCount, 2);

      // When unavailable, authenticate is not invoked.
      biometrics.available = false;
      expect(await service.canUseBiometrics(), isFalse);
      expect(
        await service.authenticateWithBiometrics(localizedReason: 'Skip'),
        isFalse,
      );
      expect(biometrics.authenticateCallCount, 2);
    });

    test('LocalAuthBiometricAuthenticator returns false gracefully on Linux',
        () async {
      final localAuthBio = LocalAuthBiometricAuthenticator();
      expect(await localAuthBio.isAvailable(), isFalse);
      expect(
        await localAuthBio.authenticate(localizedReason: 'Test'),
        isFalse,
      );
    });

    test('FlutterSecureSecretStore degrades gracefully without platform plugin',
        () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final store = FlutterSecureSecretStore();
      await store.write('test_key', 'test_value');
      expect(await store.read('test_key'), 'test_value');
      await store.delete('test_key');
      expect(await store.read('test_key'), isNull);
    });
  });

  group('LockScreen widget', () {
    late InMemorySecretStore secretStore;
    late FakeBiometricAuthenticator biometrics;
    late AppLockService lockService;

    setUp(() async {
      secretStore = InMemorySecretStore();
      biometrics = FakeBiometricAuthenticator(
        available: true,
        shouldSucceed: true,
      );
      lockService = AppLockService(
        secretStore: secretStore,
        biometrics: biometrics,
        pinHashIterations: 1000,
      );
      await lockService.setPin('4242');
    });

    Widget buildTestApp({
      required bool biometricsEnabled,
      required VoidCallback onUnlocked,
    }) {
      return MaterialApp(
        theme: SpeechieTheme.light(),
        home: LockScreen(
          lockService: lockService,
          biometricsEnabled: biometricsEnabled,
          onUnlocked: onUnlocked,
        ),
      );
    }

    testWidgets('wrong PIN displays error and does not unlock', (tester) async {
      var unlocked = false;
      await tester.pumpWidget(
        buildTestApp(
          biometricsEnabled: false,
          onUnlocked: () => unlocked = true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Speechie is vergrendeld'), findsOneWidget);
      expect(find.byIcon(Icons.shield_outlined), findsOneWidget);
      expect(find.byKey(LockScreen.biometricButtonKey), findsNothing);

      final textField =
          tester.widget<TextField>(find.byKey(LockScreen.pinFieldKey));
      expect(textField.obscureText, isTrue);
      expect(textField.keyboardType, TextInputType.number);

      await tester.enterText(find.byKey(LockScreen.pinFieldKey), '9999');
      await tester.tap(find.byKey(LockScreen.unlockButtonKey));
      await tester.pumpAndSettle();

      expect(unlocked, isFalse);
      expect(find.byKey(LockScreen.errorTextKey), findsOneWidget);
      expect(
        find.text('Onjuiste pincode. Probeer het opnieuw.'),
        findsOneWidget,
      );
    });

    testWidgets('right PIN calls onUnlocked via button and keyboard submit',
        (tester) async {
      var unlockCount = 0;
      await tester.pumpWidget(
        buildTestApp(
          biometricsEnabled: false,
          onUnlocked: () => unlockCount++,
        ),
      );
      await tester.pumpAndSettle();

      // Submit via Unlock button.
      await tester.enterText(find.byKey(LockScreen.pinFieldKey), '4242');
      await tester.tap(find.byKey(LockScreen.unlockButtonKey));
      await tester.pumpAndSettle();
      expect(unlockCount, 1);

      // Submit via Enter / keyboard done action.
      await tester.enterText(find.byKey(LockScreen.pinFieldKey), '4242');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(unlockCount, 2);
    });

    testWidgets('biometric button appears when enabled & available and unlocks',
        (tester) async {
      var unlocked = false;
      await tester.pumpWidget(
        buildTestApp(
          biometricsEnabled: true,
          onUnlocked: () => unlocked = true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(LockScreen.biometricButtonKey), findsOneWidget);

      await tester.tap(find.byKey(LockScreen.biometricButtonKey));
      await tester.pumpAndSettle();

      expect(unlocked, isTrue);
      expect(biometrics.authenticateCallCount, 1);
    });

    testWidgets('biometric failure shows error and hidden when unavailable',
        (tester) async {
      biometrics.shouldSucceed = false;
      var unlocked = false;
      await tester.pumpWidget(
        buildTestApp(
          biometricsEnabled: true,
          onUnlocked: () => unlocked = true,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(LockScreen.biometricButtonKey));
      await tester.pumpAndSettle();

      expect(unlocked, isFalse);
      expect(find.byKey(LockScreen.errorTextKey), findsOneWidget);

      // When biometrics are unavailable, button is not shown even if enabled.
      biometrics.available = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: SpeechieTheme.light(),
          home: LockScreen(
            key: const ValueKey('unavailable'),
            lockService: lockService,
            biometricsEnabled: true,
            onUnlocked: () => unlocked = true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(LockScreen.biometricButtonKey), findsNothing);
    });
  });
}
