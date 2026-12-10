import 'dart:io' show Platform;

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

import 'local_crypto_service.dart';

/// Abstraction over platform-backed key/value secret storage (Keychain,
/// Keystore, Credential Manager, libsecret) for testability and portability.
abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// [SecretStore] backed by [FlutterSecureStorage].
///
/// Gracefully degrades to an ephemeral in-memory fallback when the underlying
/// platform keystore is unavailable (for example, headless Linux sessions
/// without a running Secret Service daemon or unsupported test environments).
class FlutterSecureSecretStore implements SecretStore {
  FlutterSecureSecretStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  final Map<String, String> _fallback = <String, String>{};

  @override
  Future<String?> read(String key) async {
    try {
      final value = await _storage.read(key: key);
      if (value != null) {
        return value;
      }
      return _fallback[key];
    } on PlatformException {
      return _fallback[key];
    } on MissingPluginException {
      return _fallback[key];
    } on UnsupportedError {
      return _fallback[key];
    }
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
      _fallback.remove(key);
    } on PlatformException {
      _fallback[key] = value;
    } on MissingPluginException {
      _fallback[key] = value;
    } on UnsupportedError {
      _fallback[key] = value;
    }
  }

  @override
  Future<void> delete(String key) async {
    _fallback.remove(key);
    try {
      await _storage.delete(key: key);
    } on PlatformException {
      // Ignored: fallback entry has already been removed.
    } on MissingPluginException {
      // Ignored: platform plugin unavailable in this environment.
    } on UnsupportedError {
      // Ignored: platform does not support secure storage.
    }
  }
}

/// Pure in-memory [SecretStore] intended for unit and widget tests.
class InMemorySecretStore implements SecretStore {
  InMemorySecretStore([Map<String, String>? initialValues])
      : _values = Map<String, String>.from(initialValues ?? const {});

  final Map<String, String> _values;

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }

  bool containsKey(String key) => _values.containsKey(key);

  void clear() => _values.clear();
}

/// Abstraction over device biometric authentication (Face ID, Touch ID,
/// Android BiometricPrompt, Windows Hello).
abstract class BiometricAuthenticator {
  Future<bool> isAvailable();
  Future<bool> authenticate({required String localizedReason});
}

/// [BiometricAuthenticator] backed by `local_auth` (`^3.0.2`).
///
/// Gracefully returns `false` on Linux, Web, or devices without enrolled
/// biometrics or missing platform plugins.
class LocalAuthBiometricAuthenticator implements BiometricAuthenticator {
  LocalAuthBiometricAuthenticator({LocalAuthentication? localAuth})
      : _localAuth = localAuth ?? LocalAuthentication();

  final LocalAuthentication _localAuth;

  bool get _isUnsupportedPlatform => kIsWeb || Platform.isLinux;

  @override
  Future<bool> isAvailable() async {
    if (_isUnsupportedPlatform) {
      return false;
    }
    try {
      final isSupported = await _localAuth.isDeviceSupported();
      if (!isSupported) {
        return false;
      }
      final canCheck = await _localAuth.canCheckBiometrics;
      if (!canCheck) {
        return false;
      }
      final enrolled = await _localAuth.getAvailableBiometrics();
      return enrolled.isNotEmpty;
    } on LocalAuthException {
      return false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } on UnsupportedError {
      return false;
    }
  }

  @override
  Future<bool> authenticate({required String localizedReason}) async {
    if (_isUnsupportedPlatform) {
      return false;
    }
    try {
      return await _localAuth.authenticate(
        localizedReason: localizedReason,
        biometricOnly: true,
        persistAcrossBackgrounding: true,
      );
    } on LocalAuthException {
      return false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } on UnsupportedError {
      return false;
    }
  }
}

/// Configurable fake [BiometricAuthenticator] for unit and widget tests.
class FakeBiometricAuthenticator implements BiometricAuthenticator {
  FakeBiometricAuthenticator({
    this.available = true,
    this.shouldSucceed = true,
    this.onAuthenticate,
  });

  bool available;
  bool shouldSucceed;
  Future<bool> Function(String localizedReason)? onAuthenticate;

  int authenticateCallCount = 0;
  String? lastLocalizedReason;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<bool> authenticate({required String localizedReason}) async {
    authenticateCallCount++;
    lastLocalizedReason = localizedReason;
    if (onAuthenticate != null) {
      return onAuthenticate!(localizedReason);
    }
    return available && shouldSucceed;
  }
}

/// Manages Speechie's local data encryption key (DEK), PIN lock lifecycle, and
/// biometric unlock delegation.
class AppLockService {
  AppLockService({
    SecretStore? secretStore,
    BiometricAuthenticator? biometrics,
    LocalCryptoService? crypto,
    int pinHashIterations = LocalCryptoService.defaultPbkdf2Iterations,
  })  : _secretStore = secretStore ?? FlutterSecureSecretStore(),
        _biometrics = biometrics ?? LocalAuthBiometricAuthenticator(),
        _crypto = crypto ?? LocalCryptoService(),
        _pinHashIterations = pinHashIterations {
    if (pinHashIterations <= 0) {
      throw ArgumentError.value(
        pinHashIterations,
        'pinHashIterations',
        'Must be greater than zero.',
      );
    }
  }

  /// Storage key for the Base64-encoded 32-byte AES-256 data encryption key.
  static const String dataKeyStorageKey = 'speechie_dek_v1';

  /// Storage key for the PBKDF2-HMAC-SHA256 PIN hash.
  static const String pinHashStorageKey = 'speechie_pin_hash_v1';

  static const int minPinLength = 4;
  static const int maxPinLength = 12;

  static final RegExp _pinPattern = RegExp(r'^\d{4,12}$');

  final SecretStore _secretStore;
  final BiometricAuthenticator _biometrics;
  final LocalCryptoService _crypto;
  final int _pinHashIterations;

  SecretKey? _cachedDataKey;

  /// Validates that [pin] consists of 4 to 12 ASCII digits (`0-9`).
  static bool isValidPinFormat(String pin) => _pinPattern.hasMatch(pin);

  /// Returns the persisted 32-byte AES-256 data encryption key stored under
  /// `'speechie_dek_v1'`, generating and persisting a new one if none exists.
  Future<SecretKey> getOrCreateDataKey() async {
    final cached = _cachedDataKey;
    if (cached != null) {
      return cached;
    }

    final existing = await _secretStore.read(dataKeyStorageKey);
    if (existing != null && existing.isNotEmpty) {
      try {
        final key = _crypto.secretKeyFromBase64(existing);
        _cachedDataKey = key;
        return key;
      } on LocalCryptoException {
        // Fall through to regenerate if stored key material is corrupt.
      }
    }

    final encodedKey = _crypto.generateDataKeyBase64();
    await _secretStore.write(dataKeyStorageKey, encodedKey);
    final key = _crypto.secretKeyFromBase64(encodedKey);
    _cachedDataKey = key;
    return key;
  }

  /// Returns `true` if a PIN hash is currently stored.
  Future<bool> isPinConfigured() async {
    final stored = await _secretStore.read(pinHashStorageKey);
    return stored != null && stored.isNotEmpty;
  }

  /// Validates and hashes [pin] (4..12 digits) and persists the PBKDF2 hash.
  ///
  /// Throws an [ArgumentError] if [pin] does not match 4..12 ASCII digits.
  Future<void> setPin(String pin) async {
    if (!isValidPinFormat(pin)) {
      throw ArgumentError.value(
        pin,
        'pin',
        'PIN must contain between $minPinLength and $maxPinLength digits.',
      );
    }
    final hash = await _crypto.hashPin(pin, iterations: _pinHashIterations);
    await _secretStore.write(pinHashStorageKey, hash);
  }

  /// Verifies [pin] against the stored PBKDF2 hash.
  ///
  /// Returns `false` if no PIN is configured or if [pin] does not match.
  Future<bool> verifyPin(String pin) async {
    final storedHash = await _secretStore.read(pinHashStorageKey);
    if (storedHash == null || storedHash.isEmpty) {
      return false;
    }
    return _crypto.verifyPin(pin, storedHash);
  }

  /// Removes the configured PIN hash from secret storage.
  Future<void> clearPin() async {
    await _secretStore.delete(pinHashStorageKey);
  }

  /// Returns `true` when device biometric authentication is available.
  Future<bool> canUseBiometrics() => _biometrics.isAvailable();

  /// Prompts the user for biometric authentication when available.
  Future<bool> authenticateWithBiometrics({
    required String localizedReason,
  }) async {
    if (!await canUseBiometrics()) {
      return false;
    }
    return _biometrics.authenticate(localizedReason: localizedReason);
  }
}
