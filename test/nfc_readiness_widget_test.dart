import 'package:civiltrust_app/core/config/app_config.dart';
import 'package:civiltrust_app/features/agreements/create_agreement_page.dart';
import 'package:civiltrust_app/features/identity/identity_service.dart';
import 'package:civiltrust_app/features/identity/nfc_readiness_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('readiness is honest on narrow iPhone-sized viewport', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(
        home: NfcReadinessPage(mode: IdentityMode.verifiedNative),
      ),
    );
    expect(find.textContaining('iOS 26.2'), findsOneWidget);
    expect(find.textContaining('nhóm chưa có'), findsOneWidget);
    await tester.ensureVisible(find.text('Kiểm tra adapter hiện tại'));
    await tester.tap(find.text('Kiểm tra adapter hiện tại'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Chưa khả dụng:'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('native mode cannot advance A using a hidden mock reader', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
    const config = AppConfig(
      coordinatorBaseUrl: 'http://localhost:8788',
      notaryBaseUrl: '',
      rpcUrl: '',
      registryContract: '',
      chainId: 421614,
      notaryEnabled: false,
      identityMode: IdentityMode.verifiedNative,
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: CreateAgreementPage(config: config)),
      ),
    );
    await tester.ensureVisible(find.text('Hợp đồng đặt cọc'));
    await tester.tap(find.text('Hợp đồng đặt cọc'));
    await tester.pumpAndSettle();
    expect(find.text('Quét CCCD mock của Bên A'), findsNothing);
    await tester.ensureVisible(
      find.text('Không quét được MRZ? Nhập khóa thủ công'),
    );
    await tester.tap(find.text('Không quét được MRZ? Nhập khóa thủ công'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.widgetWithText(TextFormField, 'Số CCCD (12 số) / Hộ chiếu'),
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Số CCCD (12 số) / Hộ chiếu'),
      '001095000001',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Ngày sinh'),
      '15/08/1995',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Ngày hết hạn'),
      '15/08/2035',
    );
    await tester.ensureVisible(find.byType(CheckboxListTile).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.text('Mở khóa bằng thông tin dự phòng & Quét NFC'),
    );
    await tester.tap(
      find.text('Mở khóa bằng thông tin dự phòng & Quét NFC'),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('không chạy trên Web/Windows'), findsWidgets);
    expect(find.text('Tiếp tục xem lại'), findsNothing);
    expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
