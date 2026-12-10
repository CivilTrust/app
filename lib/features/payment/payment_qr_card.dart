import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/flow_widgets.dart';
import '../../core/formatting/display_formatters.dart';
import '../../core/models/agreement.dart';
import '../../ui/app_theme.dart';
import 'payment_details.dart';
import 'payment_qr_actions.dart';

class PaymentQrCard extends StatefulWidget {
  const PaymentQrCard({
    required this.draft,
    this.footer,
    this.actions = const PaymentQrActions(),
    super.key,
  });
  final AgreementDraft draft;
  final Widget? footer;
  final PaymentQrActions actions;
  @override
  State<PaymentQrCard> createState() => _PaymentQrCardState();
}

class _PaymentQrCardState extends State<PaymentQrCard> {
  PaymentDetails? details;
  Uint8List? png;
  var generation = 0;
  var imageFailed = false;
  var busy = false;
  String message = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(covariant PaymentQrCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.draft != widget.draft ||
        oldWidget.actions != widget.actions) {
      load();
    }
  }

  void load() {
    generation++;
    details = null;
    png = null;
    busy = false;
    imageFailed = false;
    message = '';
    try {
      details = PaymentDetails.fromDraft(widget.draft);
    } on FormatException {
      return;
    } on ArgumentError {
      return;
    }
    prepareImage(generation);
  }

  Future<void> prepareImage(int expected) async {
    try {
      final image = await widget.actions.render(details!.payload);
      if (!mounted || expected != generation) return;
      setState(() => png = image);
    } catch (_) {
      if (!mounted || expected != generation) return;
      setState(() => imageFailed = true);
    }
  }

  Future<void> copy(String value) async {
    final expected = generation;
    try {
      await Clipboard.setData(ClipboardData(text: value));
      if (mounted && expected == generation) {
        setState(
          () => message = 'Đã sao chép. Kiểm tra lại trong app ngân hàng.',
        );
      }
    } catch (_) {
      if (mounted && expected == generation) {
        setState(
          () => message = 'Không sao chép được. Bạn có thể chọn và sao chép phần thông tin bên dưới.',
        );
      }
    }
  }

  Future<void> imageAction({required bool share, Rect? origin}) async {
    final expected = generation;
    final data = png;
    final payment = details;
    if (busy || data == null || payment == null) return;
    setState(() {
      busy = true;
      message = '';
    });
    final fileBase =
        'civiltrust-vietqr-${PaymentDetails.purposeFor(widget.draft.id).split(' ').last}';
    try {
      // No image generation/network await before invoking the share API.
      if (share) {
        final outcome = await widget.actions.share(data, fileBase, origin!);
        if (mounted && expected == generation) {
          setState(
            () => message = switch (outcome) {
              QrShareOutcome.completed =>
                'Thao tác chia sẻ ảnh đã hoàn tất; chưa xác nhận chuyển tiền.',
              QrShareOutcome.dismissed => 'Đã hủy chia sẻ ảnh.',
              QrShareOutcome.unknown => 'Đã yêu cầu chia sẻ ảnh. Kiểm tra thao tác trên thiết bị; chưa xác nhận chuyển tiền.',
            },
          );
        }
      } else {
        await widget.actions.save(data, fileBase);
        if (mounted && expected == generation) {
          setState(
            () => message =
                'Đã yêu cầu tải ảnh QR. Kiểm tra Tệp/Tải về trên thiết bị.',
          );
        }
      }
    } catch (_) {
      if (mounted && expected == generation) {
        setState(
          () => message = share
              ? 'Thiết bị chưa chia sẻ được ảnh. Hãy dùng Tải ảnh QR hoặc sao chép thông tin.'
              : 'Chưa tải được ảnh. Hãy thử chia sẻ ảnh hoặc sao chép thông tin.',
        );
      }
    } finally {
      if (mounted && expected == generation) setState(() => busy = false);
    }
  }

  Widget detail(String label, String display, String value) => Builder(
    builder: (context) {
      final palette = AppPalette.of(context);
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: palette.divider)),
        ),
        child: Row(
          children: [
            Expanded(
              flex: 4,
              child: Text(
                label,
                style: TextStyle(fontSize: 13, color: palette.muted),
              ),
            ),
            Expanded(
              flex: 6,
              child: SelectableText(
                display,
                textAlign: TextAlign.end,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: palette.ink,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Sao chép $label',
              onPressed: () => copy(value),
              icon: Icon(Icons.copy, size: 18, color: palette.muted),
            ),
          ],
        ),
      );
    },
  );

  Widget _actionTile({
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
  }) => Builder(
    builder: (context) {
      final palette = AppPalette.of(context);
      return Material(
        color: palette.fill,
        borderRadius: AppRadius.large,
        child: InkWell(
          borderRadius: AppRadius.large,
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 20,
                    color: onPressed == null ? palette.muted : palette.ink,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: onPressed == null ? palette.muted : palette.ink,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final payment = details;
    if (payment == null) {
      return const TrustNotice(
        title: 'Chưa tạo được VietQR cho hồ sơ này',
        message:
            'Thông tin chuyển khoản thiếu, sai định dạng hoặc thuộc phiên bản chưa hỗ trợ. '
            'Không sửa hồ sơ đã ký để ép tạo QR; hãy kiểm tra và tạo phiên mới.',
      );
    }
    final palette = AppPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
          decoration: BoxDecoration(
            color: palette.fill,
            borderRadius: AppRadius.card,
          ),
          child: Column(
            children: [
              Text(
                'Số tiền cần chuyển cho Bên A',
                style: TextStyle(fontSize: 13, color: palette.muted),
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  DisplayFormatters.vnd(payment.amount).replaceAll(' VNĐ', '₫'),
                  style: TextStyle(
                    fontFamily: AppFonts.mono,
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                    color: palette.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: AppRadius.card,
            border: Border.all(color: palette.line),
          ),
          child: Column(
            children: [
              if (png != null)
                Image.memory(
                  png!,
                  width: 200,
                  height: 200,
                  filterQuality: FilterQuality.none,
                  semanticLabel: 'VietQR chuyển cho Bên A',
                )
              else if (imageFailed)
                TextButton(
                  onPressed: () {
                    setState(() => imageFailed = false);
                    prepareImage(generation);
                  },
                  child: const Text('Thử tạo lại ảnh QR'),
                )
              else
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: LinearProgressIndicator(),
                ),
              const SizedBox(height: 8),
              const Text(
                'Mở app ngân hàng và quét mã VietQR',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Color(0xFF6B6B6B)),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            Expanded(
              child: _actionTile(
                icon: Icons.download,
                label: 'Tải ảnh QR',
                onPressed: busy || png == null
                    ? null
                    : () => imageAction(share: false),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Builder(
                builder: (buttonContext) => _actionTile(
                  icon: Icons.ios_share,
                  label: 'Chia sẻ ảnh QR',
                  onPressed: busy || png == null
                      ? null
                      : () {
                          final box =
                              buttonContext.findRenderObject() as RenderBox;
                          imageAction(
                            share: true,
                            origin: box.localToGlobal(Offset.zero) & box.size,
                          );
                        },
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: _actionTile(
                icon: Icons.copy,
                label: 'Sao chép thông tin',
                onPressed: () => copy(payment.copyText),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
          decoration: BoxDecoration(
            borderRadius: AppRadius.card,
            border: Border.all(color: palette.line),
          ),
          child: Column(
            children: [
              detail('BIN ngân hàng', payment.bankBin, payment.bankBin),
              detail(
                'Số tài khoản',
                payment.accountNumber,
                payment.accountNumber,
              ),
              detail(
                'Tên do Bên A cung cấp',
                payment.accountName,
                payment.accountName,
              ),
              detail(
                'Số tiền',
                DisplayFormatters.vnd(payment.amount),
                payment.amount.toString(),
              ),
              detail('Nội dung chuyển khoản', payment.purpose, payment.purpose),
            ],
          ),
        ),
        if (payment.legacyReference) ...[
          const SizedBox(height: 8),
          const Text(
            'Hồ sơ cũ: giữ nội dung chuyển khoản đã dùng. Nội dung này có thể trùng với hồ sơ khác; kiểm tra cả tài khoản và số tiền.',
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        Text(
          'Dùng một điện thoại: lưu/chia sẻ ảnh, rồi chọn ảnh QR trong app ngân hàng nếu được hỗ trợ. '
          'Nếu không, sao chép thông tin và nhập tay. Đối chiếu tên người nhận do ngân hàng hiển thị, tài khoản, số tiền và nội dung trước khi xác nhận. '
          'CivilTrust chưa xác minh chủ tài khoản và không tự kiểm tra tiền đã đến. Hạn mức tùy ngân hàng.',
          style: TextStyle(fontSize: 12, height: 1.45, color: palette.muted),
        ),
        if (message.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(liveRegion: true, child: Text(message)),
          ),
        if (widget.footer != null) ...[
          const SizedBox(height: 16),
          widget.footer!,
        ],
      ],
    );
  }
}
