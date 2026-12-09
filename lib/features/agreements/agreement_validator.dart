import 'contract_template.dart';
import '../payment/vietqr_service.dart';

/// Form-level rules for new drafts. These checks run before a draft is frozen;
/// they never re-judge already signed records, whose digest is authoritative.
class AgreementValidator {
  const AgreementValidator({this.clock});

  /// Injectable for tests; defaults to the device clock.
  final DateTime Function()? clock;

  /// Bộ luật Dân sự 2015, Điều 468: agreed interest may not exceed 20%/year
  /// unless another law provides otherwise.
  static const maxInterestPercent = 20.0;
  static const adultAge = 18;
  static const _maxDateYears = {
    'completionDate': 5,
    'disbursementDate': 1,
    'dueDate': 30,
    'leaseStartDate': 2,
    'leaseEndDate': 20,
    'settlementDate': 5,
  };

  DateTime get _today {
    final now = (clock ?? DateTime.now)();
    return DateTime(now.year, now.month, now.day);
  }

  /// Earliest/latest selectable day for a date field (used by date pickers).
  (DateTime, DateTime) dateBounds(String key) {
    final today = _today;
    final years = _maxDateYears[key] ?? 5;
    return (today, DateTime(today.year + years, today.month, today.day));
  }

  String? validateField(
    ContractTemplate template,
    ContractFieldSpec field,
    String? rawValue,
  ) {
    final value = rawValue?.trim() ?? '';
    if (field.required && value.isEmpty) return 'Không được để trống';
    if (value.isEmpty) return null;

    switch (field.kind) {
      case FieldKind.money:
        final digits = value.replaceAll('.', '');
        final parsed = RegExp(r'^\d+$').hasMatch(digits)
            ? int.tryParse(digits)
            : null;
        if (parsed == null) return 'Chỉ nhập chữ số';
        if (parsed <= 0) return 'Số tiền phải lớn hơn 0';
        if (parsed > VietQrService.maxAmount) {
          return 'Số tiền không quá 13 chữ số';
        }
        if (parsed < 1000) return 'Số tiền tối thiểu là 1.000 đồng';
      case FieldKind.percent:
        final rate = parsePercent(value);
        if (rate == null) return 'Nhập số, tối đa 2 chữ số thập phân';
        if (rate < 0 || rate > maxInterestPercent) {
          return 'Lãi suất từ 0 đến 20%/năm (Điều 468 BLDS 2015)';
        }
      case FieldKind.date:
        final date = parseDate(value);
        if (date == null) return 'Nhập ngày hợp lệ theo định dạng dd/mm/yyyy';
        final (first, last) = dateBounds(field.key);
        if (date.isBefore(first)) return 'Ngày không được trước hôm nay';
        if (date.isAfter(last)) {
          return 'Ngày quá xa (tối đa ${_maxDateYears[field.key] ?? 5} năm)';
        }
      case FieldKind.text:
        if (RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]')
            .hasMatch(value)) {
          return 'Có ký tự không hợp lệ';
        }
        if (value.length < field.minLength) {
          return 'Nhập ít nhất ${field.minLength} ký tự';
        }
        if (value.length > field.maxLength) {
          return 'Tối đa ${field.maxLength} ký tự';
        }
    }
    return null;
  }

  String? validateBusinessRules(
    ContractTemplate template,
    Map<String, String> fields,
  ) {
    if (template.kind == ContractKind.deposit) {
      final total = _money(fields['totalValue']);
      final deposit = _money(fields['depositAmount']);
      if (deposit > total) {
        return 'Tiền đặt cọc không được lớn hơn tổng giá trị giao dịch.';
      }
      return null;
    }
    if (template.kind == ContractKind.lease) {
      final start = parseDate(fields['leaseStartDate'] ?? '');
      final end = parseDate(fields['leaseEndDate'] ?? '');
      if (start != null && end != null && !end.isAfter(start)) {
        return 'Ngày kết thúc thuê phải sau ngày bắt đầu thuê.';
      }
      return null;
    }
    if (template.kind == ContractKind.settlement) {
      return null;
    }

    final disbursement = parseDate(fields['disbursementDate'] ?? '');
    final due = parseDate(fields['dueDate'] ?? '');
    if (disbursement != null && due != null && !due.isAfter(disbursement)) {
      return 'Ngày đến hạn phải sau ngày giải ngân.';
    }
    return null;
  }

  /// Returns an explanation when the person is not yet [adultAge] on the
  /// signing day (Bộ luật Dân sự 2015, Điều 20), or null when eligible.
  /// Unknown/unparseable birth dates return null; trusted verification of the
  /// date of birth is the identity verifier's job.
  String? signerAgeError(String? dateOfBirth) {
    final birth = parseDate(dateOfBirth?.trim() ?? '');
    if (birth == null) return null;
    final today = _today;
    var age = today.year - birth.year;
    if (today.month < birth.month ||
        (today.month == birth.month && today.day < birth.day)) {
      age--;
    }
    return age >= adultAge
        ? null
        : 'Người ký phải đủ $adultAge tuổi để tự mình giao kết hợp đồng '
              '(Điều 20 Bộ luật Dân sự 2015).';
  }

  String? validateBankBin(String? rawValue) {
    final value = rawValue?.trim() ?? '';
    if (value.isEmpty) return 'Chọn ngân hàng nhận tiền';
    return VietQrService.isBankBin(value)
        ? null
        : 'Mã BIN phải gồm đúng 6 chữ số';
  }

  String? validateAccountNumber(String? rawValue) {
    final value = rawValue?.trim() ?? '';
    if (value.isEmpty) return 'Không được để trống';
    return VietQrService.isAccountNumber(value)
        ? null
        : 'Số tài khoản gồm 4–19 ký tự chữ hoặc số';
  }

  String? validateAccountName(String? rawValue) {
    final value = rawValue?.trim() ?? '';
    if (value.isEmpty) return 'Không được để trống';
    if (value.length > 70) return 'Tối đa 70 ký tự';
    return RegExp(r"^[\p{L} .'-]+$", unicode: true).hasMatch(value)
        ? null
        : 'Chỉ gồm chữ cái và khoảng trắng';
  }

  // ---- Self-declared identity -------------------------------------------

  String? validateFullName(String? raw) {
    final value = raw?.trim() ?? '';
    if (value.isEmpty) return 'Không được để trống';
    if (value.length < 2 || value.length > 70) return 'Từ 2 đến 70 ký tự';
    if (!RegExp(r"^[\p{L} .'-]+$", unicode: true).hasMatch(value)) {
      return 'Chỉ gồm chữ cái và khoảng trắng';
    }
    if (!value.contains(' ')) return 'Nhập đầy đủ họ và tên';
    return null;
  }

  String? validateDateOfBirth(String? raw) {
    final value = raw?.trim() ?? '';
    final date = parseDate(value);
    if (date == null) return 'Nhập ngày hợp lệ theo định dạng dd/mm/yyyy';
    if (date.isAfter(_today)) return 'Ngày sinh không được sau hôm nay';
    if (date.year < 1900) return 'Ngày sinh không hợp lệ';
    return signerAgeError(value);
  }

  /// 12-digit personal ID (CCCD/căn cước): 3-digit province code 001–096,
  /// 1 gender/century digit, 2 digits of the birth year, 6 serial digits.
  /// When [dateOfBirth] is valid, digits 4–6 must match it.
  /// For passports (`documentType == 'ho-chieu'`), validates 6–12 alphanumeric
  /// characters containing at least one digit.
  String? validateDocumentNumber(
    String? raw, {
    String? dateOfBirth,
    String? documentType,
  }) {
    final value = (raw ?? '').replaceAll(RegExp(r'\s'), '').toUpperCase();
    if (value.isEmpty) return 'Không được để trống';
    if (documentType == 'ho-chieu') {
      if (!RegExp(r'^[A-Z0-9]{6,12}$').hasMatch(value) ||
          !RegExp(r'\d').hasMatch(value)) {
        return 'Số hộ chiếu gồm 6–12 ký tự chữ/số (ví dụ: C1234567)';
      }
      return null;
    }
    if (!RegExp(r'^\d{12}$').hasMatch(value)) return 'Gồm đúng 12 chữ số';
    final province = int.parse(value.substring(0, 3));
    if (province < 1 || province > 96) return 'Mã tỉnh (3 số đầu) không hợp lệ';
    final birth = parseDate(dateOfBirth?.trim() ?? '');
    if (birth != null) {
      final centuryDigit = int.parse(value[3]);
      final century = 1900 + (centuryDigit ~/ 2) * 100;
      final year = century + int.parse(value.substring(4, 6));
      if (year != birth.year) {
        return 'Số giấy tờ không khớp năm sinh đã nhập';
      }
    }
    return null;
  }

  String? validateIssuedDate(
    String? raw, {
    String? dateOfBirth,
    String? documentType,
  }) {
    final date = parseDate(raw?.trim() ?? '');
    if (date == null) return 'Nhập ngày hợp lệ theo định dạng dd/mm/yyyy';
    if (date.isAfter(_today)) return 'Ngày cấp không được sau hôm nay';
    final birth = parseDate(dateOfBirth?.trim() ?? '');
    if (birth != null && !date.isAfter(birth)) {
      return 'Ngày cấp phải sau ngày sinh';
    }
    if (documentType == 'ho-chieu') {
      if (date.year < 1990) return 'Ngày cấp hộ chiếu không hợp lệ';
      return null;
    }
    if (date.year < 2016) return 'Căn cước/CCCD 12 số được cấp từ năm 2016';
    return null;
  }

  String? validateIssuedBy(String? raw) {
    final value = raw?.trim() ?? '';
    if (value.isEmpty) return 'Không được để trống';
    if (value.length < 3 || value.length > 120) return 'Từ 3 đến 120 ký tự';
    return null;
  }

  String? validateAddress(String? raw) {
    final value = raw?.trim() ?? '';
    if (value.isEmpty) return 'Không được để trống';
    if (value.length < 10) return 'Ghi rõ số nhà, phường/xã, tỉnh/thành';
    if (value.length > 200) return 'Tối đa 200 ký tự';
    if (RegExp(r'[\u0000-\u001F\u007F]').hasMatch(value)) {
      return 'Có ký tự không hợp lệ';
    }
    return null;
  }

  double? parsePercent(String value) {
    final normalized = value.trim().replaceAll(',', '.');
    if (!RegExp(r'^\d{1,3}(\.\d{1,2})?$').hasMatch(normalized)) return null;
    return double.tryParse(normalized);
  }

  DateTime? parseDate(String value) {
    final match = RegExp(r'^(\d{2})/(\d{2})/(\d{4})$').firstMatch(value);
    if (match == null) return null;
    final day = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final year = int.parse(match.group(3)!);
    if (year < 1900 || year > 2200) return null;
    final parsed = DateTime(year, month, day);
    return parsed.year == year && parsed.month == month && parsed.day == day
        ? parsed
        : null;
  }

  int _money(String? value) =>
      int.tryParse((value ?? '').replaceAll(RegExp(r'\D'), '')) ?? 0;
}
