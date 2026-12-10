import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Exception thrown when local encryption, decryption, or key decoding fails.
class LocalCryptoException implements Exception {
  const LocalCryptoException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() {
    if (cause == null) {
      return 'LocalCryptoException: $message';
    }
    return 'LocalCryptoException: $message ($cause)';
  }
}

/// Local-first cryptographic primitives for Speechie:
/// - AES-256-GCM authenticated encryption for text and binary payloads
/// - PBKDF2-HMAC-SHA256 key derivation and PIN hashing
/// - Constant-time byte comparison for secret verification
class LocalCryptoService {
  LocalCryptoService({
    Random? random,
    AesGcm? aesGcm,
  })  : _random = random ?? Random.secure(),
        _aesGcm = aesGcm ?? AesGcm.with256bits();

  /// Versioned prefix for encrypted text envelopes.
  static const String envelopePrefix = 'enc:v1:';

  /// Versioned prefix for PBKDF2 PIN hashes.
  static const String pinHashPrefix = 'pbkdf2:v1:';

  /// AES-256 key size in bytes (256 bits).
  static const int keyLengthBytes = 32;

  /// Standard AES-GCM nonce size in bytes (96 bits).
  static const int nonceLengthBytes = 12;

  /// Standard AES-GCM authentication tag (MAC) size in bytes (128 bits).
  static const int macLengthBytes = 16;

  /// Default random salt size for PBKDF2 hashes in bytes (128 bits).
  static const int defaultSaltLengthBytes = 16;

  /// Default PBKDF2-HMAC-SHA256 iteration count.
  static const int defaultPbkdf2Iterations = 120000;

  final Random _random;
  final AesGcm _aesGcm;

  /// Generates 32 cryptographically random bytes suitable for an AES-256 data key.
  Uint8List generateDataKey() => _randomBytes(keyLengthBytes);

  /// Generates a 32-byte cryptographically random data key encoded as Base64.
  String generateDataKeyBase64() => base64Encode(generateDataKey());

  /// Generates cryptographically random salt bytes.
  Uint8List generateSalt({int length = defaultSaltLengthBytes}) {
    if (length <= 0) {
      throw ArgumentError.value(length, 'length', 'Must be greater than zero.');
    }
    return _randomBytes(length);
  }

  /// Decodes a Base64-encoded 32-byte key into a [SecretKey].
  SecretKey secretKeyFromBase64(String encoded) {
    final Uint8List bytes;
    try {
      bytes = base64Decode(encoded);
    } on FormatException catch (e) {
      throw LocalCryptoException('Invalid Base64 data key.', cause: e);
    }
    if (bytes.length != keyLengthBytes) {
      throw LocalCryptoException(
        'Expected a $keyLengthBytes-byte key, got ${bytes.length} bytes.',
      );
    }
    return SecretKey(bytes);
  }

  /// Extracts a 32-byte [SecretKey] and encodes it as Base64.
  Future<String> secretKeyToBase64(SecretKey key) async {
    final bytes = await _validateKey(key);
    return base64Encode(bytes);
  }

  /// Derives a 32-byte [SecretKey] from [passphrase] and [salt] using
  /// PBKDF2-HMAC-SHA256.
  Future<SecretKey> deriveKeyFromPassphrase(
    String passphrase,
    List<int> salt, {
    int iterations = defaultPbkdf2Iterations,
  }) async {
    if (salt.isEmpty) {
      throw ArgumentError.value(salt, 'salt', 'Salt must not be empty.');
    }
    if (iterations <= 0) {
      throw ArgumentError.value(
        iterations,
        'iterations',
        'Iterations must be greater than zero.',
      );
    }

    final pbkdf2 = Pbkdf2.hmacSha256(
      iterations: iterations,
      bits: keyLengthBytes * 8,
    );
    return pbkdf2.deriveKeyFromPassword(
      password: passphrase,
      nonce: salt,
    );
  }

  /// Returns `true` if [value] already carries the versioned encrypted envelope
  /// prefix (`enc:v1:`).
  bool isEncryptedEnvelope(String value) => value.startsWith(envelopePrefix);

  /// Encrypts [plaintext] using AES-256-GCM into a versioned envelope
  /// `'enc:v1:<base64(nonce12 + ciphertext + mac16)>'`.
  ///
  /// Idempotent: if [plaintext] already starts with `'enc:v1:'`, it is returned
  /// unchanged without double-encrypting.
  Future<String> encryptText(String plaintext, SecretKey key) async {
    if (isEncryptedEnvelope(plaintext)) {
      return plaintext;
    }
    final plainBytes = Uint8List.fromList(utf8.encode(plaintext));
    final encrypted = await encryptBytes(plainBytes, key);
    return '$envelopePrefix${base64Encode(encrypted)}';
  }

  /// Decrypts a versioned encrypted text envelope.
  ///
  /// If [value] does not start with `'enc:v1:'`, it is treated as legacy
  /// plaintext and returned unchanged. Otherwise verifies the GCM MAC and
  /// returns the UTF-8 plaintext, throwing [LocalCryptoException] on wrong key,
  /// corruption, or tampering.
  Future<String> decryptText(String value, SecretKey key) async {
    if (!isEncryptedEnvelope(value)) {
      return value;
    }

    final encodedPayload = value.substring(envelopePrefix.length);
    if (encodedPayload.isEmpty) {
      throw const LocalCryptoException('Encrypted envelope payload is empty.');
    }

    final Uint8List payload;
    try {
      payload = base64Decode(encodedPayload);
    } on FormatException catch (e) {
      throw LocalCryptoException(
        'Encrypted envelope is not valid Base64.',
        cause: e,
      );
    }

    final decryptedBytes = await decryptBytes(payload, key);
    try {
      return utf8.decode(decryptedBytes);
    } on FormatException catch (e) {
      throw LocalCryptoException(
        'Decrypted text is not valid UTF-8.',
        cause: e,
      );
    }
  }

  /// Encrypts [plaintext] bytes using AES-256-GCM.
  ///
  /// Output layout: `nonce (12 bytes) || ciphertext (N bytes) || mac (16 bytes)`.
  Future<Uint8List> encryptBytes(Uint8List plaintext, SecretKey key) async {
    await _validateKey(key);
    final nonce = _randomBytes(nonceLengthBytes);
    try {
      final secretBox = await _aesGcm.encrypt(
        plaintext,
        secretKey: key,
        nonce: nonce,
      );
      return secretBox.concatenation();
    } on ArgumentError catch (e) {
      throw LocalCryptoException('AES-256-GCM encryption failed.', cause: e);
    }
  }

  /// Decrypts an AES-256-GCM payload formatted as
  /// `nonce (12 bytes) || ciphertext (N bytes) || mac (16 bytes)`.
  ///
  /// Throws [LocalCryptoException] if the payload is malformed, tampered with,
  /// or decrypted with the wrong key.
  Future<Uint8List> decryptBytes(Uint8List payload, SecretKey key) async {
    if (payload.length < nonceLengthBytes + macLengthBytes) {
      throw LocalCryptoException(
        'Encrypted payload is too short (${payload.length} bytes).',
      );
    }
    await _validateKey(key);

    try {
      final secretBox = SecretBox.fromConcatenation(
        payload,
        nonceLength: nonceLengthBytes,
        macLength: macLengthBytes,
        copy: false,
      );
      final decrypted = await _aesGcm.decrypt(
        secretBox,
        secretKey: key,
      );
      return Uint8List.fromList(decrypted);
    } on SecretBoxAuthenticationError catch (e) {
      throw LocalCryptoException(
        'Decryption authentication failed: wrong key or tampered data.',
        cause: e,
      );
    } on ArgumentError catch (e) {
      throw LocalCryptoException('Invalid encrypted payload or key.', cause: e);
    }
  }

  /// Hashes [pin] with PBKDF2-HMAC-SHA256 and returns the versioned string:
  /// `'pbkdf2:v1:<iterations>:<salt_b64>:<hash_b64>'`.
  Future<String> hashPin(
    String pin, {
    List<int>? salt,
    int iterations = defaultPbkdf2Iterations,
  }) async {
    if (iterations <= 0) {
      throw ArgumentError.value(
        iterations,
        'iterations',
        'Iterations must be greater than zero.',
      );
    }
    final saltBytes = salt != null ? Uint8List.fromList(salt) : generateSalt();
    if (saltBytes.isEmpty) {
      throw ArgumentError.value(salt, 'salt', 'Salt must not be empty.');
    }

    final derivedKey = await deriveKeyFromPassphrase(
      pin,
      saltBytes,
      iterations: iterations,
    );
    final hashBytes = await derivedKey.extractBytes();
    return '$pinHashPrefix$iterations:${base64Encode(saltBytes)}:${base64Encode(hashBytes)}';
  }

  /// Verifies [pin] against a [storedHash] generated by [hashPin] using
  /// constant-time byte comparison.
  Future<bool> verifyPin(String pin, String storedHash) async {
    if (!storedHash.startsWith(pinHashPrefix)) {
      return false;
    }

    final parts = storedHash.split(':');
    if (parts.length != 5 || parts[0] != 'pbkdf2' || parts[1] != 'v1') {
      return false;
    }

    final iterations = int.tryParse(parts[2]);
    if (iterations == null || iterations <= 0) {
      return false;
    }

    final Uint8List saltBytes;
    final Uint8List expectedHash;
    try {
      saltBytes = base64Decode(parts[3]);
      expectedHash = base64Decode(parts[4]);
    } on FormatException {
      return false;
    }

    if (saltBytes.isEmpty || expectedHash.isEmpty) {
      return false;
    }

    final pbkdf2 = Pbkdf2.hmacSha256(
      iterations: iterations,
      bits: expectedHash.length * 8,
    );
    final candidateKey = await pbkdf2.deriveKeyFromPassword(
      password: pin,
      nonce: saltBytes,
    );
    final candidateHash = await candidateKey.extractBytes();
    return constantTimeEquals(candidateHash, expectedHash);
  }

  /// Constant-time comparison for two byte lists of equal length.
  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) {
      return false;
    }
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  Uint8List _randomBytes(int length) {
    final bytes = Uint8List(length);
    for (var i = 0; i < length; i++) {
      bytes[i] = _random.nextInt(256);
    }
    return bytes;
  }

  Future<List<int>> _validateKey(SecretKey key) async {
    final bytes = await key.extractBytes();
    if (bytes.length != keyLengthBytes) {
      throw LocalCryptoException(
        'Expected a $keyLengthBytes-byte AES-256 key, got ${bytes.length} bytes.',
      );
    }
    return bytes;
  }
}
