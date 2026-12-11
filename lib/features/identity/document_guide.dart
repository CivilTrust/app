import 'package:flutter/material.dart';

import '../../ui/app_theme.dart';

/// Which physical document the user is about to scan. Only drives guidance:
/// the OCR accepts either MRZ format (TD1 for CCCD, TD3 for passports).
enum ScanDocument { cccd, passport }

extension ScanDocumentText on ScanDocument {
  String get label => this == ScanDocument.cccd ? 'CCCD gắn chip' : 'Hộ chiếu';

  String get optionTitle =>
      this == ScanDocument.cccd ? 'Quét chip CCCD' : 'Quét chip hộ chiếu';

  String get optionSubtitle => this == ScanDocument.cccd
      ? 'Quét 3 dòng mã ở mặt sau thẻ rồi chạm thẻ vào lưng máy (Android).'
      : 'Quét 2 dòng mã dưới trang ảnh rồi áp bìa hộ chiếu vào lưng máy (Android).';

  List<String> get steps => this == ScanDocument.cccd
      ? const [
          'Lật mặt sau thẻ. Đưa 3 dòng ký tự ở cuối thẻ vào khung quét.',
          'Đặt thẻ lên bàn, áp giữa lưng điện thoại lên thẻ và giữ yên 3–5 giây để quét NFC.',
          'Không lưu ảnh giấy tờ; chỉ giữ khóa mở chip tạm thời trong máy.',
        ]
      : const [
          'Mở trang có ảnh. Đưa 2 dòng ký tự dài ở cuối trang vào khung quét.',
          'Gập hộ chiếu, áp lưng điện thoại lên bìa có biểu tượng chip và giữ yên 3–5 giây để quét NFC.',
          'Không lưu ảnh giấy tờ; chỉ giữ khóa mở chip tạm thời trong máy.',
        ];

  String get manualNumberLabel =>
      this == ScanDocument.cccd ? 'Số CCCD (12 số) / Hộ chiếu' : 'Số hộ chiếu';

  String get manualNumberHint =>
      this == ScanDocument.cccd ? 'VD: 001095000001' : 'VD: C1234567';

  String get tapHint => this == ScanDocument.cccd
      ? 'Áp thẻ CCCD vào lưng điện thoại…'
      : 'Áp bìa hộ chiếu vào lưng điện thoại…';
}

/// Illustration + numbered steps showing where the MRZ and chip are.
class DocumentGuide extends StatelessWidget {
  const DocumentGuide({required this.document, super.key});
  final ScanDocument document;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.fill,
        borderRadius: AppRadius.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Semantics(
              label: document == ScanDocument.cccd
                  ? 'Hình minh họa mặt sau CCCD, 3 dòng mã ở cuối thẻ'
                  : 'Hình minh họa trang ảnh hộ chiếu, 2 dòng mã ở cuối trang',
              child: SizedBox(
                width: 220,
                height: document == ScanDocument.cccd ? 139 : 156,
                child: CustomPaint(
                  painter: _DocumentPainter(
                    document: document,
                    paper: palette.surface,
                    line: palette.line,
                    ink: palette.muted,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          for (final (i, step) in document.steps.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: palette.ink,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '${i + 1}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: palette.surface,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      step,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.45,
                        color: palette.body,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _DocumentPainter extends CustomPainter {
  const _DocumentPainter({
    required this.document,
    required this.paper,
    required this.line,
    required this.ink,
  });

  final ScanDocument document;
  final Color paper;
  final Color line;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final card = RRect.fromRectAndRadius(
      rect.deflate(1),
      Radius.circular(document == ScanDocument.cccd ? 12 : 6),
    );
    canvas.drawRRect(card, Paint()..color = paper);
    canvas.drawRRect(
      card,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    final grey = Paint()..color = line;
    final w = size.width, h = size.height;
    final mrzLines = document == ScanDocument.cccd ? 3 : 2;
    if (document == ScanDocument.cccd) {
      // Back of CCCD: fingerprint boxes + chip at the top, text lines.
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.07, h * 0.12, w * 0.16, h * 0.26),
          const Radius.circular(4),
        ),
        Paint()..color = const Color(0xFFE2C46B),
      );
      for (var i = 0; i < 3; i++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w * 0.32, h * (0.13 + i * 0.09), w * 0.58, 5),
            const Radius.circular(3),
          ),
          grey,
        );
      }
    } else {
      // Passport data page: photo + text lines.
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.06, h * 0.1, w * 0.24, h * 0.42),
          const Radius.circular(4),
        ),
        grey,
      );
      for (var i = 0; i < 4; i++) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w * 0.36, h * (0.12 + i * 0.1), w * 0.56, 5),
            const Radius.circular(3),
          ),
          grey,
        );
      }
    }
    // Highlighted MRZ band.
    final bandTop = h - 12 - mrzLines * 12.0;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.04, bandTop - 6, w * 0.92, mrzLines * 12.0 + 8),
        const Radius.circular(6),
      ),
      Paint()..color = AppColors.signal.withValues(alpha: 0.35),
    );
    final mono = Paint()..color = ink;
    for (var i = 0; i < mrzLines; i++) {
      final y = bandTop + i * 12.0;
      for (var x = w * 0.07; x < w * 0.92; x += 7) {
        canvas.drawRect(Rect.fromLTWH(x, y, 4.5, 6), mono);
      }
    }
  }

  @override
  bool shouldRepaint(_DocumentPainter old) =>
      old.document != document || old.paper != paper || old.ink != ink;
}
