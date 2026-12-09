import 'dart:convert';
import 'dart:typed_data';

import 'package:civiltrust_app/core/crypto/hash_service.dart';
import 'package:civiltrust_app/core/encoding/encoding_utils.dart';
import 'package:civiltrust_app/core/models/party_signature.dart';
import 'package:civiltrust_app/features/identity/identity_context.dart';
import 'package:civiltrust_app/features/identity/identity_service.dart';
import 'package:civiltrust_app/features/notary/signed_commitment_token.dart';
import 'package:civiltrust_app/features/signing/mock_party_signer.dart';
import 'package:civiltrust_app/features/signing/pqc_crypto_bridge.dart';
import 'package:civiltrust_app/features/signing/signing_context.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeMlDsa65Bridge implements PqcCryptoBridge {
  _FakeMlDsa65Bridge({this.available = true});
  final bool available;
  static const _hash = HashService();

  @override
  String get algorithmName => 'ML-DSA-65';

  @override
  Future<bool> ensureInitialized() async => available;

  @override
  Future<PqcKeyPairData> generateMlDsa65KeyPair() async {
    final sk = Uint8List.fromList(utf8.encode('ml-dsa-65-secret-seed-32bytes!!'));
    final pk = hexToBytes(_hash.keccakHex(sk));
    return PqcKeyPairData(publicKey: pk, secretKey: sk);
  }

  @override
  Future<Uint8List> signMlDsa65({
    required Uint8List message,
    required Uint8List secretKey,
  }) async {
    final pk = hexToBytes(_hash.keccakHex(secretKey));
    return hexToBytes(_hash.keccakHex([...pk, ...message]));
  }

  @override
  Future<bool> verifyMlDsa65({
    required Uint8List message,
    required Uint8List signature,
    required Uint8List publicKey,
  }) async {
    final expected = hexToBytes(_hash.keccakHex([...publicKey, ...message]));
    if (expected.length != signature.length) return false;
    for (var i = 0; i < expected.length; i++) {
      if (expected[i] != signature[i]) return false;
    }
    return true;
  }
}

void main() {
  test('MockPartySigner produces and verifies ML-DSA-65 + Ed25519 hybrid v2',
      () async {
    final signer = MockPartySigner(pqcBridge: _FakeMlDsa65Bridge(available: true));
    final identityService = IdentityService.forMode(IdentityMode.mock);
    final ceremonyId = createIdentityNonce();
    final digest = hexToBytes(
      '0x1111111111111111111111111111111111111111111111111111111111111111',
    );
    final idCtx = IdentityContext.create(
      ceremonyId: ceremonyId,
      role: 'partyA',
    );
    final identity = await identityService.identify(
      context: idCtx,
      consent: true,
    );

    final sig = await signer.sign(
      role: 'partyA',
      digest: digest,
      identity: identity,
      context: SigningContext(
        agreementId: 'ag-pqc-1',
        ceremonyId: ceremonyId,
      ),
    );

    expect(sig.algorithm, MockPartySigner.hybridV2Algorithm);
    expect(sig.isPostQuantumHybrid, isTrue);
    expect(sig.pqcAlgorithm, 'ML-DSA-65');
    expect(await signer.verify(sig), isTrue);

    // Tampering with PQC signature must fail verification.
    final tampered = PartySignature.fromJson({
      ...sig.toJson(),
      'pqcSignature': base64UrlNoPadding(Uint8List(32)),
    });
    expect(await signer.verify(tampered), isFalse);
  });

  test('MockPartySigner falls back to Ed25519-v2 when PQC FFI is unavailable',
      () async {
    final signer = MockPartySigner(
      pqcBridge: _FakeMlDsa65Bridge(available: false),
    );
    final identityService = IdentityService.forMode(IdentityMode.mock);
    final ceremonyId = createIdentityNonce();
    final digest = hexToBytes(
      '0x2222222222222222222222222222222222222222222222222222222222222222',
    );
    final idCtx = IdentityContext.create(
      ceremonyId: ceremonyId,
      role: 'partyA',
    );
    final identity = await identityService.identify(
      context: idCtx,
      consent: true,
    );

    final sig = await signer.sign(
      role: 'partyA',
      digest: digest,
      identity: identity,
      context: SigningContext(
        agreementId: 'ag-pqc-2',
        ceremonyId: ceremonyId,
      ),
    );

    expect(sig.algorithm, 'Ed25519-demo-ephemeral-v2');
    expect(sig.isPostQuantumHybrid, isFalse);
    expect(await signer.verify(sig), isTrue);
  });

  test('SignedCommitmentToken parses version 1.5.0 with pqcAttestation', () {
    final sct = SignedCommitmentToken.fromJson({
      'version': '1.5.0',
      'domain': {
        'name': 'CivilTrustRegistry',
        'version': '1',
        'chainId': 421614,
        'verifyingContract': '0x1234567890123456789012345678901234567890',
      },
      'message': {
        'agreementHash':
            '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        'dateKey': 20261209,
        'timestamp': 1789345000,
        'nonce':
            '0xbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      },
      'signer': '0x1234567890123456789012345678901234567890',
      'signature': '0x${'11' * 65}',
      'pqcAttestation': {
        'algorithm': 'ML-DSA-65',
        'publicKeyCommitment':
            '0xcccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
        'signature': 'base64-sig',
      },
    });
    expect(sct.version, '1.5.0');
    expect(sct.pqcAttestation?['algorithm'], 'ML-DSA-65');
  });
}
