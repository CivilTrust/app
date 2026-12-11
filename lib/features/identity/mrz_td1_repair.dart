import 'document_reader_parser.dart';

/// Repairs a Vietnamese 3-line TD1 MRZ from noisy native OCR lines.
///
/// The native scanner often returns fragments such as `2IDVNM...<<51D`
/// and may insert one extra '<' in line 2. Scanning 30-character windows and
/// rebuilding line 2 from its fixed fields (recomputing the composite check
/// digit) recovers the exact BAC input.
class MrzTd1Repair {
  const MrzTd1Repair._();

  static DocumentAutofillResult? repair(Iterable<String> rawLines) {
    final lines = rawLines
        .map(_normalize)
        .where((line) => line.length >= 25)
        .toList();
    if (lines.length < 2) return null;

    // Fast path: an exact 30-character window in every line.
    for (final l1 in lines.expand((line) => _windows(line, 30))) {
      if (!RegExp(r'^[IAC]').hasMatch(l1)) continue;
      if (!_docNumberValid(l1)) continue;
      for (final l2 in lines.expand((line) => _windows(line, 30))) {
        if (!_line2ChecksValid(l2)) continue;
        for (final l3 in lines.expand((line) => _windows(line, 30))) {
          final parsed = _tryParse(l1, l2, l3);
          if (parsed != null) return parsed;
        }
      }
    }

    // Repair path: rebuild line 2 from its fields even when OCR inserted or
    // removed a '<' in the optional-data run.
    for (final l1 in lines.expand((line) => _windows(line, 30))) {
      if (!RegExp(r'^[IAC]').hasMatch(l1)) continue;
      if (!_docNumberValid(l1)) continue;
      for (final raw in lines) {
        // The native scanner often splits line 2 across two emitted lines
        // (DOB on one, expiry/nationality on the next). Try the raw line and
        // concatenations with every other line.
        final candidates = <String>[raw];
        for (final other in lines) {
          if (identical(other, raw)) continue;
          candidates.add(raw + other);
          candidates.add(other + raw);
        }
        for (final candidate in candidates) {
          final l2 = _rebuildLine2(l1, candidate);
          if (l2 == null) continue;
          for (final l3 in lines.expand((line) => _windows(line, 30))) {
            final parsed = _tryParse(l1, l2, l3);
            if (parsed != null) return parsed;
          }
        }
      }
    }
    return null;
  }

  static DocumentAutofillResult? _tryParse(String l1, String l2, String l3) {
    try {
      final parsed = DocumentReaderParser.parseMrz('$l1\n$l2\n$l3');
      return parsed.checkDigitsValid == true ? parsed : null;
    } on FormatException {
      return null;
    }
  }

  static bool _docNumberValid(String l1) {
    if (l1.length != 30) return false;
    final docNumber = l1.substring(5, 14);
    return RegExp(r'^[A-Z0-9<]{9}$').hasMatch(docNumber) &&
        l1[14] == _checkDigit(docNumber);
  }

  static bool _line2ChecksValid(String l2) {
    if (l2.length != 30) return false;
    final dob = l2.substring(0, 6);
    final expiry = l2.substring(8, 14);
    if (!RegExp(r'^\d{6}$').hasMatch(dob)) return false;
    if (!RegExp(r'^\d{6}$').hasMatch(expiry)) return false;
    if (l2[6] != _checkDigit(dob)) return false;
    if (l2[14] != _checkDigit(expiry)) return false;
    return true;
  }

  static String? _rebuildLine2(String line1, String raw) {
    for (var p = 0; p + 15 <= raw.length; p++) {
      final dob = raw.substring(p, p + 6);
      if (!RegExp(r'^\d{6}$').hasMatch(dob)) continue;
      if (raw[p + 6] != _checkDigit(dob)) continue;
      final sex = raw[p + 7];
      if (!'MF<'.contains(sex)) continue;
      final expiry = raw.substring(p + 8, p + 14);
      if (!RegExp(r'^\d{6}$').hasMatch(expiry)) continue;
      if (raw[p + 14] != _checkDigit(expiry)) continue;

      final nationality = raw.length >= p + 18
          ? raw.substring(p + 15, p + 18)
          : 'VNM';
      final optionalStart = p + 18;
      final optional = raw.length >= optionalStart + 11
          ? raw.substring(optionalStart, optionalStart + 11)
          : raw.substring(optionalStart).padRight(11, '<');
      final compositeInput =
          line1.substring(5, 30) +
          dob +
          raw[p + 6] +
          expiry +
          raw[p + 14] +
          optional;
      final composite = _checkDigit(compositeInput);
      final rebuilt =
          '$dob${raw[p + 6]}$sex$expiry${raw[p + 14]}'
          '$nationality$optional$composite';
      if (rebuilt.length == 30) return rebuilt;
    }
    return null;
  }

  static String _normalize(String value) => value
      .toUpperCase()
      .replaceAll('|', '<')
      .replaceAll('>', '<')
      .replaceAll(RegExp(r'[^A-Z0-9<]'), '');

  static Iterable<String> _windows(String line, int length) sync* {
    if (line.length < length) {
      yield line.padRight(length, '<');
      return;
    }
    for (var i = 0; i + length <= line.length; i++) {
      yield line.substring(i, i + length);
    }
  }

  static String _checkDigit(String input) {
    const weights = [7, 3, 1];
    var sum = 0;
    for (var i = 0; i < input.length; i++) {
      final code = input.codeUnitAt(i);
      final value = code >= 48 && code <= 57
          ? code - 48
          : code >= 65 && code <= 90
          ? code - 55
          : 0;
      sum += value * weights[i % 3];
    }
    return (sum % 10).toString();
  }
}
