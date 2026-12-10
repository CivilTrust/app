import 'package:flutter/material.dart';

import '../ui/app_theme.dart';

/// Allows a tab's inner multi-step flow to intercept system Back presses
/// before the root scaffold pops tabs or exits the app.
class TabBackController {
  bool Function()? onBack;

  bool handleBack() => onBack?.call() ?? false;
}

class FlowHeader extends StatelessWidget {
  const FlowHeader({required this.title, required this.subtitle, super.key});
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.md),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: AppSpacing.xs),
        Text(
          subtitle,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
  );
}

class FlowProgress extends StatelessWidget {
  const FlowProgress({required this.current, required this.labels, super.key});
  final int current;
  final List<String> labels;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth < 620) {
        final safeCurrent = current.clamp(0, labels.length - 1);
        return Semantics(
          label:
              'Bước ${safeCurrent + 1} trên ${labels.length}: ${labels[safeCurrent]}',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Bước ${safeCurrent + 1}/${labels.length}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      labels[safeCurrent],
                      textAlign: TextAlign.end,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: (safeCurrent + 1) / labels.length,
                minHeight: 7,
                borderRadius: BorderRadius.circular(8),
              ),
            ],
          ),
        );
      }
      return Row(
        children: [
          for (var i = 0; i < labels.length; i++) ...[
            Expanded(
              child: Column(
                children: [
                  CircleAvatar(
                    radius: 15,
                    backgroundColor: i <= current
                        ? Theme.of(context).colorScheme.primary
                        : AppColors.border,
                    foregroundColor: i <= current
                        ? Colors.white
                        : AppColors.inkMuted,
                    child: i < current
                        ? const Icon(Icons.check, size: 17)
                        : Text(
                            '${i + 1}',
                            style: const TextStyle(fontSize: 12),
                          ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    labels[i],
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: i == current
                          ? FontWeight.w700
                          : FontWeight.normal,
                    ),
                  ),
                ],
              ),
            ),
            if (i < labels.length - 1)
              Container(
                width: constraints.maxWidth > 650 ? 35 : 10,
                height: 2,
                color: i < current
                    ? Theme.of(context).colorScheme.primary
                    : AppColors.border,
              ),
          ],
        ],
      );
    },
  );
}

class SectionCard extends StatelessWidget {
  const SectionCard({required this.child, this.title, this.icon, super.key});
  final Widget child;
  final String? title;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: AppLayout.cardPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null) ...[
            Row(
              children: [
                if (icon != null)
                  Icon(
                    icon,
                    size: 19,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                if (icon != null) const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    title!,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          child,
        ],
      ),
    ),
  );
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
    final docLabel = switch (attributes['documentType']) {
      'ho-chieu' => 'Hộ chiếu',
      'cccd' => 'CCCD',
      _ => selfDeclared ? 'Căn cước' : 'CCCD',
    };
    final address = attributes['permanentAddress']?.toString() ?? '';
    final current = attributes['currentAddress']?.toString() ?? '';
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tone.bg(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tone.bd(context)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            backgroundColor: tone.bd(context),
            child: Icon(Icons.person_outline, color: tone.fg(context)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$role · ${attributes['fullName'] ?? identity['displayName'] ?? ''}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  '$docLabel: ${attributes['documentNumber'] ?? identity['documentNumberMasked'] ?? ''}',
                ),
                if ((attributes['issuedDate'] ?? '').toString().isNotEmpty)
                  Text(
                    'Cấp ngày ${attributes['issuedDate']} · ${attributes['issuedBy'] ?? ''}',
                  ),
                Text('Ngày sinh: ${attributes['dateOfBirth'] ?? ''}'),
                Text('Thường trú: $address'),
                if (current.isNotEmpty && current != address)
                  Text('Nơi ở hiện tại: $current'),
                const SizedBox(height: 4),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(tone.icon, size: 17, color: tone.fg(context)),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        selfDeclared
                            ? 'THÔNG TIN TỰ KHAI — CHƯA XÁC MINH BẰNG CHIP CĂN CƯỚC'
                            : 'DỮ LIỆU MÔ PHỎNG — CHƯA XÁC THỰC CHIP CCCD',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: tone.fg(context),
                        ),
                      ),
                    ),
                  ],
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
        borderRadius: AppRadius.medium,
        border: Border.all(color: tone.bd(context)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(tone.icon, size: 18, color: tone.fg(context)),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: tone.fg(context),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  message,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurface,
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
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: tone.bg(context),
        borderRadius: AppRadius.medium,
        border: Border.all(color: tone.bd(context)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(tone.icon, size: 18, color: tone.fg(context)),
          const SizedBox(width: AppSpacing.sm),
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
