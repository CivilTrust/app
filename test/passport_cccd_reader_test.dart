import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:civiltrust_app/core/models/identity_profile.dart';
import 'package:civiltrust_app/features/agreements/agreement_validator.dart';
import 'package:civiltrust_app/features/identity/csca_trust_store_loader.dart';
import 'package:civiltrust_app/features/identity/document_reader_parser.dart';
import 'package:civiltrust_app/features/identity/icao_pkd_parser.dart';
import 'package:civiltrust_app/features/identity/identity_form.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'loads bundled ICAO PKD CSCA Master List with Vietnam ePassport CSCA',
    () async {
      final store = await CscaTrustStoreLoader.load();
      expect(store.certificates.length, greaterThanOrEqualTo(900));
      expect(store.countries.length, greaterThanOrEqualTo(100));
      expect(store.hasVietnamEPassportCsca, isTrue);
      expect(
        store.vietnamCertificates.first.subjectDn,
        contains('CSCA ePassport Vietnam'),
      );
    },
  );

  test('parses UN CSCA Master List .ml file when present at repo root', () {
    final mlFile = File('../ICAO_ML_20261013112327.ml');
    if (!mlFile.existsSync()) return;
    final certs = IcaoMasterListParser.parseMasterListCms(
      mlFile.readAsBytesSync(),
    );
    expect(certs.length, greaterThan(500));
    expect(
      certs.any((c) => c.subjectDn.contains('CSCA ePassport Vietnam')),
      isTrue,
    );
  });

  test('parses Vietnamese CCCD front QR for both CCCD and Can Cuoc', () {
    final cccd = DocumentReaderParser.parseAuto(
      '001099012345|012345678|Nguyen Van An|01011990|Nam|So 1 Trang Tien, Hoan Kiem, Ha Noi|15052021',
    );
    expect(cccd.sourceKind, DocumentAutofillSource.cccdQr);
    expect(cccd.documentType, 'cccd');
    expect(cccd.documentNumber, '001099012345');
    expect(cccd.fullName, 'NGUYEN VAN AN');
    expect(cccd.dateOfBirth, '01/01/1990');
    expect(cccd.issuedDate, '15/05/2021');
    expect(cccd.issuedBy, 'Cục Cảnh sát QLHC về TTXH');
    expect(cccd.permanentAddress, 'So 1 Trang Tien, Hoan Kiem, Ha Noi');

    final canCuoc = DocumentReaderParser.parseAuto(
      '001099012345||Tran Thi Binh|02021995|Nữ|Quan 1, TP Ho Chi Minh|10082024',
    );
    expect(canCuoc.documentType, 'can-cuoc');
    expect(canCuoc.issuedBy, 'Bộ Công an');
  });

  test('parses ICAO 9303 TD3 Passport MRZ and validates check digits', () {
    // Standard ICAO 9303 Doc 9303 Part 4 specimen TD3 MRZ:
    const mrz =
        'P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<\n'
        'L898902C36UTO7408122F1204159ZE184226B<<<<<10';
    final parsed = DocumentReaderParser.parseAuto(
      mrz,
      now: DateTime(2026, 12, 9),
    );
    expect(parsed.sourceKind, DocumentAutofillSource.mrzPassport);
    expect(parsed.documentType, 'ho-chieu');
    expect(parsed.documentNumber, 'L898902C3');
    expect(parsed.fullName, 'ERIKSSON ANNA MARIA');
    expect(parsed.dateOfBirth, '12/08/1974');
    expect(parsed.expiryDate, '15/04/2012');
    expect(parsed.issuingCountry, 'UTO');
    expect(parsed.nationality, 'UTO');
    expect(parsed.gender, 'Nữ');
    expect(parsed.checkDigitsValid, isTrue);
    expect(parsed.warnings, isEmpty);
  });

  test('parses ICAO 9303 TD1 CCCD MRZ with 12-digit optional ID', () {
    // 3 lines x 30 chars
    const l1 = 'I<VNM0990123454001099012345<<<';
    const l2 = '9001013M3101018VNM<<<<<<<<<<<8';
    const l3 = 'NGUYEN<<VAN<AN<<<<<<<<<<<<<<<<';
    final parsed = DocumentReaderParser.parseAuto(
      '$l1\n$l2\n$l3',
      now: DateTime(2026, 12, 9),
    );
    expect(parsed.sourceKind, DocumentAutofillSource.mrzCccd);
    expect(parsed.documentType, 'cccd');
    expect(parsed.documentNumber, '001099012345');
    expect(parsed.fullName, 'NGUYEN VAN AN');
    expect(parsed.dateOfBirth, '01/01/1990');
    expect(parsed.issuedBy, 'Cục Cảnh sát QLHC về TTXH');
  });

  test(
    'keeps the full 12-digit CCCD number when optional data has a check digit',
    () {
      const l1 = 'I<VNM0990123459001099012345<<0';
      const l2 = '9001011M3101012VNM<<<<<<<<<<<2';
      const l3 = 'NGUYEN<<VAN<AN<<<<<<<<<<<<<<<<';
      final parsed = DocumentReaderParser.parseMrz(
        '$l1\n$l2\n$l3',
        now: DateTime(2026, 12, 9),
      );
      expect(parsed.documentNumber, '001099012345');
      expect(parsed.mrzBacKey, '099012345990010113101012');
    },
  );

  test('extracts MRZ from EF.DG1 TLV and parses chip JSON', () {
    const mrz88 =
        'P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<'
        'L898902C36UTO7408122F1204159ZE184226B<<<<<10';
    final mrzBytes = ascii.encode(mrz88);
    // Tag 5F 1F, length 58 (88)
    final inner = Uint8List.fromList([
      0x5F,
      0x1F,
      mrzBytes.length,
      ...mrzBytes,
    ]);
    // Tag 61, length 5B (91)
    final dg1 = Uint8List.fromList([0x61, inner.length, ...inner]);

    final payload = jsonEncode({'dg1': base64Encode(dg1)});
    final parsed = DocumentReaderParser.parseAuto(
      payload,
      now: DateTime(2026, 12, 9),
    );
    expect(parsed.sourceKind, DocumentAutofillSource.icaoChipSod);
    expect(parsed.documentType, 'ho-chieu');
    expect(parsed.documentNumber, 'L898902C3');
    expect(parsed.fullName, 'ERIKSSON ANNA MARIA');
  });

  test('IdentityProfile and AgreementValidator support passports', () {
    final validator = AgreementValidator(clock: () => DateTime(2026, 12, 9));
    expect(
      validator.validateDocumentNumber('C1234567', documentType: 'ho-chieu'),
      isNull,
    );
    expect(
      validator.validateDocumentNumber('AB', documentType: 'ho-chieu'),
      isNotNull,
    );
    expect(
      validator.validateIssuedDate('01/06/2010', documentType: 'ho-chieu'),
      isNull,
    );

    final profile = IdentityProfile.create(
      fullName: 'Nguyen Van An',
      dateOfBirth: '01/01/1990',
      documentType: 'ho-chieu',
      documentNumber: 'c1234567',
      issuedDate: '01/06/2022',
      issuedBy: 'Cục Quản lý xuất nhập cảnh',
      permanentAddress: 'So 1 Trang Tien, Ha Noi',
      currentAddress: 'So 1 Trang Tien, Ha Noi',
    );
    expect(profile.documentNumber, 'C1234567');
    expect(profile.documentLabel, 'Hộ chiếu (Passport)');
  });

  testWidgets('IdentityForm autofills fields from CCCD QR modal', (
    tester,
  ) async {
    IdentityProfile? confirmed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: IdentityForm(
              onConfirmed: (p) async {
                confirmed = p;
              },
            ),
          ),
        ),
      ),
    );

    await tester.tap(
      find.text('Điền nhanh từ CCCD / Hộ chiếu (QR · MRZ · Chip)'),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).last,
      '001090012345||NGUYEN VAN AN|01011990|Nam|So 1 Trang Tien, Hoan Kiem, Ha Noi|15052021',
    );
    await tester.tap(find.text('Phân tích & điền'));
    await tester.pumpAndSettle();

    expect(find.text('NGUYEN VAN AN'), findsOneWidget);
    expect(find.text('001090012345'), findsOneWidget);
    expect(find.text('01/01/1990'), findsOneWidget);
    expect(find.text('15/05/2021'), findsOneWidget);
    expect(find.text('So 1 Trang Tien, Hoan Kiem, Ha Noi'), findsOneWidget);
    expect(confirmed, isNull);
  });

  test(
    'extractMrzFromOcrText parses noisy TD3 Passport OCR and builds BAC key',
    () {
      const noisyOcr = '''
PASSPORT / HO CHIEU
P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<
L898902C36UTO7408122F1204159ZE184226B<<<<<10
''';
      final parsed = DocumentReaderParser.extractMrzFromOcrText(
        noisyOcr,
        now: DateTime(2026, 12, 10),
      );
      expect(parsed.checkDigitsValid, isTrue);
      expect(parsed.documentNumber, 'L898902C3');
      expect(parsed.mrzBacKey, 'L898902C3674081221204159');

      final builtPassport = DocumentReaderParser.buildBacKey(
        documentNumber: 'L898902C3',
        birthDate: DateTime(1974, 8, 12),
        expiryDate: DateTime(2012, 4, 15),
      );
      expect(builtPassport, parsed.mrzBacKey);

      final builtCccd = DocumentReaderParser.buildBacKey(
        documentNumber: '001099012345',
        birthDate: DateTime(1990, 1, 1),
        expiryDate: DateTime(2031, 1, 1),
      );
      expect(builtCccd, '099012345990010113101012');
    },
  );

  test('extractMrzFromOcrText recovers TD1 CCCD from noisy OCR with truncated line 3 and O/0 B/8 confusions', () {
    const noisyTd1 = '''
CAN CUOC CONG DAN
1<VNM099O123459OO1O99O12345«««
9OO1O11M31O1O12VNM<<<O
NGUYEN<<VAN<AN
''';
    final parsed = DocumentReaderParser.extractMrzFromOcrText(
      noisyTd1,
      now: DateTime(2026, 12, 9),
    );
    expect(parsed.sourceKind, DocumentAutofillSource.mrzCccd);
    expect(parsed.documentNumber, '001099012345');
    expect(parsed.fullName, 'NGUYEN VAN AN');
    expect(parsed.mrzBacKey, '099012345990010113101012');
    expect(parsed.checkDigitsValid, isTrue);
  });
}
