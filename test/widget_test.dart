import 'dart:ui';

import 'package:civiltrust_app/app/civiltrust_app.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart'
    show
        BackButton,
        ListView,
        NavigationBar,
        NavigationRail,
        Scrollable;

void main() {
  testWidgets('opens on the harmonized home page and supports back navigation', (
    tester,
  ) async {
    await tester.pumpWidget(const CivilTrustApp());
    await tester.pumpAndSettle();
    expect(find.text('Hợp đồng dân sự'), findsOneWidget);
    expect(find.text('Chọn nhanh mẫu hợp đồng'), findsOneWidget);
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

  testWidgets('shows the CivilTrust template chooser', (tester) async {
    await tester.pumpWidget(const CivilTrustApp());
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Tạo mới'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('CivilTrust'), findsOneWidget);
    expect(find.text('Tạo hợp đồng mới'), findsOneWidget);
    expect(find.text('Hợp đồng đặt cọc'), findsWidgets);
    expect(find.text('Hợp đồng vay tiền'), findsWidgets);
  });

  testWidgets('create flow fits a phone-sized viewport', (tester) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const CivilTrustApp());
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Tạo mới'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -500));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hợp đồng vay tiền').last);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, 1000));
    await tester.pumpAndSettle();

    expect(find.text('Bước 2/6'), findsOneWidget);
    expect(find.text('Xác minh Bên A · Bên vay'), findsOneWidget);
    expect(tester.takeException(), isNull);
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
      final navFinder = size.width >= 840
          ? find.descendant(
              of: find.byType(NavigationRail),
              matching: find.text('Tạo mới'),
            )
          : find.descendant(
              of: find.byType(NavigationBar),
              matching: find.text('Tạo mới'),
            );
      await tester.tap(navFinder);
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();

      expect(find.text('Tạo hợp đồng mới'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
