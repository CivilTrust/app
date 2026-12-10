import 'package:civiltrust_app/app/civiltrust_app.dart';
import 'package:civiltrust_app/features/artifacts/verify_bundle_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Web verificationOnly mode hides contract creation flow',
      (tester) async {
    await tester.pumpWidget(const CivilTrustApp(verificationOnly: true));
    await tester.pumpAndSettle();

    expect(find.text('Trang chủ'), findsOneWidget);
    expect(find.text('Kiểm chứng'), findsOneWidget);
    expect(find.text('Kiểm chứng hợp đồng'), findsOneWidget);

    expect(find.text('Tạo mới'), findsNothing);
    expect(find.text('Tham gia'), findsNothing);
    expect(find.text('Hồ sơ'), findsNothing);
    expect(find.text('Tạo hợp đồng'), findsNothing);

    await tester.tap(find.text('Mở Kiểm chứng'));
    await tester.pumpAndSettle();

    expect(find.byType(VerifyBundlePage), findsOneWidget);
  });
}
