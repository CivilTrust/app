import 'package:flutter/material.dart';

import '../ui/app_theme.dart';

/// Allows a tab's inner multi-step flow to intercept system Back presses
/// before the root scaffold pops tabs or exits the app.
class TabBackController {
  bool Function()? onBack;

  bool handleBack() => onBack?.call() ?? false;
}

/// Z1 page heading: display title (24, tight tracking) and a body subtitle.
class FlowHeader extends StatelessWidget {
  const FlowHeader({required this.title, required this.subtitle, super.key});
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.md, bottom: AppSpacing.lg),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: AppSpacing.sm),
        Text(
          subtitle,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: AppPalette.of(context).body),
        ),
      ],
    ),
  );
}

/// Z1 flow stepper: "Bước x/n" + current label, then one bar per step.
class FlowProgress extends StatelessWidget {
  const FlowProgress({required this.current, required this.labels, super.key});
  final int current;
  final List<String> labels;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final safeCurrent = current.clamp(0, labels.length - 1);
    return Semantics(
      label:
          'Bước ${safeCurrent + 1} trên ${labels.length}: ${labels[safeCurrent]}',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Bước ${safeCurrent + 1}/${labels.length}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: palette.ink,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  labels[safeCurrent],
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: palette.muted),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              for (var i = 0; i < labels.length; i++) ...[
                Expanded(
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                      color: i <= safeCurrent ? palette.ink : palette.line,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                if (i < labels.length - 1) const SizedBox(width: 4),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// Z1 card: r16, 1px line, title 17/600 with a 36px icon tile.
class SectionCard extends StatelessWidget {
  const SectionCard({required this.child, this.title, this.icon, super.key});
  final Widget child;
  final String? title;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Card(
      child: Padding(
        padding: AppLayout.cardPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title != null) ...[
              Row(
                children: [
                  if (icon != null) ...[
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: palette.fill,
                        borderRadius: AppRadius.medium,
                      ),
                      child: Icon(icon, size: 20, color: palette.ink),
                    ),
                    const SizedBox(width: AppSpacing.md),
                  ],
                  Expanded(
                    child: Text(
                      title!,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
            ],
            child,
          ],
        ),
      ),
    );
  }
}

class IdentitySummary extends StatelessWidget {
  const IdentitySummary({
    required this.identity,
    required this.role,
    this.trailing,
    super.key,
  });
  final Map<String, dynamic> identity;
  final String role;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final attributes = Map<String, dynamic>.from(
      identity['attributes'] as Map? ?? {},
    );
    final source = identity['source']?.toString() ?? '';
    final assurance = identity['assurance']?.toString() ?? '';
    final selfDeclared =
        source == 'self-declared' || assurance == 'selfDeclared';
    final isMock = source == 'mock' || assurance == 'mock';
    final isChip = source == 'icao9303-nfc';
    final chipVerified =
        isChip &&
        (assurance == 'chipAuthenticated' || assurance == 'dataAuthenticated');
    final tone = selfDeclared
        ? AppTone.info
        : chipVerified
        ? AppTone.success
        : isMock
        ? AppTone.mock
        : AppTone.warning;
    final trustLabel = selfDeclared
        ? 'THÔNG TIN TỰ KHAI — CHƯA XÁC MINH BẰNG CHIP CĂN CƯỚC'
        : chipVerified
        ? assurance == 'chipAuthenticated'
              ? 'ĐÃ XÁC THỰC CHIP (ACTIVE AUTH)'
              : 'ĐÃ XÁC THỰC DỮ LIỆU CHIP (CSCA SOD)'
        : isChip
        ? 'ĐÃ ĐỌC CHIP — CHƯA XÁC MINH CSCA'
        : isMock
        ? 'DỮ LIỆU MÔ PHỎNG — CHƯA XÁC THỰC CHIP CCCD'
        : 'CHƯA XÁC MINH';
    final palette = AppPalette.of(context);
    final docLabel = switch (attributes['documentType']) {
      'ho-chieu' => 'Hộ chiếu',
      'cccd' => 'CCCD',
      _ => selfDeclared ? 'Căn cước' : 'CCCD',
    };
    final address = attributes['permanentAddress']?.toString() ?? '';
    final current = attributes['currentAddress']?.toString() ?? '';
    final muted = TextStyle(color: palette.body, fontSize: 13, height: 1.45);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.fill,
        borderRadius: AppRadius.card,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: AppRadius.medium,
            ),
            child: Icon(Icons.badge_outlined, color: palette.ink, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$role · ${attributes['fullName'] ?? identity['displayName'] ?? ''}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 2),
                Text(
                  '$docLabel: ${identity['documentNumberMasked'] ?? attributes['documentNumber'] ?? ''}',
                  style: muted,
                ),
                if ((attributes['issuedDate'] ?? '').toString().isNotEmpty)
                  Text(
                    'Cấp ngày ${attributes['issuedDate']} · ${attributes['issuedBy'] ?? ''}',
                    style: muted,
                  ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: MaskedIdNote(),
                ),
                Text(
                  'Ngày sinh: ${attributes['dateOfBirth'] ?? ''}',
                  style: muted,
                ),
                Text('Thường trú: $address', style: muted),
                if (current.isNotEmpty && current != address)
                  Text('Nơi ở hiện tại: $current', style: muted),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: tone.bg(context),
                    borderRadius: AppRadius.medium,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(tone.icon, size: 16, color: tone.fg(context)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          trustLabel,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: tone.fg(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Z1 notice: tinted block, r12, no outline.
class TrustNotice extends StatelessWidget {
  const TrustNotice({
    required this.title,
    required this.message,
    this.tone = AppTone.warning,
    this.icon,
    super.key,
  });

  final String title;
  final String message;
  final AppTone tone;

  /// Overrides the tone's default icon (e.g. a lock for privacy notes).
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: title,
    child: Container(
      padding: AppLayout.compactPadding,
      decoration: BoxDecoration(
        color: tone.bg(context),
        borderRadius: AppRadius.large,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon ?? tone.icon, size: 20, color: tone.fg(context)),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(color: tone.fg(context)),
                ),
                const SizedBox(height: 2),
                Text(
                  message,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: AppPalette.of(context).body),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// Removes Dart exception prefixes so users never see "Bad state:" etc.
String friendlyError(Object error) {
  var text = error.toString();
  for (final prefix in const [
    'Bad state: ',
    'FormatException: ',
    'Exception: ',
    'Invalid argument(s): ',
  ]) {
    if (text.startsWith(prefix)) text = text.substring(prefix.length);
  }
  return text.trim().isEmpty ? 'Đã xảy ra lỗi không xác định.' : text.trim();
}

/// Inline status line used by multi-step flows. Errors are announced to
/// assistive technology as live regions.
class StatusMessage extends StatelessWidget {
  const StatusMessage(this.message, {this.tone = AppTone.success, super.key});
  final String message;
  final AppTone tone;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      padding: AppLayout.compactPadding,
      decoration: BoxDecoration(
        color: tone.bg(context),
        borderRadius: AppRadius.large,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(tone.icon, size: 20, color: tone.fg(context)),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: tone.fg(context),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Figma upload area: dashed r16 outline on fill, icon tile, two lines.
class DropZone extends StatelessWidget {
  const DropZone({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Semantics(
      button: true,
      label: title,
      excludeSemantics: true,
      onTap: onTap,
      child: CustomPaint(
        foregroundPainter: _DashedBorderPainter(color: palette.muted),
        child: Material(
          color: palette.fill,
          borderRadius: AppRadius.card,
          child: InkWell(
            borderRadius: AppRadius.card,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 16),
              child: Column(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: AppRadius.large,
                    ),
                    child: Icon(icon, color: palette.ink),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: palette.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: palette.muted),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(0.75),
          const Radius.circular(16),
        ),
      );
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 10) {
        canvas.drawPath(metric.extractPath(d, d + 6), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter old) => old.color != color;
}

/// True when an error comes from the same-card guard (A and B scanned the
/// same CCCD/Passport within one agreement).
bool isSameCardError(String message) =>
    message.contains('cùng CCCD') || message.contains('cùng một CCCD');

/// Inline status, upgraded to a dedicated explanation for known cases.
Widget flowMessage(String message, AppTone tone) => isSameCardError(message)
    ? const SameCardNotice()
    : StatusMessage(message, tone: tone);

/// Figma "Không thể tự ký với chính mình": shown when the scanned card
/// matches the other party's card in this agreement.
class SameCardNotice extends StatelessWidget {
  const SameCardNotice({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppTone.danger.bg(context),
          borderRadius: AppRadius.card,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: AppRadius.medium,
                  ),
                  child: Icon(
                    Icons.person_off_outlined,
                    color: AppTone.danger.fg(context),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(
                    'Không thể tự ký với chính mình',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: palette.ink,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'Giấy tờ vừa quét trùng với CCCD / hộ chiếu của bên kia trong hợp đồng này. '
              'Mỗi bên phải dùng giấy tờ của chính mình, trên điện thoại của mình.',
              style: TextStyle(fontSize: 14, height: 1.45, color: palette.body),
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.lock_outline, size: 16, color: palette.muted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'App so khớp bằng mã băm riêng của hợp đồng này; không lưu và không gửi số giấy tờ.',
                    style: TextStyle(fontSize: 12, color: palette.muted),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Figma privacy note under an identity: the ID number is censored in the
/// contract, PDF and ZIP; only a salted commitment allows later matching.
class MaskedIdNote extends StatelessWidget {
  const MaskedIdNote({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.visibility_off_outlined, size: 14, color: palette.muted),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            'Số giấy tờ được che giữa trong hợp đồng, PDF và gói ZIP. Người có gói hồ sơ vẫn đối chiếu được ở tab Kiểm tra.',
            style: TextStyle(fontSize: 12, height: 1.4, color: palette.muted),
          ),
        ),
      ],
    );
  }
}
