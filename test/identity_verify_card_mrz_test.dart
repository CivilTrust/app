import 'package:civiltrust_app/features/identity/document_reader_parser.dart';
import 'package:civiltrust_app/features/identity/identity_verify_card.dart';
import 'package:civiltrust_app/features/identity/mrz_ocr_service.dart';
import 'package:civiltrust_app/features/identity/mrz_scanner_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeMrzOcrService extends MrzOcrService {
  const _FakeMrzOcrService(this.outcome);
  final MrzScanOutcome outcome;

  @override
  Future<MrzScanOutcome> scanMrz(BuildContext context) async => outcome;
}

DocumentAutofillResult _mrz() => const DocumentAutofillResult(
  sourceKind: DocumentAutofillSource.mrzPassport,
  documentType: 'ho-chieu',
  documentNumber: 'L898902C3',
  fullName: 'ERIKSSON ANNA MARIA',
  dateOfBirth: '12/08/1974',
  expiryDate: '15/04/2032',
  mrzBacKey: 'L898902C36UTO7408122F3204159',
  checkDigitsValid: true,
);

Widget _card({
  required MrzScanOutcome outcome,
  required VoidCallback onVerify,
}) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: IdentityVerifyCard(
        title: 'Xác minh Bên A',
        consent: true,
        onConsentChanged: (_) {},
        onVerify: onVerify,
        ocrService: _FakeMrzOcrService(outcome),
      ),
    ),
  ),
);

void main() {
  testWidgets('a captured MRZ immediately requires the NFC chip scan', (
    tester,
  ) async {
    var verified = 0;
    await tester.pumpWidget(
      _card(
        outcome: MrzScanOutcome.captured(_mrz()),
        onVerify: () => verified++,
      ),
    );

    await tester.tap(find.text('Quét CCCD / Hộ chiếu → chip NFC'));
    await tester.pump();

    expect(verified, 1);
    expect(find.textContaining('Dùng thông tin MRZ'), findsNothing);
    expect(find.textContaining('Đã đọc MRZ:'), findsNothing);
    expect(
      find.textContaining('Đã nhận diện và lưu thông tin giấy tờ'),
      findsOneWidget,
    );
  });

  testWidgets('manual entry exits into the BAC fallback fields', (
    tester,
  ) async {
    await tester.pumpWidget(
      _card(outcome: const MrzScanOutcome.manualEntry(), onVerify: () {}),
    );

    await tester.tap(find.text('Quét CCCD / Hộ chiếu → chip NFC'));
    await tester.pump();

    expect(find.text('Dự phòng: Khóa mở chip (BAC)'), findsOneWidget);
  });
}
