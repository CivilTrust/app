import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Starts the create flow with a template, by its short Figma name
/// ("Thuê nhà", "Vay tiền", "Đặt cọc", "Tất toán / hoàn trả").
///
/// On the app home this taps the dashboard tile (goes straight to step 2).
/// On the stand-alone page it selects the option card, then "Tiếp tục".
Future<void> chooseTemplate(WidgetTester tester, String shortTitle) async {
  final target = find.text(shortTitle).first;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
  final next = find.widgetWithText(FilledButton, 'Tiếp tục');
  if (next.evaluate().isNotEmpty) {
    await tester.tap(next.first);
    await tester.pumpAndSettle();
  }
}

/// Opens the template chooser with the "+" button in the nav bar.
Future<void> openChooser(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Tạo hợp đồng mới'));
  await tester.pumpAndSettle();
}
