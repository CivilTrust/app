import 'dart:typed_data';

import 'pqc_crypto_bridge_web.dart'
    if (dart.library.io) 'pqc_crypto_bridge_native.dart'
    as impl;

class PqcKeyPairData {
  const PqcKeyPairData({
    required this.publicKey,
    required this.secretKey,
  });

  final Uint8List publicKey;
  final Uint8List secretKey;
}

/// Platform-safe abstraction over `package:quantum_crypto` (Rust FFI).
///
/// On native platforms (Android/iOS/Windows/macOS/Linux), delegates to
/// `QuantumCrypto.dsa` (FIPS 204 ML-DSA-65). On Flutter Web, reports
/// unavailable so Web builds continue working with classical/hybrid fallback.
abstract interface class PqcCryptoBridge {
  String get algorithmName;

  Future<bool> ensureInitialized();

  Future<PqcKeyPairData> generateMlDsa65KeyPair();

  Future<Uint8List> signMlDsa65({
    required Uint8List message,
    required Uint8List secretKey,
  });

  Future<bool> verifyMlDsa65({
    required Uint8List message,
    required Uint8List signature,
    required Uint8List publicKey,
  });
}

PqcCryptoBridge createPqcCryptoBridge() => impl.createPlatformPqcBridge();
