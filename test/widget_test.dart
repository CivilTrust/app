import 'dart:ui';

import 'package:civiltrust_app/app/civiltrust_app.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart' show BackButton, ListView;

void main() {
  testWidgets('opens on the merged home/create page and supports back navigation', (
    tester,
  ) async {
    await tester.pumpWidget(const CivilTrustApp());
    await tester.pumpAndSettle();
    expect(find.text('Hợp đồng dân sự'), findsOneWidget);
    expect(find.text('Lưu bản nháp'), findsNothing);
    expect(find.text('Trang chủ'), findsOneWidget);

    await tester.ensureVisible(find.text('Chính sách quyền riêng tư'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chính sách quyền riêng tư'));
    await tester.pumpAndSettle();
    expect(find.text('Bản dự thảo'), findsOneWidget);
    expect(find.textContaining('91/2025/QH15'), findsWidgets);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView).first, const Offset(0, 3000));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tham gia ký'));
    await tester.pumpAndSettle();
    expect(find.text('Bên B tham gia ký'), findsOneWidget);

    // System back returns to previous tab (Home) instead of closing app.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Hợp đồng dân sự'), findsOneWidget);
  });

  testWidgets('shows the CivilTrust template chooser on merged home tab', (
    tester,
  ) async {
    await tester.pumpWidget(const CivilTrustApp());
    await tester.pumpAndSettle();

    expect(find.text('CivilTrust'), findsOneWidget);
    expect(find.text('Hợp đồng dân sự'), findsOneWidget);
    expect(find.text('Hợp đồng đặt cọc'), findsWidgets);
    expect(find.text('Hợp đồng vay tiền'), findsWidgets);
    expect(find.text('Lưu bản nháp'), findsNothing);
  });

  testWidgets('create flow fits a phone-sized viewport and back steps down', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const CivilTrustApp());
    await tester.pumpAndSettle();
    expect(find.text('Lưu bản nháp'), findsNothing);
    await tester.ensureVisible(find.text('Hợp đồng vay tiền'));
    await tester.tap(find.text('Hợp đồng vay tiền'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, 1000));
    await tester.pumpAndSettle();

    expect(find.text('Bước 2/6'), findsOneWidget);
    expect(find.text('Xác minh Bên A · Bên vay'), findsOneWidget);
    expect(find.text('Lưu bản nháp'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // System back steps from stage 1 back to stage 0 (Home/Templates).
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Hợp đồng dân sự'), findsOneWidget);
    expect(find.text('Lưu bản nháp'), findsNothing);
  });

  for (final size in const [Size(768, 1024), Size(1280, 800)]) {
    testWidgets('template chooser fits ${size.width.toInt()}px viewport', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const CivilTrustApp());
      await tester.pumpAndSettle();

      expect(find.text('Hợp đồng dân sự'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
