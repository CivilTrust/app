import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../../core/encoding/encoding_utils.dart';
import '../../core/models/identity_evidence.dart';
import '../../core/models/party_signature.dart';
import '../../core/crypto/hash_service.dart';
import '../identity/identity_reader.dart';
import 'party_signer.dart';
import 'pqc_crypto_bridge.dart';
import 'signing_context.dart';

/// Cryptographically verifiable signer supporting Hybrid Post-Quantum
/// (`ML-DSA-65` FIPS 204 via `quantum_crypto` + `Ed25519`) on native platforms,
/// with automatic `Ed25519` fallback on Web/environments without Rust FFI.
class MockPartySigner implements PartySigner {
  MockPartySigner({DateTime Function()? clock, PqcCryptoBridge? pqcBridge})
    : _algorithm = Ed25519(),
      _clock = clock ?? DateTime.now,
      _pqcBridge = pqcBridge ?? createPqcCryptoBridge();

  static const hybridV2Algorithm = 'ML-DSA-65-Ed25519-hybrid-v2';

  final Ed25519 _algorithm;
  final DateTime Function() _clock;
  final PqcCryptoBridge _pqcBridge;
  final _hash = const HashService();
  // Local demo guard only; cross-device/global replay protection needs a trusted
  // challenge issuer/consumer. This set is deliberately NOT an online guarantee.
  final Set<String> _consumedChallenges = {};

  @override
  Future<PartySignature> sign({
    required String role,
    required Uint8List digest,
    required IdentityEvidence identity,
    SigningContext? context,
  }) async {
    if (!identity.acceptedForSigning) {
      throw const IdentityReaderException(
        'Chỉ ký được danh tính tự khai hợp lệ (hoặc dữ liệu mô phỏng cũ); chưa hỗ trợ danh tính xác thực chip.',
        code: IdentityErrorCode.authenticationFailed,
      );
    }
    final signedAt = _clock().toUtc();
    if (context != null) {
      final binding = identity.context;
      if (identity.schemaVersion != 2 ||
          binding == null ||
          binding.role != role ||
          binding.ceremonyId != context.ceremonyId ||
          !binding.isValidAt(signedAt) ||
          identity.readAt.isBefore(binding.issuedAt) ||
          identity.readAt.isAfter(signedAt) ||
          context.agreementId.isEmpty ||
          digest.length != 32) {
        throw const IdentityReaderException(
          'Context danh tính không khớp hoặc đã hết hạn.',
          code: IdentityErrorCode.expired,
        );
      }
      if (!_consumedChallenges.add(binding.challengeId)) {
        throw const IdentityReaderException(
          'Challenge đã được dùng để ký trên thiết bị này.',
          code: IdentityErrorCode.replay,
        );
      }
    } else if (identity.schemaVersion != 1) {
      throw const FormatException(
        'Evidence v2 bắt buộc dùng signing context v2.',
      );
    }
    final keyPair = await _algorithm.newKeyPair();
    final publicKey = await keyPair.extractPublicKey();
    final identityJson = Map<String, dynamic>.from(identity.toJson());
    // Mock identities are used for UI/demo flows across native and web. Keep
    // their signatures on the universally available Ed25519 path so a demo
    // signed on one platform still verifies on another (and on builds where
    // the optional native PQC library is unavailable).
    final usePqcHybrid =
        context != null &&
        identity.assurance != IdentityAssurance.mock &&
        await _pqcBridge.ensureInitialized();
    final pqcKeyPair = usePqcHybrid
        ? await _pqcBridge.generateMlDsa65KeyPair()
        : null;
    final algorithmName = context == null
        ? 'Ed25519-demo-ephemeral'
        : usePqcHybrid
        ? hybridV2Algorithm
        : 'Ed25519-demo-ephemeral-v2';
    final Map<String, dynamic>? envelope = context == null
        ? null
        : {
            'domain': SigningContext.protocol,
            'agreementId': context.agreementId,
            'ceremonyId': context.ceremonyId,
            'role': role,
            'draftDigest': bytesToHex(digest),
            'identityHash': _hash.canonicalObjectHash(identityJson),
            'publicKeyFingerprint': _hash.keccakHex(publicKey.bytes),
            if (pqcKeyPair != null)
              'pqcPublicKeyFingerprint': _hash.keccakHex(pqcKeyPair.publicKey),
            'challenge': identity.context!.toJson(),
            'signedAt': signedAt.toIso8601String(),
            'algorithm': algorithmName,
          };
    final message = envelope == null
        ? digest
        : hexToBytes(_hash.canonicalObjectHash(envelope));
    final signed = await _algorithm.sign(message, keyPair: keyPair);
    final pqcSignature = pqcKeyPair == null
        ? null
        : await _pqcBridge.signMlDsa65(
            message: message,
            secretKey: pqcKeyPair.secretKey,
          );
    return PartySignature(
      role: role,
      algorithm: algorithmName,
      signedDigest: bytesToHex(digest),
      publicKey: base64UrlNoPadding(publicKey.bytes),
      signature: base64UrlNoPadding(signed.bytes),
      signedAt: signedAt,
      identity: identityJson,
      schemaVersion: context == null ? 1 : 2,
      envelope: envelope,
      pqcAlgorithm: pqcKeyPair == null ? null : _pqcBridge.algorithmName,
      pqcPublicKey: pqcKeyPair == null
          ? null
          : base64UrlNoPadding(pqcKeyPair.publicKey),
      pqcSignature: pqcSignature == null
          ? null
          : base64UrlNoPadding(pqcSignature),
    );
  }

  @override
  Future<bool> verify(PartySignature signature) async {
    try {
      Uint8List message;
      if (signature.schemaVersion == 1) {
        if (signature.algorithm != 'Ed25519-demo-ephemeral' ||
            signature.envelope != null) {
          return false;
        }
        message = hexToBytes(signature.signedDigest);
      } else if (signature.schemaVersion == 2) {
        final isHybrid = signature.algorithm == hybridV2Algorithm;
        if (signature.algorithm != 'Ed25519-demo-ephemeral-v2' && !isHybrid) {
          return false;
        }
        if (isHybrid && !signature.isPostQuantumHybrid) return false;
        final evidence = IdentityEvidence.fromJson(signature.identity);
        final binding = evidence.context;
        final envelope = signature.envelope;
        if (evidence.schemaVersion != 2 ||
            !evidence.acceptedForSigning ||
            binding == null ||
            envelope == null ||
            !binding.isValidAt(signature.signedAt) ||
            evidence.readAt.isBefore(binding.issuedAt) ||
            evidence.readAt.isAfter(signature.signedAt) ||
            binding.role != signature.role) {
          return false;
        }
        final expected = <String, dynamic>{
          'domain': SigningContext.protocol,
          'agreementId': envelope['agreementId'],
          'ceremonyId': binding.ceremonyId,
          'role': signature.role,
          'draftDigest': signature.signedDigest,
          'identityHash': _hash.canonicalObjectHash(signature.identity),
          'publicKeyFingerprint': _hash.keccakHex(
            base64UrlDecodeNoPadding(signature.publicKey),
          ),
          if (isHybrid)
            'pqcPublicKeyFingerprint': _hash.keccakHex(
              base64UrlDecodeNoPadding(signature.pqcPublicKey!),
            ),
          'challenge': binding.toJson(),
          'signedAt': signature.signedAt.toUtc().toIso8601String(),
          'algorithm': signature.algorithm,
        };
        if (envelope['agreementId'] is! String ||
            (envelope['agreementId'] as String).isEmpty ||
            canonicalJson(envelope) != canonicalJson(expected)) {
          return false;
        }
        message = hexToBytes(_hash.canonicalObjectHash(envelope));
        // Old mock demo sessions may carry a hybrid signature. Their Ed25519
        // half remains valid; require PQC verification only for non-mock
        // identities.
        if (isHybrid && evidence.assurance != IdentityAssurance.mock) {
          if (signature.pqcAlgorithm != _pqcBridge.algorithmName) return false;
          final pqcOk = await _pqcBridge.verifyMlDsa65(
            message: message,
            signature: base64UrlDecodeNoPadding(signature.pqcSignature!),
            publicKey: base64UrlDecodeNoPadding(signature.pqcPublicKey!),
          );
          if (!pqcOk) return false;
        }
      } else {
        return false;
      }
      final publicKey = SimplePublicKey(
        base64UrlDecodeNoPadding(signature.publicKey),
        type: KeyPairType.ed25519,
      );
      return await _algorithm.verify(
        message,
        signature: Signature(
          base64UrlDecodeNoPadding(signature.signature),
          publicKey: publicKey,
        ),
      );
    } catch (_) {
      return false;
    }
  }
}
