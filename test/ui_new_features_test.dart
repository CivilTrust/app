import 'package:civiltrust_app/app/flow_widgets.dart';
import 'package:civiltrust_app/features/identity/document_guide.dart';
import 'package:civiltrust_app/ui/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child) => MaterialApp(
  theme: buildAppTheme(),
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  testWidgets('same-card guard error shows the dedicated notice', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        flowMessage(
          'Không thể tự ký hợp đồng với chính mình (cùng CCCD / Hộ chiếu với Bên A).',
          AppTone.danger,
        ),
      ),
    );
    expect(find.text('Không thể tự ký với chính mình'), findsOneWidget);
    expect(find.byType(StatusMessage), findsNothing);
  });

  testWidgets('other errors keep the plain status line', (tester) async {
    await tester.pumpWidget(_host(flowMessage('Lỗi mạng', AppTone.danger)));
    expect(find.byType(SameCardNotice), findsNothing);
    expect(find.text('Lỗi mạng'), findsOneWidget);
  });

  testWidgets('passport guide shows 2-line MRZ and cover-tap steps', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(const DocumentGuide(document: ScanDocument.passport)),
    );
    expect(find.textContaining('2 dòng ký tự dài'), findsOneWidget);
    expect(find.textContaining('bìa có biểu tượng chip'), findsOneWidget);
    expect(ScanDocument.passport.manualNumberLabel, 'Số hộ chiếu');
  });
}
