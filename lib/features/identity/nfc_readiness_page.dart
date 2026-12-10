import 'package:flutter/material.dart';

import '../../app/flow_widgets.dart';
import '../../ui/app_theme.dart';
import 'csca_trust_store_loader.dart';
import 'icao_pkd_parser.dart';
import 'identity_service.dart';

/// Diagnostics only: no read, no personal data, no network or export.
class NfcReadinessPage extends StatefulWidget {
  const NfcReadinessPage({required this.mode, super.key});
  final IdentityMode mode;
  @override
  State<NfcReadinessPage> createState() => _NfcReadinessPageState();
}

class _NfcReadinessPageState extends State<NfcReadinessPage> {
  late final service = IdentityService.forMode(widget.mode);
  IdentityCapability? result;
  CscaTrustStore? trustStore;
  String? trustStoreError;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    _loadTrustStore();
  }

  Future<void> _loadTrustStore() async {
    try {
      final loaded = await CscaTrustStoreLoader.load();
      if (!mounted) return;
      setState(() => trustStore = loaded);
    } catch (e) {
      if (!mounted) return;
      setState(() => trustStoreError = '$e');
    }
  }
  @override
  void dispose() {
    service.dispose();
    super.dispose();
  }

  Future<void> check() async {
    setState(() {
      busy = true;
      result = null;
    });
    final capability = await service.capability();
    if (!mounted) return;
    setState(() {
      result = capability;
      busy = false;
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('NFC readiness · G0/G1')),
    body: ListView(
      padding: AppLayout.pagePadding,
      children: [
        TrustNotice(title: 'Trạng thái NFC', message: service.notice),
        const SizedBox(height: AppSpacing.md),
        SectionCard(
          title: 'Các điều kiện còn thiếu',
          icon: Icons.nfc,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Chế độ build: ${widget.mode.name}'),
              const Text(
                'Thiết bị đã xác nhận: iPhone 12, iOS 26.2. Chưa kiểm NFC native.',
              ),
              const Text(
                'Apple Developer team / App Store Connect: nhóm chưa có; signing / TestFlight bị chặn.',
              ),
              const Text(
                'macOS CI: cần cấu hình và chạy thực tế; Windows không build iOS native.',
              ),
              const SizedBox(height: 8),
              if (trustStore != null) ...[
                Text(
                  'Trust anchor ICAO PKD (${trustStore!.version}): '
                  '${trustStore!.certificates.length} chứng thư CSCA / '
                  '${trustStore!.countries.length} quốc gia.',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  trustStore!.hasVietnamEPassportCsca
                      ? 'CSCA Hộ chiếu Việt Nam: Đã sẵn sàng offline (CSCA ePassport Vietnam).'
                      : 'CSCA Hộ chiếu Việt Nam: Chưa tìm thấy.',
                ),
                const Text(
                  'Lưu ý CCCD gắn chip: Dùng chung chuẩn ICAO 9303 nhưng cần chứng thư CSCA riêng của Cục C06 (Bộ Công An) để kiểm chuỗi gốc.',
                ),
              ] else if (trustStoreError != null)
                Text('Không tải được Master List: $trustStoreError')
              else
                const Text('Đang tải ICAO PKD CSCA Master List...'),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: busy ? null : check,
                child: const Text('Kiểm tra adapter hiện tại'),
              ),
              if (busy) const LinearProgressIndicator(),
              if (result != null)
                Text(
                  '${result!.available ? 'Adapter khả dụng' : 'Chưa khả dụng'}: ${result!.message}',
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Trang này không quét thẻ, không yêu cầu CCCD, không gọi coordinator hoặc upload dữ liệu. Reader mock khả dụng không có nghĩa NFC thật hoạt động. Đọc chip, xác thực chip và xác thực chủ thẻ là ba kết quả khác nhau.',
        ),
      ],
    ),
  );
}
