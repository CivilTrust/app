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
    padding: const EdgeInsets.only(top: AppSpacing.xs, bottom: AppSpacing.lg),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: AppSpacing.sm),
        Text(
          subtitle,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: AppPalette.of(context).body,
          ),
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
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 620;
        return Semantics(
          label:
              'Bước ${safeCurrent + 1} trên ${labels.length}: ${labels[safeCurrent]}',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!wide)
                Row(
                  children: [
                    Text(
                      'Bước ${safeCurrent + 1}/${labels.length}',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        labels[safeCurrent],
                        textAlign: TextAlign.end,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: palette.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              if (!wide) const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  for (var i = 0; i < labels.length; i++) ...[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            height: 4,
                            decoration: BoxDecoration(
                              color: i <= safeCurrent ? palette.ink : palette.line,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          if (wide) ...[
                            const SizedBox(height: 6),
                            Text(
                              labels[i],
                              maxLines: 2,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: i == safeCurrent
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: i <= safeCurrent
                                    ? palette.ink
                                    : palette.muted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (i < labels.length - 1) const SizedBox(width: 4),
                  ],
                ],
              ),
            ],
          ),
        );
      },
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
    final selfDeclared = identity['source'] == 'self-declared';
    final tone = selfDeclared ? AppTone.info : AppTone.mock;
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
                  '$docLabel: ${attributes['documentNumber'] ?? identity['documentNumberMasked'] ?? ''}',
                  style: muted,
                ),
                if ((attributes['issuedDate'] ?? '').toString().isNotEmpty)
                  Text(
                    'Cấp ngày ${attributes['issuedDate']} · ${attributes['issuedBy'] ?? ''}',
                    style: muted,
                  ),
                Text('Ngày sinh: ${attributes['dateOfBirth'] ?? ''}', style: muted),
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
                          selfDeclared
                              ? 'THÔNG TIN TỰ KHAI — CHƯA XÁC MINH BẰNG CHIP CĂN CƯỚC'
                              : 'DỮ LIỆU MÔ PHỎNG — CHƯA XÁC THỰC CHIP CCCD',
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
    super.key,
  });

  final String title;
  final String message;
  final AppTone tone;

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
          Icon(tone.icon, size: 20, color: tone.fg(context)),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: tone.fg(context),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  message,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppPalette.of(context).body,
                  ),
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
