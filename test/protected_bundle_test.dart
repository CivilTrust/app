import 'dart:typed_data';

import 'package:civiltrust_app/features/artifacts/protected_bundle.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ProtectedBundleCodec round-trips ZIP bytes and rejects wrong password',
      () async {
    final fakeZip = Uint8List.fromList([0x50, 0x4B, 0x03, 0x04, 1, 2, 3, 4]);
    expect(ProtectedBundleCodec.isProtectedBundle(fakeZip), isFalse);

    final encrypted = await ProtectedBundleCodec.encryptZip(
      fakeZip,
      'strong-pass-123',
      iterations: 10000,
    );
    expect(ProtectedBundleCodec.isProtectedBundle(encrypted), isTrue);

    final decrypted = await ProtectedBundleCodec.decryptZip(
      encrypted,
      'strong-pass-123',
    );
    expect(decrypted, equals(fakeZip));

    expect(
      () => ProtectedBundleCodec.decryptZip(encrypted, 'wrong-password'),
      throwsA(isA<FormatException>()),
    );
  });

  test('ProtectedBundleCodec rejects short passwords', () async {
    expect(
      () => ProtectedBundleCodec.encryptZip(
        Uint8List.fromList([1, 2, 3]),
        'short',
        iterations: 10000,
      ),
      throwsA(isA<FormatException>()),
    );
  });
}
