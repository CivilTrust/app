import 'package:civiltrust_app/core/models/identity_profile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Synthetic, internally consistent details: province 001, century digit
/// matching the birth year, no real person.
const syntheticPartyA = {
  'fullName': 'NGUYEN VAN AN',
  'dateOfBirth': '15/08/1995',
  'documentNumber': '001095000001',
  'issuedDate': '01/07/2021',
  'issuedBy': 'Bộ Công an',
  'address': 'Số 1 phố Thử Nghiệm, Cầu Giấy, Hà Nội',
};

const syntheticPartyB = {
  'fullName': 'TRAN THI BINH',
  'dateOfBirth': '22/03/1997',
  'documentNumber': '001197000002',
  'issuedDate': '02/07/2021',
  'issuedBy': 'Bộ Công an',
  'address': 'Số 2 phố Thử Nghiệm, Nam Từ Liêm, Hà Nội',
};

IdentityProfile syntheticProfile([
  Map<String, String> data = syntheticPartyA,
]) => IdentityProfile.create(
  fullName: data['fullName']!,
  dateOfBirth: data['dateOfBirth']!,
  documentType: 'can-cuoc',
  documentNumber: data['documentNumber']!,
  issuedDate: data['issuedDate']!,
  issuedBy: data['issuedBy']!,
  permanentAddress: data['address']!,
  currentAddress: data['address']!,
);

Finder _field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);

Finder _checkbox(String prefix) => find.byWidgetPredicate(
  (w) =>
      w is CheckboxListTile &&
      w.title is Text &&
      ((w.title! as Text).data ?? '').startsWith(prefix),
);

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Gives consent, fills the self-declared identity form and confirms it.
Future<void> completeSelfDeclaredIdentity(
  WidgetTester tester, {
  Map<String, String> data = syntheticPartyA,
  String confirmLabel = 'Xác nhận thông tin và tiếp tục',
}) async {
  await _tapVisible(tester, _checkbox('Tôi đã đọc thông báo trên'));
  void set(String label, String value) {
    tester.widget<TextField>(_field(label)).controller!.text = value;
  }

  set('Họ và tên', data['fullName']!);
  set('Ngày sinh', data['dateOfBirth']!);
  set('Số giấy tờ (12 số)', data['documentNumber']!);
  set('Ngày cấp', data['issuedDate']!);
  set('Nơi cấp', data['issuedBy']!);
  set('Địa chỉ thường trú', data['address']!);
  await tester.pump();
  await _tapVisible(tester, _checkbox('Tôi cam đoan'));
  await _tapVisible(tester, find.text(confirmLabel));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
}
