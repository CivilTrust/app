import 'dart:typed_data';

import 'package:quantum_crypto/quantum_crypto.dart';

import 'pqc_crypto_bridge.dart';

class NativePqcCryptoBridge implements PqcCryptoBridge {
  bool _initialized = false;
  bool _failed = false;

  @override
  String get algorithmName => 'ML-DSA-65';

  @override
  Future<bool> ensureInitialized() async {
    if (_initialized) return true;
    if (_failed) return false;
    try {
      await QuantumCrypto.init();
      _initialized = true;
      return true;
    } catch (_) {
      _failed = true;
      return false;
    }
  }

  @override
  Future<PqcKeyPairData> generateMlDsa65KeyPair() async {
    if (!await ensureInitialized()) {
      throw StateError('QuantumCrypto native FFI is not initialized.');
    }
    final pair = await QuantumCrypto.dsa.generateKeyPair(DsaAlgorithm.mlDsa65);
    return PqcKeyPairData(
      publicKey: pair.publicKey,
      secretKey: pair.secretKey,
    );
  }

  @override
  Future<Uint8List> signMlDsa65({
    required Uint8List message,
    required Uint8List secretKey,
  }) async {
    if (!await ensureInitialized()) {
      throw StateError('QuantumCrypto native FFI is not initialized.');
    }
    return QuantumCrypto.dsa.sign(
      algorithm: DsaAlgorithm.mlDsa65,
      message: message,
      secretKey: secretKey,
    );
  }

  @override
  Future<bool> verifyMlDsa65({
    required Uint8List message,
    required Uint8List signature,
    required Uint8List publicKey,
  }) async {
    if (!await ensureInitialized()) {
      return false;
    }
    return QuantumCrypto.dsa.verify(
      algorithm: DsaAlgorithm.mlDsa65,
      message: message,
      signature: signature,
      publicKey: publicKey,
    );
  }
}

PqcCryptoBridge createPlatformPqcBridge() => NativePqcCryptoBridge();
