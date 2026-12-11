import 'dart:js_interop';
import 'dart:typed_data';

import 'pqc_crypto_bridge.dart';

@JS('civilTrustPqc')
external _JsCivilTrustPqc? get _jsPqc;

extension type _JsCivilTrustPqc._(JSObject _) implements JSObject {
  external _JsPqcKeyPair generateMlDsa65KeyPair();
  external JSUint8Array signMlDsa65(
    JSUint8Array message,
    JSUint8Array secretKey,
  );
  external JSBoolean verifyMlDsa65(
    JSUint8Array message,
    JSUint8Array signature,
    JSUint8Array publicKey,
  );
}

extension type _JsPqcKeyPair._(JSObject _) implements JSObject {
  external JSUint8Array get publicKey;
  external JSUint8Array get secretKey;
}

class WebPqcCryptoBridge implements PqcCryptoBridge {
  @override
  String get algorithmName => 'ML-DSA-65';

  @override
  Future<bool> ensureInitialized() async => _jsPqc != null;

  @override
  Future<PqcKeyPairData> generateMlDsa65KeyPair() async {
    final pqc = _jsPqc;
    if (pqc == null) {
      throw StateError('Web PQC bundle (pqc_ml_dsa65.js) is not loaded.');
    }
    final pair = pqc.generateMlDsa65KeyPair();
    return PqcKeyPairData(
      publicKey: pair.publicKey.toDart,
      secretKey: pair.secretKey.toDart,
    );
  }

  @override
  Future<Uint8List> signMlDsa65({
    required Uint8List message,
    required Uint8List secretKey,
  }) async {
    final pqc = _jsPqc;
    if (pqc == null) {
      throw StateError('Web PQC bundle (pqc_ml_dsa65.js) is not loaded.');
    }
    return pqc.signMlDsa65(message.toJS, secretKey.toJS).toDart;
  }

  /// ML-DSA-65 detached signature length (FIPS 204).
  static const _signatureLength = 3309;

  @override
  Future<bool> verifyMlDsa65({
    required Uint8List message,
    required Uint8List signature,
    required Uint8List publicKey,
  }) async {
    final pqc = _jsPqc;
    if (pqc == null) return false;
    // The native bridge (pqcrypto) returns an *attached* signed message
    // (signature || message), while noble-post-quantum verifies a detached
    // signature. Strip the embedded message so a signature produced on the
    // phone verifies on the web.
    final detached = signature.length > _signatureLength
        ? Uint8List.sublistView(signature, 0, _signatureLength)
        : signature;
    return pqc
        .verifyMlDsa65(message.toJS, detached.toJS, publicKey.toJS)
        .toDart;
  }
}

PqcCryptoBridge createPlatformPqcBridge() => WebPqcCryptoBridge();
