import 'package:flutter/material.dart';

import '../../ui/app_theme.dart';

/// CTA colour variants used by the Figma detail screens.
enum CtaStyle { signal, alert, ink }

ButtonStyle? ctaStyle(CtaStyle style) => switch (style) {
  CtaStyle.signal => null,
  CtaStyle.alert => FilledButton.styleFrom(
    backgroundColor: AppColors.alert,
    foregroundColor: AppColors.ink,
  ),
  CtaStyle.ink => FilledButton.styleFrom(
    backgroundColor: AppColors.ink,
    foregroundColor: Colors.white,
  ),
};

/// Bordered key/value table (Figma "Summary" card).
class InfoTable extends StatelessWidget {
  const InfoTable({required this.rows, super.key});

  /// Label → value; `mono` renders the value in JetBrains Mono.
  final List<({String label, String value, bool mono})> rows;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        borderRadius: AppRadius.card,
        border: Border.all(color: palette.line),
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 14),
              decoration: BoxDecoration(
                border: i == rows.length - 1
                    ? null
                    : Border(bottom: BorderSide(color: palette.divider)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 4,
                    child: Text(
                      rows[i].label,
                      style: TextStyle(fontSize: 13, color: palette.muted),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    flex: 6,
                    child: SelectableText(
                      rows[i].value,
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        fontSize: rows[i].mono ? 15 : 14,
                        fontWeight: FontWeight.w700,
                        fontFamily: rows[i].mono ? AppFonts.mono : null,
                        color: palette.ink,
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

({String label, String value, bool mono}) info(
  String label,
  String value, {
  bool mono = false,
}) => (label: label, value: value, mono: mono);

/// Grey note card with a speech icon: "Phản hồi của …", "Lý do".
class NoteCard extends StatelessWidget {
  const NoteCard({required this.label, required this.text, super.key});
  final String label;
  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.fill,
        borderRadius: AppRadius.large,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.chat_bubble_outline, size: 16, color: palette.muted),
              const SizedBox(width: 6),
              Text(label, style: TextStyle(fontSize: 12, color: palette.muted)),
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(
            text.isEmpty ? '(không có ghi chú)' : text,
            style: TextStyle(fontSize: 15, height: 1.4, color: palette.ink),
          ),
        ],
      ),
    );
  }
}

/// Soft blue lock note used for "what happens next" explanations.
class InfoNote extends StatelessWidget {
  const InfoNote(this.text, {this.icon = Icons.lock_outline, super.key});
  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: dark ? const Color(0xff1B2236) : const Color(0xffEEF2FF),
        borderRadius: AppRadius.large,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            size: 18,
            color: dark ? const Color(0xff9DB2F5) : AppColors.brand,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                height: 1.45,
                color: dark ? const Color(0xffC9D4FA) : AppColors.brand,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Tappable row with an icon tile, title, subtitle and chevron.
class LinkTile extends StatelessWidget {
  const LinkTile({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.trailing,
    super.key,
  });
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return InkWell(
      borderRadius: AppRadius.large,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: palette.fill,
                borderRadius: AppRadius.medium,
              ),
              child: Icon(icon, size: 20, color: palette.ink),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: palette.ink,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: TextStyle(fontSize: 13, color: palette.muted),
                    ),
                ],
              ),
            ),
            trailing ?? Icon(Icons.chevron_right, color: palette.muted),
          ],
        ),
      ),
    );
  }
}

/// One pinned CTA plus an optional text button under it (Figma footer).
class PinnedActions extends StatelessWidget {
  const PinnedActions({
    required this.label,
    required this.onPressed,
    this.style = CtaStyle.signal,
    this.secondaryLabel,
    this.onSecondary,
    this.icon,
    super.key,
  });
  final String label;
  final VoidCallback? onPressed;
  final CtaStyle style;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(
        top: false,
        child: Container(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: palette.divider)),
          ),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Align(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  icon == null
                      ? FilledButton(
                          style: ctaStyle(style),
                          onPressed: onPressed,
                          child: Text(label),
                        )
                      : FilledButton.icon(
                          style: ctaStyle(style),
                          onPressed: onPressed,
                          icon: Icon(icon),
                          label: Text(label),
                        ),
                  if (secondaryLabel != null)
                    TextButton(
                      onPressed: onSecondary,
                      style: TextButton.styleFrom(
                        foregroundColor: palette.ink,
                        minimumSize: const Size(0, 44),
                      ),
                      child: Text(
                        secondaryLabel!,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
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

/// Figma action sheet: title, optional description, body, one CTA.
/// [canSubmit] is re-evaluated on every rebuild of the sheet; call the
/// provided `refresh` from inputs to update it.
Future<bool> showActionSheet(
  BuildContext context, {
  required String title,
  String? description,
  required Widget Function(BuildContext context, VoidCallback refresh) body,
  required String confirmLabel,
  bool Function()? canSubmit,
  CtaStyle style = CtaStyle.signal,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, setState) {
        final palette = AppPalette.of(sheet);
        final enabled = canSubmit?.call() ?? true;
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(sheet).bottom,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(title, style: Theme.of(sheet).textTheme.headlineSmall),
                if (description != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    description,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.45,
                      color: palette.body,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.lg),
                body(sheet, () => setState(() {})),
                const SizedBox(height: AppSpacing.lg),
                FilledButton(
                  style: ctaStyle(style),
                  onPressed: enabled ? () => Navigator.pop(sheet, true) : null,
                  child: Text(confirmLabel),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
  return result == true;
}

/// Leading 48px round badge used on result screens (done / cancelled).
class ResultBadge extends StatelessWidget {
  const ResultBadge({required this.icon, this.positive = true, super.key});
  final IconData icon;
  final bool positive;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          color: positive ? AppColors.signal : palette.fill,
          shape: BoxShape.circle,
        ),
        child: Icon(
          icon,
          color: positive ? AppColors.ink : palette.body,
          size: 28,
        ),
      ),
    );
  }
}
