import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:civiltrust_app/core/models/identity_evidence.dart';
import 'package:civiltrust_app/features/identity/document_reader_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart' as pc;

Uint8List _encodeLength(int len) {
  if (len < 0x80) return Uint8List.fromList([len]);
  if (len <= 0xFF) return Uint8List.fromList([0x81, len]);
  return Uint8List.fromList([0x82, (len >> 8) & 0xFF, len & 0xFF]);
}

Uint8List _tlv(int tag, List<int> value) =>
    Uint8List.fromList([tag, ..._encodeLength(value.length), ...value]);

Uint8List _bigIntToUnsigned(BigInt v) {
  var hex = v.toRadixString(16);
  if (hex.length.isOdd) hex = '0$hex';
  final bytes = <int>[];
  for (var i = 0; i < hex.length; i += 2) {
    bytes.add(int.parse(hex.substring(i, i + 2), radix: 16));
  }
  if (bytes.isEmpty || (bytes[0] & 0x80) != 0) {
    bytes.insert(0, 0);
  }
  return Uint8List.fromList(bytes);
}

Uint8List _buildDg15FromRsa(pc.RSAPublicKey pub) {
  // RSAPublicKey ::= SEQUENCE { modulus INTEGER, publicExponent INTEGER }
  final rsaSeq = _tlv(0x30, [
    ..._tlv(0x02, _bigIntToUnsigned(pub.modulus!)),
    ..._tlv(0x02, _bigIntToUnsigned(pub.exponent!)),
  ]);
  // AlgorithmIdentifier: rsaEncryption (1.2.840.113549.1.1.1) + NULL
  final algId = _tlv(0x30, [
    ..._tlv(0x06, [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01]),
    0x05,
    0x00,
  ]);
  final spki = _tlv(0x30, [...algId, ..._tlv(0x03, [0x00, ...rsaSeq])]);
  return _tlv(0x6F, spki);
}

void main() {
  test('Icao9303ActiveAuthVerifier verifies RSA DG15 signature and rejects wrong challenge', () {
    final keyGen = pc.RSAKeyGenerator();
    final secureRandom = pc.FortunaRandom()
      ..seed(pc.KeyParameter(Uint8List.fromList(List.generate(32, (i) => i + 1))));
    keyGen.init(
      pc.ParametersWithRandom(
        pc.RSAKeyGeneratorParameters(BigInt.from(65537), 1024, 64),
        secureRandom,
      ),
    );
    final pair = keyGen.generateKeyPair();
    final pub = pair.publicKey;
    final priv = pair.privateKey;

    final dg15 = _buildDg15FromRsa(pub);
    final challenge = Uint8List.fromList(
      List.generate(8, (_) => Random(42).nextInt(256)),
    );

    final signer = pc.RSASigner(pc.SHA256Digest(), '0609608648016503040201');
    signer.init(true, pc.PrivateKeyParameter<pc.RSAPrivateKey>(priv));
    final sig = signer.generateSignature(challenge).bytes;

    final ok = Icao9303ActiveAuthVerifier.verify(
      dg15Bytes: dg15,
      challenge8: challenge,
      signature: sig,
    );
    expect(ok.verified, isTrue);

    final badChallenge = Uint8List.fromList([...challenge.sublist(0, 7), challenge[7] ^ 0xFF]);
    final bad = Icao9303ActiveAuthVerifier.verify(
      dg15Bytes: dg15,
      challenge8: badChallenge,
      signature: sig,
    );
    expect(bad.verified, isFalse);
  });

  test('IdentityEvidence accepts icao9303-nfc chipAuthenticated proof', () {
    final evidence = IdentityEvidence(
      source: 'icao9303-nfc',
      displayName: 'NGUYEN VAN AN',
      documentNumberMasked: '********2345',
      readAt: DateTime.utc(2026, 12, 10),
      chipAuthentication: 'active-auth-verified',
      identityCommitment: '0x1234',
      attributes: const {
        'fullName': 'NGUYEN VAN AN',
        'documentNumber': '001090012345',
      },
      schemaVersion: 2,
      assurance: IdentityAssurance.chipAuthenticated,
      proof: {
        'dg1': base64Encode([1, 2, 3]),
        'sod': base64Encode([4, 5, 6]),
      },
    );
    expect(evidence.isChipVerified, isTrue);
    expect(evidence.acceptedForSigning, isTrue);
    expect(evidence.assuranceLabel, contains('ICAO 9303'));
  });
}
