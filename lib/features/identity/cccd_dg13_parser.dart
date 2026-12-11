import 'dart:convert';
import 'dart:typed_data';

/// Parser for the Vietnamese CCCD chip's optional DG13.
///
/// Vietnam does not publish a formal DG13 schema. The offsets below follow the
/// layout used by open-source CCCD readers and are therefore guarded: the app
/// only uses the field when the SOD hash for DG13 validates and the decoded
/// text looks like a real address.
class CccdDg13Parser {
  const CccdDg13Parser._();

  static const _residenceOffset = 193;
  static const _residenceLength = 66;
  static const _issuedDateOffset = 319;
  static const _issuedDateLength = 10;

  /// Returns the printed "Nơi thường trú" value, or null when DG13 is absent,
  /// too short, or the field does not decode to printable text.
  ///
  /// Newer card generations shift this field by 1–4 bytes relative to the
  /// commonly documented offset, which can cut the first UTF-8 character
  /// (e.g. "Số" becomes a replacement glyph). Locate a known Vietnamese
  /// address prefix in a small byte window first, then fall back to the
  /// standard offset.
  static String? placeOfResidence(Uint8List dg13) {
    final located = _locateResidenceByPrefix(dg13);
    if (located != null) return located;
    final raw = _readField(dg13, _residenceOffset, _residenceLength);
    if (raw == null) return null;
    final exact = _normalize(raw);
    return exact.isEmpty ? null : exact;
  }

  static const _addressPrefixes = [
    'Số ',
    'SO ',
    'Thôn ',
    'THÔN ',
    'Xóm ',
    'XÓM ',
    'Tổ ',
    'TỔ ',
    'Ấp ',
    'ẤP ',
    'Khu ',
    'KHU ',
    'Đường ',
    'ĐƯỜNG ',
    'Phố ',
    'PHỐ ',
    'Xã ',
    'XÃ ',
    'Huyện ',
    'HUYỆN ',
    'Quận ',
    'QUẬN ',
    'Tỉnh ',
    'TỈNH ',
    'TP. ',
    'Thị trấn ',
    'THỊ TRẤN ',
    'Phường ',
    'PHƯỜNG ',
  ];

  static String? _locateResidenceByPrefix(Uint8List dg13) {
    final searchStart = _residenceOffset - 14;
    final searchEnd = _residenceOffset + 14;
    if (searchStart < 0 || dg13.length < searchStart) return null;

    var bestOffset = -1;
    for (final prefix in _addressPrefixes) {
      final needle = utf8.encode(prefix);
      for (var i = searchStart; i <= searchEnd; i++) {
        if (i + needle.length > dg13.length) break;
        var match = true;
        for (var j = 0; j < needle.length; j++) {
          if (dg13[i + j] != needle[j]) {
            match = false;
            break;
          }
        }
        if (match && i > bestOffset) bestOffset = i;
      }
    }
    if (bestOffset < 0) return null;

    final end = (bestOffset + _residenceLength).clamp(0, dg13.length);
    final raw = utf8.decode(
      dg13.sublist(bestOffset, end),
      allowMalformed: true,
    );
    final text = _normalize(raw);
    if (text.length < 3 || text.contains('\uFFFD')) return null;
    return text;
  }

  /// Returns the printed issue date when it matches a conservative date shape.
  /// The MRZ does not carry this field; DG13 often does.
  static String? issuedDate(Uint8List dg13) {
    final raw = _readField(dg13, _issuedDateOffset, _issuedDateLength);
    if (raw == null) return null;
    final text = _normalize(raw);
    if (!RegExp(r'^\d{2}/\d{2}/\d{4}$').hasMatch(text)) return null;
    final parts = text.split('/');
    final day = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final year = int.tryParse(parts[2]);
    if (day == null || month == null || year == null) return null;
    if (day < 1 || day > 31 || month < 1 || month > 12 || year < 1900) {
      return null;
    }
    return text;
  }

  static String? _readField(Uint8List dg13, int offset, int length) {
    if (offset < 0 || length <= 0 || dg13.length < offset + length) {
      return null;
    }
    return utf8.decode(
      dg13.sublist(offset, offset + length),
      allowMalformed: true,
    );
  }

  static String _normalize(String raw) => raw
      .replaceAll('\u0000', ' ')
      .replaceAll('\uFFFD', '')
      .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}
