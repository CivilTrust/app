import 'dart:ui';

import 'package:civiltrust_app/app/civiltrust_app.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart' show BackButton, ListView;

import 'helpers/create_flow.dart';

void main() {
  testWidgets(
    'opens on the Figma home dashboard and supports back navigation',
    (tester) async {
      await tester.pumpWidget(const CivilTrustApp());
      await tester.pumpAndSettle();
      expect(find.text('Tạo hợp đồng mới'), findsOneWidget);
      expect(find.text('Gần đây'), findsOneWidget);
      expect(find.text('Lưu bản nháp'), findsNothing);
      expect(find.text('Trang chủ'), findsOneWidget);

      // Legal pages live in the "Thêm" sheet (Figma M1) on Hồ sơ.
      await tester.tap(find.text('Hồ sơ'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Thêm'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chính sách quyền riêng tư'));
      await tester.pumpAndSettle();
      expect(find.text('Bản dự thảo'), findsOneWidget);
      expect(find.textContaining('91/2025/QH15'), findsWidgets);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Tham gia'));
      await tester.pumpAndSettle();
      expect(find.text('Tham gia hợp đồng'), findsOneWidget);

      // System back returns to the previous tab instead of closing the app.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Tham gia hợp đồng'), findsNothing);
    },
  );

  testWidgets('home shows the template grid; "+" opens the chooser', (
    tester,
  ) async {
    await tester.pumpWidget(const CivilTrustApp());
    await tester.pumpAndSettle();

    for (final label in ['Thuê nhà', 'Vay tiền', 'Đặt cọc', 'Tất toán']) {
      expect(find.text(label), findsOneWidget);
    }
    await openChooser(tester);
    expect(find.text('Bạn muốn lập hợp đồng gì?'), findsOneWidget);
    expect(find.text('Bước 1/4'), findsOneWidget);
    expect(find.text('Tất toán / hoàn trả'), findsOneWidget);
    expect(find.text('Lưu bản nháp'), findsNothing);

    // Back from the chooser returns to the dashboard.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Gần đây'), findsOneWidget);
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
    await chooseTemplate(tester, 'Vay tiền');
    await tester.drag(find.byType(ListView).first, const Offset(0, 1000));
    await tester.pumpAndSettle();

    expect(find.text('Bước 2/4'), findsOneWidget);
    expect(find.text('Xác minh Bên A · Bên cho vay'), findsOneWidget);
    expect(find.text('Lưu bản nháp'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // System back steps from the identity step back to the dashboard.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Gần đây'), findsOneWidget);
    expect(find.text('Lưu bản nháp'), findsNothing);
  });

  for (final size in const [Size(768, 1024), Size(1280, 800)]) {
    testWidgets('home fits ${size.width.toInt()}px viewport', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const CivilTrustApp());
      await tester.pumpAndSettle();

      expect(find.text('Tạo hợp đồng mới'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
