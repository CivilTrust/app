import 'dart:convert';
import 'dart:typed_data';

import 'package:civiltrust_app/features/identity/cccd_dg13_parser.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _dg13({String address = '', String issued = ''}) {
  final bytes = Uint8List(400)..fillRange(0, 400, 0x20);
  void put(int offset, String value) {
    final encoded = utf8.encode(value);
    bytes.setRange(offset, offset + encoded.length, encoded);
  }

  put(193, address);
  put(319, issued);
  return bytes;
}

void main() {
  test('extracts the printed permanent residence from DG13', () {
    final bytes = _dg13(
      address: 'Số 1 Trang Tiền, Hoàn Kiếm, Hà Nội',
      issued: '15/05/2021',
    );
    expect(
      CccdDg13Parser.placeOfResidence(bytes),
      'Số 1 Trang Tiền, Hoàn Kiếm, Hà Nội',
    );
    expect(CccdDg13Parser.issuedDate(bytes), '15/05/2021');
  });

  test(
    'recovers the first character when a card shifts the field by 2 bytes',
    () {
      final bytes = Uint8List(400)..fillRange(0, 400, 0x20);
      final encoded = utf8.encode('Số 11 Nguyễn Trãi, Hà Nội');
      bytes.setRange(191, 191 + encoded.length, encoded);
      expect(
        CccdDg13Parser.placeOfResidence(bytes),
        'Số 11 Nguyễn Trãi, Hà Nội',
      );
    },
  );

  test('ignores short DG13 buffers and malformed issue dates', () {
    expect(CccdDg13Parser.placeOfResidence(Uint8List(100)), isNull);
    final bytes = _dg13(address: 'Hà Nội', issued: 'not-a-date');
    expect(CccdDg13Parser.issuedDate(bytes), isNull);
  });
}
