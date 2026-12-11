import 'package:civiltrust_app/features/identity/mrz_td1_repair.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('repairs a CCCD TD1 MRZ from fragmented OCR lines', () {
    final result = MrzTd1Repair.repair([
      '2I<VNM0990123459001099012345<<<1D',
      '9001011M3101012VNM<<<<<<<<<<<<2J',
      'NGUYEN<<VAN<AN<<<<<<<<<<<<<<<<',
    ]);
    expect(result, isNotNull);
    expect(result!.checkDigitsValid, isTrue);
    expect(result.documentNumber.isNotEmpty, isTrue);
    expect(result.dateOfBirth, '01/01/1990');
    expect(result.expiryDate, isNotEmpty);
    expect(result.mrzBacKey, '099012345990010113101012');
  });

  test('returns null for unrelated OCR text', () {
    expect(MrzTd1Repair.repair(['HELLO WORLD', 'NOT AN MRZ', '12345']), isNull);
  });
}
