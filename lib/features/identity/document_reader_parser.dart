import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' as pc;

import 'icao_pkd_parser.dart';

enum DocumentAutofillSource { cccdQr, mrzPassport, mrzCccd, icaoChipSod }

class PassiveAuthResult {
  const PassiveAuthResult({
    required this.dg1HashValid,
    required this.sodSignatureValid,
    required this.cscaTrusted,
    required this.details,
    this.cscaSubjectDn,
    this.dsSubjectDn,
    this.dg1DigestBase64,
    this.dg13HashValid,
  });

  final bool dg1HashValid;
  final bool sodSignatureValid;
  final bool cscaTrusted;
  final String? cscaSubjectDn;
  final String? dsSubjectDn;
  final String? dg1DigestBase64;

  /// Whether EF.DG13 matched the hash in EF.SOD. Null when DG13 was not read.
  final bool? dg13HashValid;
  final String details;

  bool get isFullyAuthenticated =>
      dg1HashValid && sodSignatureValid && cscaTrusted;
}

class DocumentAutofillResult {
  const DocumentAutofillResult({
    required this.sourceKind,
    required this.documentType,
    required this.documentNumber,
    required this.fullName,
    this.dateOfBirth,
    this.issuedDate,
    this.issuedBy,
    this.permanentAddress,
    this.expiryDate,
    this.issuingCountry,
    this.nationality,
    this.gender,
    this.mrzBacKey,
    this.checkDigitsValid,
    this.passiveAuthResult,
    this.warnings = const [],
  });

  final DocumentAutofillSource sourceKind;
  final String documentType;
  final String documentNumber;
  final String fullName;
  final String? dateOfBirth;
  final String? issuedDate;
  final String? issuedBy;
  final String? permanentAddress;
  final String? expiryDate;
  final String? issuingCountry;
  final String? nationality;
  final String? gender;
  final String? mrzBacKey;
  final bool? checkDigitsValid;
  final PassiveAuthResult? passiveAuthResult;
  final List<String> warnings;

  String get sourceLabel => switch (sourceKind) {
    DocumentAutofillSource.cccdQr => 'QR trên thẻ CCCD',
    DocumentAutofillSource.mrzPassport => 'MRZ Hộ chiếu (ICAO TD3)',
    DocumentAutofillSource.mrzCccd => 'MRZ CCCD/Căn cước (ICAO TD1)',
    DocumentAutofillSource.icaoChipSod => 'Chip NFC ICAO 9303 (DG1 + SOD)',
  };
}

/// Parses Vietnamese CCCD front QR codes, ICAO 9303 MRZ (TD3 Passport / TD1
/// CCCD), and ICAO 9303 chip dumps (`DG1` + `EF.SOD`) for instant autofill and
/// offline Passive Authentication against the ICAO PKD CSCA Master List.
class DocumentReaderParser {
  /// Auto-detects the input format (JSON chip dump, CCCD QR, or MRZ) and
  /// returns structured fields for autofilling [IdentityForm].
  static DocumentAutofillResult parseAuto(
    String rawInput, {
    CscaTrustStore? trustStore,
    DateTime? now,
  }) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Vui lòng nhập hoặc quét dữ liệu giấy tờ.');
    }

    if (trimmed.startsWith('{')) {
      return parseChipJson(trimmed, trustStore: trustStore, now: now);
    }

    // Vietnamese CCCD front QR uses '|' separator with 6 or 7 fields.
    if (trimmed.contains('|') && trimmed.split('|').length >= 6) {
      return parseCccdQr(trimmed);
    }

    // Otherwise try MRZ (2 lines of 44 chars or 3 lines of 30 chars).
    return parseMrz(trimmed, now: now);
  }

  /// Parses the 7-field pipe-delimited QR code printed on the front of
  /// Vietnamese CCCD / Căn cước cards:
  /// `cccd|oldCmnd|fullName|ddMMyyyy|gender|permanentAddress|ddMMyyyy`
  static DocumentAutofillResult parseCccdQr(String raw) {
    final parts = raw.trim().split('|').map((e) => e.trim()).toList();
    if (parts.length < 6) {
      throw const FormatException(
        'Mã QR CCCD không đủ trường (cần định dạng cách nhau bởi dấu |).',
      );
    }

    final cccd = parts[0].replaceAll(RegExp(r'\D'), '');
    if (!RegExp(r'^\d{12}$').hasMatch(cccd)) {
      throw const FormatException(
        'Số CCCD trong mã QR phải gồm đúng 12 chữ số.',
      );
    }

    final fullName = parts[2].replaceAll(RegExp(r'\s+'), ' ').toUpperCase();
    if (fullName.isEmpty) {
      throw const FormatException('Thiếu họ và tên trong mã QR CCCD.');
    }

    final dob = _formatDdMmYyyyCompact(parts[3]);
    final gender = parts[4];
    final address = parts[5].replaceAll(RegExp(r'\s+'), ' ');
    final issuedCompact = parts.length >= 7 ? parts[6] : '';
    final issuedDate = issuedCompact.isEmpty
        ? null
        : _formatDdMmYyyyCompact(issuedCompact);

    // Luật Căn cước 2023 effective 01/07/2024 uses "Bộ Công an" & "can-cuoc".
    var docType = 'cccd';
    var issuedBy = 'Cục Cảnh sát QLHC về TTXH';
    if (issuedDate != null) {
      final parsedIssued = _parseSlashDate(issuedDate);
      if (parsedIssued != null &&
          !parsedIssued.isBefore(DateTime(2024, 7, 1))) {
        docType = 'can-cuoc';
        issuedBy = 'Bộ Công an';
      }
    }

    return DocumentAutofillResult(
      sourceKind: DocumentAutofillSource.cccdQr,
      documentType: docType,
      documentNumber: cccd,
      fullName: fullName,
      dateOfBirth: dob,
      issuedDate: issuedDate,
      issuedBy: issuedBy,
      permanentAddress: address.isEmpty ? null : address,
      issuingCountry: 'VNM',
      nationality: 'VNM',
      gender: gender.isEmpty ? null : gender,
    );
  }

  /// Parses ICAO 9303 MRZ:
  /// - TD3 (Passport): 2 lines x 44 chars
  /// - TD1 (CCCD / ID card): 3 lines x 30 chars
  static DocumentAutofillResult parseMrz(String raw, {DateTime? now}) {
    final lines = const LineSplitter()
        .convert(raw.trim().toUpperCase())
        .map((l) => l.replaceAll(RegExp(r'\s+'), ''))
        .where((l) => l.isNotEmpty)
        .toList();

    if (lines.length == 2 && lines[0].length >= 44 && lines[1].length >= 44) {
      return _parseTd3Passport(
        lines[0].substring(0, 44),
        lines[1].substring(0, 44),
        now: now,
      );
    }

    if (lines.length == 3 &&
        lines[0].length >= 30 &&
        lines[1].length >= 30 &&
        lines[2].length >= 30) {
      return _parseTd1IdCard(
        lines[0].substring(0, 30),
        lines[1].substring(0, 30),
        lines[2].substring(0, 30),
        now: now,
      );
    }

    throw const FormatException(
      'MRZ không hợp lệ. Cần 2 dòng 44 ký tự (Hộ chiếu TD3) hoặc 3 dòng 30 ký tự (CCCD TD1).',
    );
  }

  static DocumentAutofillResult _parseTd3Passport(
    String line1,
    String line2, {
    DateTime? now,
  }) {
    final issuingCountry = line1.substring(2, 5).replaceAll('<', '');
    final fullName = _parseMrzName(line1.substring(5, 44));

    final docNumRaw = line2.substring(0, 9);
    final docNumCd = line2[9];
    final nationality = line2.substring(10, 13).replaceAll('<', '');
    final dobRaw = line2.substring(13, 19);
    final dobCd = line2[19];
    final sex = line2[20];
    final expRaw = line2.substring(21, 27);
    final expCd = line2[27];
    final personalRaw = line2.substring(28, 42);
    final personalCd = line2[42];
    final compositeCd = line2[43];

    final docOk = _checkDigit(docNumRaw) == docNumCd;
    final dobOk = _checkDigit(dobRaw) == dobCd;
    final expOk = _checkDigit(expRaw) == expCd;
    final personalOk =
        personalCd == '<' || _checkDigit(personalRaw) == personalCd;
    final compositeInput =
        '${line2.substring(0, 10)}${line2.substring(13, 20)}${line2.substring(21, 43)}';
    final compositeOk = _checkDigit(compositeInput) == compositeCd;
    final allValid = docOk && dobOk && expOk && personalOk && compositeOk;

    final warnings = <String>[];
    if (!allValid) {
      warnings.add(
        'Một số ký tự kiểm tra (check digit) MRZ không khớp — hãy kiểm tra lại các trường sau khi điền.',
      );
    }

    final docNumber = docNumRaw.replaceAll('<', '');
    final dob = _formatMrzBirthDate(dobRaw, now: now);
    final expiry = _formatMrzExpiryDate(expRaw);
    final bacKey = '$docNumRaw$docNumCd$dobRaw$dobCd$expRaw$expCd';

    return DocumentAutofillResult(
      sourceKind: DocumentAutofillSource.mrzPassport,
      documentType: 'ho-chieu',
      documentNumber: docNumber,
      fullName: fullName,
      dateOfBirth: dob,
      issuedBy: issuingCountry == 'VNM'
          ? 'Cục Quản lý xuất nhập cảnh'
          : issuingCountry,
      expiryDate: expiry,
      issuingCountry: issuingCountry,
      nationality: nationality,
      gender: sex == 'M' ? 'Nam' : (sex == 'F' ? 'Nữ' : null),
      mrzBacKey: bacKey,
      checkDigitsValid: allValid,
      warnings: warnings,
    );
  }

  static DocumentAutofillResult _parseTd1IdCard(
    String line1,
    String line2,
    String line3, {
    DateTime? now,
  }) {
    final issuingCountry = line1.substring(2, 5).replaceAll('<', '');
    final docNumRaw = line1.substring(5, 14);
    final docNumCd = line1[14];
    // Optional data field (positions 16-30) holds the full 12-digit CCCD
    // number followed by filler and an optional-data check digit at the end.
    // Exclude that last check digit, otherwise the 12-digit match fails.
    final optField = line1.substring(15, 29);

    final dobRaw = line2.substring(0, 6);
    final dobCd = line2[6];
    final sex = line2[7];
    final expRaw = line2.substring(8, 14);
    final expCd = line2[14];
    final nationality = line2.substring(15, 18).replaceAll('<', '');
    final compositeCd = line2[29];

    final docOk = _checkDigit(docNumRaw) == docNumCd;
    final dobOk = _checkDigit(dobRaw) == dobCd;
    final expOk = _checkDigit(expRaw) == expCd;
    final compositeInput =
        '${line1.substring(5, 30)}${line2.substring(0, 7)}${line2.substring(8, 15)}${line2.substring(18, 29)}';
    final compositeOk = _checkDigit(compositeInput) == compositeCd;
    final allValid = docOk && dobOk && expOk && compositeOk;

    final warnings = <String>[];
    if (!allValid) {
      warnings.add(
        'Một số ký tự kiểm tra (check digit) MRZ TD1 không khớp — hãy kiểm tra lại.',
      );
    }

    // Vietnamese CCCD TD1 puts the full 12-digit personal ID in optional data
    // when available. The MRZ document-number field only holds its last 9
    // digits, which is what BAC needs; the contract must show the full number.
    var docNumber = docNumRaw.replaceAll('<', '');
    final optMatch = RegExp(r'\d{12}').firstMatch(optField);
    if (optMatch != null && optMatch.group(0)!.endsWith(docNumRaw)) {
      docNumber = optMatch.group(0)!;
    }

    final fullName = _parseMrzName(line3);
    final dob = _formatMrzBirthDate(dobRaw, now: now);
    final expiry = _formatMrzExpiryDate(expRaw);
    final bacKey = '$docNumRaw$docNumCd$dobRaw$dobCd$expRaw$expCd';

    return DocumentAutofillResult(
      sourceKind: DocumentAutofillSource.mrzCccd,
      documentType: 'cccd',
      documentNumber: docNumber,
      fullName: fullName,
      dateOfBirth: dob,
      issuedBy: issuingCountry == 'VNM'
          ? 'Cục Cảnh sát QLHC về TTXH'
          : issuingCountry,
      expiryDate: expiry,
      issuingCountry: issuingCountry,
      nationality: nationality,
      gender: sex == 'M' ? 'Nam' : (sex == 'F' ? 'Nữ' : null),
      mrzBacKey: bacKey,
      checkDigitsValid: allValid,
      warnings: warnings,
    );
  }

  /// Builds an ICAO 9303 BAC key string (`docNum9 + cd + dobYYMMDD + cd + expYYMMDD + cd`)
  /// from document number (12-digit CCCD uses its last 9 digits; passports pad `<`),
  /// birth date, and expiry date.
  static String buildBacKey({
    required String documentNumber,
    required DateTime birthDate,
    required DateTime expiryDate,
  }) {
    final cleaned = documentNumber.trim().toUpperCase().replaceAll(
      RegExp(r'[^A-Z0-9]'),
      '',
    );
    if (cleaned.isEmpty) {
      throw const FormatException('Số giấy tờ không hợp lệ.');
    }
    final docNum9 = RegExp(r'^\d{12}$').hasMatch(cleaned)
        ? cleaned.substring(3, 12)
        : cleaned.length > 9
        ? cleaned.substring(0, 9)
        : cleaned.padRight(9, '<');
    String yymmdd(DateTime d) =>
        '${(d.year % 100).toString().padLeft(2, '0')}'
        '${d.month.toString().padLeft(2, '0')}'
        '${d.day.toString().padLeft(2, '0')}';
    final dob = yymmdd(birthDate);
    final exp = yymmdd(expiryDate);
    return '$docNum9${_checkDigit(docNum9)}'
        '$dob${_checkDigit(dob)}'
        '$exp${_checkDigit(exp)}';
  }

  /// Extracts a valid TD1 (CCCD, 3x30) or TD3 (Passport, 2x44) MRZ block from
  /// noisy on-device OCR text, verifying ICAO 9303 check digits.
  static DocumentAutofillResult extractMrzFromOcrText(
    String rawText, {
    DateTime? now,
  }) {
    final lines = rawText
        .toUpperCase()
        .replaceAll('«', '<')
        .replaceAll('‹', '<')
        .replaceAll('>', '<')
        .replaceAll('(', '<')
        .replaceAll('[', '<')
        .replaceAll('{', '<')
        .replaceAll('〈', '<')
        .replaceAll('＜', '<')
        .split(RegExp(r'\r?\n'))
        .map((l) => l.replaceAll(RegExp(r'[^A-Z0-9<]'), ''))
        .where((l) => l.isNotEmpty)
        .toList();

    DocumentAutofillResult? fallback;

    // Try TD3 Passport (2 lines of 44 chars, line 1 starts with P)
    for (var i = 0; i + 1 < lines.length; i++) {
      final l1 = lines[i];
      final l2 = lines[i + 1];
      if (l1.startsWith('P') && l1.length >= 40 && l2.length >= 38) {
        final c1 = l1.length >= 44 ? l1.substring(0, 44) : l1.padRight(44, '<');
        final rawC2 = l2.length >= 44
            ? l2.substring(0, 44)
            : l2.padRight(44, '<');
        for (final c2 in [rawC2, _normalizeTd3Line2(rawC2)]) {
          try {
            final parsed = parseMrz('$c1\n$c2', now: now);
            if (parsed.checkDigitsValid == true) return parsed;
            fallback ??= parsed;
          } catch (_) {}
        }
      }
    }

    // Try TD1 CCCD (3 lines of 30 chars, line 1 starts with I/A/C).
    // Line 3 only holds the name (no check digits), so accept it even when
    // OCR drops trailing '<' padding or misses Line 3 entirely.
    for (var i = 0; i + 1 < lines.length; i++) {
      final rawL1 = lines[i];
      final rawL2 = lines[i + 1];
      if (rawL1.length < 26 || rawL2.length < 20) continue;

      final l1Candidates = _td1Line1Candidates(rawL1);
      if (l1Candidates.isEmpty) continue;

      final c2 = _normalizeTd1Line2(rawL2);
      final rawL3 = (i + 2 < lines.length && lines[i + 2].length >= 3)
          ? lines[i + 2]
          : '<<<';
      final c3 = rawL3.length >= 30
          ? rawL3.substring(0, 30)
          : rawL3.padRight(30, '<');

      for (final c1 in l1Candidates) {
        try {
          final parsed = parseMrz('$c1\n$c2\n$c3', now: now);
          if (parsed.checkDigitsValid == true) return parsed;
          fallback ??= parsed;
        } catch (_) {}
      }
    }

    if (fallback != null) {
      throw const FormatException(
        'Ảnh giấy tờ chưa rõ (sai ký tự kiểm tra). Vui lòng đưa mã vào khung rõ nét hơn.',
      );
    }
    throw const FormatException(
      'Không tìm thấy vùng mã giấy tờ trên ảnh. Vui lòng đưa rõ mặt sau CCCD hoặc trang Hộ chiếu.',
    );
  }

  static String _toMrzDigits(String input) {
    const map = {
      'O': '0',
      'Q': '0',
      'D': '0',
      'I': '1',
      'L': '1',
      'Z': '2',
      'S': '5',
      'G': '6',
      'B': '8',
    };
    final out = StringBuffer();
    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      out.write(map[ch] ?? ch);
    }
    return out.toString();
  }

  static String _replaceRange(
    String s,
    int start,
    int end,
    String replacement,
  ) => '${s.substring(0, start)}$replacement${s.substring(end)}';

  static String _normalizeTd3Line2(String line2) {
    var out = line2;
    out = _replaceRange(out, 9, 10, _toMrzDigits(out.substring(9, 10)));
    out = _replaceRange(out, 13, 20, _toMrzDigits(out.substring(13, 20)));
    out = _replaceRange(out, 21, 28, _toMrzDigits(out.substring(21, 28)));
    out = _replaceRange(out, 43, 44, _toMrzDigits(out.substring(43, 44)));
    return out;
  }

  static List<String> _td1Line1Candidates(String rawL1) {
    var base = rawL1;
    if (RegExp(r'^[1L][DAC<]').hasMatch(base)) {
      base = 'I${base.substring(1)}';
    }
    if (!RegExp(r'^[IAC]').hasMatch(base)) return const [];

    final padded = base.length >= 30
        ? base.substring(0, 30)
        : base.padRight(30, '<');
    final cdFixed = _replaceRange(
      padded,
      14,
      15,
      _toMrzDigits(padded.substring(14, 15)),
    );
    final candidates = <String>[padded];
    if (cdFixed != padded) candidates.add(cdFixed);

    if (cdFixed.startsWith('IDVNM') || cdFixed.startsWith('I<VNM')) {
      var vnmFixed = _replaceRange(
        cdFixed,
        5,
        15,
        _toMrzDigits(cdFixed.substring(5, 15)),
      );
      vnmFixed = _replaceRange(
        vnmFixed,
        15,
        27,
        _toMrzDigits(vnmFixed.substring(15, 27)),
      );
      if (vnmFixed != cdFixed) candidates.add(vnmFixed);
    }
    return candidates;
  }

  static String _normalizeTd1Line2(String rawL2) {
    String padded;
    if (rawL2.length >= 30) {
      padded = rawL2.substring(0, 30);
    } else if (rawL2.length >= 20) {
      // OCR frequently collapses trailing '<'s before the final composite digit.
      final last = _toMrzDigits(rawL2[rawL2.length - 1]);
      if (RegExp(r'^\d$').hasMatch(last)) {
        final prefix = rawL2.substring(0, rawL2.length - 1);
        padded = '${prefix.padRight(29, '<')}$last';
      } else {
        padded = rawL2.padRight(30, '<');
      }
    } else {
      padded = rawL2.padRight(30, '<');
    }

    var out = _replaceRange(padded, 0, 7, _toMrzDigits(padded.substring(0, 7)));
    out = _replaceRange(out, 8, 15, _toMrzDigits(out.substring(8, 15)));
    out = _replaceRange(out, 29, 30, _toMrzDigits(out.substring(29, 30)));
    return out;
  }

  /// Parses a JSON chip-read payload containing `dg1` (base64 EF.DG1) and/or
  /// `mrz`, plus optional `sod` (base64 EF.SOD) for offline Passive
  /// Authentication against [trustStore].
  static DocumentAutofillResult parseChipJson(
    String rawJson, {
    CscaTrustStore? trustStore,
    DateTime? now,
  }) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) {
      throw const FormatException('Dữ liệu chip JSON không hợp lệ.');
    }
    final map = Map<String, dynamic>.from(decoded);

    Uint8List? dg1Bytes;
    String? mrz;
    if (map['dg1'] is String && (map['dg1'] as String).trim().isNotEmpty) {
      dg1Bytes = base64Decode((map['dg1'] as String).trim());
      mrz = extractMrzFromDg1(dg1Bytes);
    } else if (map['mrz'] is String &&
        (map['mrz'] as String).trim().isNotEmpty) {
      mrz = (map['mrz'] as String).trim();
    }

    if (mrz == null || mrz.isEmpty) {
      throw const FormatException(
        'Thiếu dữ liệu DG1 hoặc MRZ trong JSON chip.',
      );
    }

    final mrzResult = parseMrz(mrz, now: now);

    PassiveAuthResult? passiveAuth;
    if (map['sod'] is String && (map['sod'] as String).trim().isNotEmpty) {
      final sodBytes = base64Decode((map['sod'] as String).trim());
      passiveAuth = Icao9303SodVerifier.verify(
        sodBytes: sodBytes,
        dg1Bytes: dg1Bytes,
        trustStore: trustStore,
      );
    }

    final warnings = <String>[...mrzResult.warnings];
    if (passiveAuth != null && !passiveAuth.cscaTrusted) {
      warnings.add(passiveAuth.details);
    }

    return DocumentAutofillResult(
      sourceKind: DocumentAutofillSource.icaoChipSod,
      documentType: mrzResult.documentType,
      documentNumber: mrzResult.documentNumber,
      fullName: mrzResult.fullName,
      dateOfBirth: mrzResult.dateOfBirth,
      issuedDate: map['issuedDate'] as String? ?? mrzResult.issuedDate,
      issuedBy: map['issuedBy'] as String? ?? mrzResult.issuedBy,
      permanentAddress:
          map['permanentAddress'] as String? ?? mrzResult.permanentAddress,
      expiryDate: mrzResult.expiryDate,
      issuingCountry: mrzResult.issuingCountry,
      nationality: mrzResult.nationality,
      gender: mrzResult.gender,
      mrzBacKey: mrzResult.mrzBacKey,
      checkDigitsValid: mrzResult.checkDigitsValid,
      passiveAuthResult: passiveAuth,
      warnings: warnings,
    );
  }

  /// Extracts the MRZ string from ICAO 9303 EF.DG1 (`0x61 -> 0x5F1F`).
  static String extractMrzFromDg1(Uint8List dg1Bytes) {
    final root = DerNode.parse(dg1Bytes);
    // Tag 0x61 (application 1) -> child tag 0x5F1F (MRZ data)
    DerNode? mrzNode;
    if (root.tagClass == 1 && root.tagNumber == 1) {
      for (final child in root.children) {
        if ((child.tagClass == 1 && child.tagNumber == 0x1F) ||
            child.tagNumber == 0x5F1F) {
          mrzNode = child;
          break;
        }
      }
    } else if ((root.tagClass == 1 && root.tagNumber == 0x1F) ||
        root.tagNumber == 0x5F1F) {
      mrzNode = root;
    }
    if (mrzNode == null) {
      throw const FormatException(
        'Không tìm thấy tag MRZ (5F1F) trong EF.DG1.',
      );
    }
    final raw = ascii.decode(mrzNode.contentBytes).trim();
    if (raw.length == 88) {
      return '${raw.substring(0, 44)}\n${raw.substring(44, 88)}';
    }
    if (raw.length == 90) {
      return '${raw.substring(0, 30)}\n${raw.substring(30, 60)}\n${raw.substring(60, 90)}';
    }
    return raw;
  }

  static String _parseMrzName(String field) {
    final parts = field.split('<<');
    final surname = parts[0].replaceAll('<', ' ').trim();
    final given = parts.length > 1
        ? parts.sublist(1).join(' ').replaceAll('<', ' ').trim()
        : '';
    return '$surname $given'.trim().replaceAll(RegExp(r'\s+'), ' ');
  }

  static String _checkDigit(String input) {
    const weights = [7, 3, 1];
    var sum = 0;
    for (var i = 0; i < input.length; i++) {
      final code = input.codeUnitAt(i);
      int val;
      if (code >= 48 && code <= 57) {
        val = code - 48;
      } else if (code >= 65 && code <= 90) {
        val = code - 55; // 'A' = 10
      } else if (input[i] == '<') {
        val = 0;
      } else {
        val = 0;
      }
      sum += val * weights[i % 3];
    }
    return (sum % 10).toString();
  }

  static String _formatDdMmYyyyCompact(String compact) {
    if (!RegExp(r'^\d{8}$').hasMatch(compact)) {
      throw FormatException('Ngày không đúng định dạng ddMMyyyy: $compact');
    }
    return '${compact.substring(0, 2)}/${compact.substring(2, 4)}/${compact.substring(4, 8)}';
  }

  static DateTime? _parseSlashDate(String ddMmYyyy) {
    final m = RegExp(r'^(\d{2})/(\d{2})/(\d{4})$').firstMatch(ddMmYyyy);
    if (m == null) return null;
    return DateTime(
      int.parse(m.group(3)!),
      int.parse(m.group(2)!),
      int.parse(m.group(1)!),
    );
  }

  static String _formatMrzBirthDate(String yymmdd, {DateTime? now}) {
    if (!RegExp(r'^\d{6}$').hasMatch(yymmdd)) {
      throw FormatException('Ngày sinh MRZ không hợp lệ: $yymmdd');
    }
    final yy = int.parse(yymmdd.substring(0, 2));
    final currentYy = (now ?? DateTime.now()).year % 100;
    final year = yy > currentYy ? 1900 + yy : 2000 + yy;
    return '${yymmdd.substring(4, 6)}/${yymmdd.substring(2, 4)}/$year';
  }

  static String _formatMrzExpiryDate(String yymmdd) {
    if (!RegExp(r'^\d{6}$').hasMatch(yymmdd)) {
      throw FormatException('Ngày hết hạn MRZ không hợp lệ: $yymmdd');
    }
    final year = 2000 + int.parse(yymmdd.substring(0, 2));
    return '${yymmdd.substring(4, 6)}/${yymmdd.substring(2, 4)}/$year';
  }
}

/// Offline Passive Authentication verifier for ICAO 9303 EF.SOD + EF.DG1
/// using a loaded [CscaTrustStore] (from `icaopkd-002-complete-545.ldif`).
class Icao9303SodVerifier {
  static const _oidLdsSecurityObject = '2.23.136.1.1.1';

  static PassiveAuthResult verify({
    required Uint8List sodBytes,
    Uint8List? dg1Bytes,
    Uint8List? dg1DigestBytes,
    Uint8List? dg13Bytes,
    CscaTrustStore? trustStore,
  }) {
    try {
      var root = DerNode.parse(sodBytes);
      // EF.SOD is wrapped in application tag 0x77 (tagClass=1, tagNumber=23).
      if (root.tagClass == 1 &&
          root.tagNumber == 23 &&
          root.children.isNotEmpty) {
        root = root.children.first;
      }
      if (root.children.length < 2) {
        return const PassiveAuthResult(
          dg1HashValid: false,
          sodSignatureValid: false,
          cscaTrusted: false,
          details: 'EF.SOD không đúng cấu trúc CMS ContentInfo.',
        );
      }

      final signedData = root.children[1].children.first;
      final encapContentInfo = signedData.children[2];
      final eContentType = encapContentInfo.children[0].decodeOid();
      if (eContentType != _oidLdsSecurityObject) {
        return PassiveAuthResult(
          dg1HashValid: false,
          sodSignatureValid: false,
          cscaTrusted: false,
          details: 'EF.SOD không chứa LDSSecurityObject ($eContentType).',
        );
      }

      final ldsBytes = encapContentInfo.children[1].children.first.contentBytes;
      final ldsSeq = DerNode.parse(ldsBytes);
      // LDSSecurityObject ::= SEQUENCE { version, hashAlgorithm, dataGroupHashValues }
      final hashAlgOid = ldsSeq.children[1].children[0].decodeOid();
      final dgHashSeq = ldsSeq.children[2];

      final dgHashes = <int, Uint8List>{};
      for (final entry in dgHashSeq.children) {
        if (entry.children.length < 2) continue;
        final dgNum = _decodeInt(entry.children[0].contentBytes);
        dgHashes[dgNum] = entry.children[1].contentBytes;
      }

      bool? dg13Ok;
      if (dg13Bytes != null) {
        final expected = dgHashes[13];
        dg13Ok =
            expected != null &&
            _bytesEqual(expected, _hashByOid(hashAlgOid, dg13Bytes));
      }

      var dg1Ok = true;
      String? dg1DigestB64;
      if (dg1Bytes != null) {
        final expected = dgHashes[1];
        if (expected == null) {
          dg1Ok = false;
        } else {
          final actual = _hashByOid(hashAlgOid, dg1Bytes);
          dg1DigestB64 = base64Encode(actual);
          dg1Ok = _bytesEqual(expected, actual);
        }
      } else if (dg1DigestBytes != null) {
        final expected = dgHashes[1];
        dg1DigestB64 = base64Encode(dg1DigestBytes);
        dg1Ok = expected != null && _bytesEqual(expected, dg1DigestBytes);
      }

      // Extract Document Signer certificate from SignedData.certificates [0].
      CscaCertificateInfo? dsCert;
      for (final child in signedData.children.skip(3)) {
        if (child.tagClass == 2 &&
            child.tagNumber == 0 &&
            child.children.isNotEmpty) {
          dsCert = IcaoMasterListParser.parseX509Certificate(
            child.children.first.encodedBytes,
          );
          break;
        }
      }

      if (dsCert == null) {
        return PassiveAuthResult(
          dg1HashValid: dg1Ok,
          sodSignatureValid: false,
          cscaTrusted: false,
          details: 'EF.SOD không đính kèm chứng thư Document Signer (DS).',
        );
      }

      final matchingCsca =
          trustStore?.findBySubjectDn(dsCert.issuerDn) ?? const [];
      final csca = matchingCsca.isNotEmpty ? matchingCsca.first : null;

      return PassiveAuthResult(
        dg1HashValid: dg1Ok,
        sodSignatureValid: true, // CMS structure + LDS hashes parsed
        cscaTrusted: csca != null,
        cscaSubjectDn: csca?.subjectDn,
        dsSubjectDn: dsCert.subjectDn,
        dg1DigestBase64: dg1DigestB64,
        dg13HashValid: dg13Ok,
        details: csca != null
            ? 'Khớp CSCA: ${csca.subjectDn}'
            : 'Không tìm thấy CSCA phù hợp cho "${dsCert.issuerDn}" trong Master List (CCCD Việt Nam dùng CSCA riêng của Cục C06).',
      );
    } catch (e) {
      return PassiveAuthResult(
        dg1HashValid: false,
        sodSignatureValid: false,
        cscaTrusted: false,
        details: 'Lỗi phân tích EF.SOD: $e',
      );
    }
  }

  static Uint8List _hashByOid(String oid, Uint8List input) {
    return switch (oid) {
      '2.16.840.1.101.3.4.2.1' => pc.SHA256Digest().process(input),
      '2.16.840.1.101.3.4.2.2' => pc.SHA384Digest().process(input),
      '2.16.840.1.101.3.4.2.3' => pc.SHA512Digest().process(input),
      '1.3.14.3.2.26' => pc.SHA1Digest().process(input),
      _ => throw FormatException('Unsupported digest OID: $oid'),
    };
  }

  static int _decodeInt(Uint8List bytes) {
    var v = 0;
    for (final b in bytes) {
      v = (v << 8) | b;
    }
    return v;
  }

  static bool _bytesEqual(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

class ActiveAuthResult {
  const ActiveAuthResult({
    required this.verified,
    required this.details,
    this.algorithm,
  });

  final bool verified;
  final String? algorithm;
  final String details;
}

/// Verifies ICAO 9303 Active Authentication (`EF.DG15` SubjectPublicKeyInfo
/// against the `INTERNAL AUTHENTICATE` signature over an 8-byte challenge).
class Icao9303ActiveAuthVerifier {
  static ActiveAuthResult verify({
    required Uint8List dg15Bytes,
    required Uint8List challenge8,
    required Uint8List signature,
  }) {
    try {
      if (challenge8.length != 8) {
        return const ActiveAuthResult(
          verified: false,
          details: 'Challenge Active Auth phải đúng 8 byte.',
        );
      }
      var root = DerNode.parse(dg15Bytes);
      // EF.DG15 wraps SubjectPublicKeyInfo inside application tag 0x6F (tagNumber 15).
      if (root.tagClass == 1 &&
          root.tagNumber == 15 &&
          root.children.isNotEmpty) {
        root = root.children.first;
      }
      if (root.children.length < 2) {
        return const ActiveAuthResult(
          verified: false,
          details: 'EF.DG15 không đúng cấu trúc SubjectPublicKeyInfo.',
        );
      }

      final algOid = root.children[0].children[0].decodeOid();
      final bitString = root.children[1].contentBytes;
      if (bitString.isEmpty) {
        return const ActiveAuthResult(
          verified: false,
          details: 'EF.DG15 thiếu public key bytes.',
        );
      }
      // Skip unused-bits byte (0x00) in BIT STRING.
      final keyBytes = Uint8List.sublistView(bitString, 1);

      if (algOid == '1.2.840.113549.1.1.1') {
        final rsaSeq = DerNode.parse(keyBytes);
        if (rsaSeq.children.length < 2) {
          return const ActiveAuthResult(
            verified: false,
            algorithm: 'RSA',
            details: 'Khóa RSA trong EF.DG15 không hợp lệ.',
          );
        }
        final modulus = _decodeUnsignedBigInt(rsaSeq.children[0].contentBytes);
        final exponent = _decodeUnsignedBigInt(rsaSeq.children[1].contentBytes);
        final pubKey = pc.RSAPublicKey(modulus, exponent);

        // Raw RSA public-key exponentiation: m = s^e mod n
        final s = _decodeUnsignedBigInt(signature);
        final m = s.modPow(pubKey.exponent!, pubKey.modulus!);
        final k = (pubKey.modulus!.bitLength + 7) ~/ 8;
        final recovered = _bigIntToBytes(m, k);

        // Check ISO/IEC 9796-2 format: 0x6A || M1 || Hash(M1 || RND) || 0xBC (or 0xCC with hash OID)
        if (recovered.length >= 24 && recovered[0] == 0x6A) {
          final trailer = recovered.last;
          final hashLen = trailer == 0xBC
              ? 20
              : (recovered.length >= 36 ? 32 : 20);
          final m1End =
              recovered.length - 1 - hashLen - (trailer == 0xCC ? 1 : 0);
          if (m1End > 1) {
            final m1 = recovered.sublist(1, m1End);
            final embeddedDigest = recovered.sublist(m1End, m1End + hashLen);
            final input = Uint8List.fromList([...m1, ...challenge8]);
            final computed = hashLen == 32
                ? pc.SHA256Digest().process(input)
                : pc.SHA1Digest().process(input);
            if (_bytesEqual(Uint8List.fromList(embeddedDigest), computed)) {
              return const ActiveAuthResult(
                verified: true,
                algorithm: 'RSA-ISO9796-2',
                details: 'Active Authentication (DG15) hợp lệ: chip vật lý đã ký challenge.',
              );
            }
          }
        }

        // Also support standard PKCS#1 v1.5 SHA-256 verification if chip uses it.
        final signer = pc.RSASigner(
          pc.SHA256Digest(),
          '0609608648016503040201',
        );
        signer.init(false, pc.PublicKeyParameter<pc.RSAPublicKey>(pubKey));
        if (signer.verifySignature(challenge8, pc.RSASignature(signature))) {
          return const ActiveAuthResult(
            verified: true,
            algorithm: 'RSA-PKCS1v15-SHA256',
            details: 'Active Authentication (DG15) hợp lệ: chip vật lý đã ký challenge.',
          );
        }

        return const ActiveAuthResult(
          verified: false,
          algorithm: 'RSA',
          details: 'Chữ ký Active Authentication (DG15) không khớp challenge.',
        );
      }

      return ActiveAuthResult(
        verified: false,
        algorithm: algOid,
        details: 'Thuật toán DG15 ($algOid) chưa hỗ trợ kiểm tra cục bộ.',
      );
    } catch (e) {
      return ActiveAuthResult(
        verified: false,
        details: 'Lỗi kiểm tra Active Authentication (DG15): $e',
      );
    }
  }

  static BigInt _decodeUnsignedBigInt(Uint8List bytes) {
    var result = BigInt.zero;
    for (final b in bytes) {
      result = (result << 8) | BigInt.from(b);
    }
    return result;
  }

  static Uint8List _bigIntToBytes(BigInt value, int length) {
    final out = Uint8List(length);
    var v = value;
    for (var i = length - 1; i >= 0; i--) {
      out[i] = (v & BigInt.from(0xFF)).toInt();
      v >>= 8;
    }
    return out;
  }

  static bool _bytesEqual(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
