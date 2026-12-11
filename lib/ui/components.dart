import 'package:flutter/material.dart';

import '../core/formatting/display_formatters.dart';
import 'app_theme.dart';

/// Centered max-width container with consistent outer page padding.
class PageContainer extends StatelessWidget {
  const PageContainer({
    required this.child,
    this.padding = AppLayout.pagePadding,
    this.maxWidth = AppLayout.maxContentWidth,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Padding(padding: padding, child: child),
    ),
  );
}

/// Small coloured label for a record state.
class StatusChip extends StatelessWidget {
  const StatusChip(this.label, {required this.tone, super.key});
  final String label;
  final AppTone tone;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: tone.bg(context),
      borderRadius: BorderRadius.circular(AppRadius.pill),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: tone.fg(context),
      ),
    ),
  );
}

/// Centered placeholder for empty lists.
class EmptyState extends StatelessWidget {
  const EmptyState({
    required this.icon,
    required this.title,
    this.message,
    this.action,
    super.key,
  });
  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
    child: Column(
      children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: AppPalette.of(context).fill,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 30, color: AppPalette.of(context).ink),
        ),
        const SizedBox(height: 14),
        Text(
          title,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        if (message != null) ...[
          const SizedBox(height: 6),
          Text(
            message!,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        if (action != null) ...[const SizedBox(height: 14), action!],
      ],
    ),
  );
}

/// One entry of a vertical progress timeline.
class TimelineEntry {
  const TimelineEntry(
    this.label, {
    this.done = false,
    this.current = false,
    this.at,
  });
  final String label;
  final bool done;
  final bool current;
  final DateTime? at;
}

class ProgressTimeline extends StatelessWidget {
  const ProgressTimeline({required this.entries, super.key});
  final List<TimelineEntry> entries;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (var i = 0; i < entries.length; i++)
        _TimelineRow(entry: entries[i], last: i == entries.length - 1),
    ],
  );
}

class _TimelineRow extends StatelessWidget {
  const _TimelineRow({required this.entry, required this.last});
  final TimelineEntry entry;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final palette = AppPalette.of(context);
    final color = entry.done || entry.current ? palette.signal : palette.line;
    final state = entry.done
        ? 'đã xong'
        : entry.current
        ? 'đang chờ'
        : 'chưa tới';
    return Semantics(
      label: '${entry.label}, $state',
      excludeSemantics: true,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 28,
              child: Column(
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: entry.done ? color : scheme.surface,
                      border: Border.all(
                        color: entry.current ? palette.signalTint : color,
                        width: entry.current ? 4 : 2,
                      ),
                    ),
                    child: entry.done
                        ? const Icon(Icons.check, size: 14, color: AppColors.ink)
                        : entry.current
                        ? Center(
                            child: Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: color,
                              ),
                            ),
                          )
                        : null,
                  ),
                  if (!last)
                    Expanded(
                      child: Container(
                        width: 2,
                        color: entry.done ? palette.signal : palette.line,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(bottom: last ? 0 : 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.label,
                      style: TextStyle(
                        fontWeight: entry.current
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: entry.done || entry.current
                            ? scheme.onSurface
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                    if (entry.at != null)
                      Text(
                        DisplayFormatters.dateTime(entry.at!),
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Confirmation before an action that cannot be undone. Bottom sheet on
/// phones, dialog on wider screens. Returns true only on explicit confirm.
Future<bool> confirmIrreversible(
  BuildContext context, {
  required String title,
  required List<String> points,
  required String confirmLabel,
  bool destructive = false,
}) async {
  final body = Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final point in points)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('•  '),
              Expanded(child: Text(point)),
            ],
          ),
        ),
      const SizedBox(height: 4),
      Text(
        'Thao tác này không thể hoàn tác.',
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: AppTone.warning.foreground,
        ),
      ),
    ],
  );
  List<Widget> buttons(BuildContext ctx) => [
    OutlinedButton(
      onPressed: () => Navigator.pop(ctx, false),
      child: const Text('Quay lại xem'),
    ),
    FilledButton(
      style: destructive
          ? FilledButton.styleFrom(
              backgroundColor: AppColors.alert,
              foregroundColor: AppColors.ink,
            )
          : null,
      onPressed: () => Navigator.pop(ctx, true),
      child: Text(confirmLabel),
    ),
  ];
  final phone = MediaQuery.sizeOf(context).width < AppBreakpoints.rail;
  final result = phone
      ? await showModalBottomSheet<bool>(
          context: context,
          showDragHandle: true,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (ctx) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(title, style: Theme.of(ctx).textTheme.headlineSmall),
                const SizedBox(height: 12),
                body,
                const SizedBox(height: 16),
                for (final button in buttons(ctx).reversed) ...[
                  button,
                  const SizedBox(height: 8),
                ],
              ],
            ),
          ),
        )
      : await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(title),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: body,
            ),
            actions: buttons(ctx),
          ),
        );
  return result == true;
}

/// Figma horizontal stepper: dots joined by a line, label under each dot.
/// Done = signal dot, current = larger signal dot with tint ring.
class StepDots extends StatelessWidget {
  const StepDots({
    required this.labels,
    required this.current,
    this.alert = false,
    super.key,
  });

  final List<String> labels;

  /// Paints the current step in the alert colour (e.g. payment dispute).
  final bool alert;

  /// Index of the current step; `labels.length` means everything is done.
  final int current;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Semantics(
      label: current >= labels.length
          ? 'Tiến trình: đã xong'
          : 'Tiến trình: ${labels[current]}',
      excludeSemantics: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: Column(
                children: [
                  SizedBox(
                    height: 18,
                    child: Row(
                      children: [
                        Expanded(
                          child: Container(
                            height: 2,
                            color: i == 0
                                ? Colors.transparent
                                : i <= current
                                ? AppColors.signal
                                : palette.line,
                          ),
                        ),
                        Container(
                          width: i == current ? 18 : 10,
                          height: i == current ? 18 : 10,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: alert && i == current
                                ? AppColors.alert
                                : i <= current
                                ? AppColors.signal
                                : palette.line,
                            border: i == current
                                ? Border.all(
                                    color: alert
                                        ? AppTone.danger.bg(context)
                                        : palette.signalTint,
                                    width: 3,
                                  )
                                : null,
                          ),
                        ),
                        Expanded(
                          child: Container(
                            height: 2,
                            color: i == labels.length - 1
                                ? Colors.transparent
                                : i < current
                                ? AppColors.signal
                                : palette.line,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    labels[i],
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: i == current
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: i == current ? palette.ink : palette.muted,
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

/// Compresses the 7-entry contract timeline into the Figma 5-step bar.
({List<String> labels, int current}) compactTimeline(
  List<TimelineEntry> entries,
) {
  String short(String label) => label.replaceFirst('Bên ', '');
  final labels = [
    'Soạn',
    entries.length > 2 ? short(entries[2].label) : 'A ký',
    entries.length > 3 ? short(entries[3].label) : 'B ký',
    'Trả tiền',
    'Xong',
  ];
  bool done(int i) => i < entries.length && entries[i].done;
  final steps = [done(1), done(2), done(3), done(5), done(6)];
  final current = steps.indexWhere((d) => !d);
  return (labels: labels, current: current == -1 ? labels.length : current);
}

/// Figma segmented control: ink pill on a fill track, equal-width options.
class SegmentedPills<T> extends StatelessWidget {
  const SegmentedPills({
    required this.options,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final List<(T, String)> options;
  final T value;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: palette.fill,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        children: [
          for (final (option, label) in options)
            Expanded(
              child: Semantics(
                button: true,
                selected: option == value,
                child: Material(
                  color: option == value ? palette.ink : Colors.transparent,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    onTap: onChanged == null ? null : () => onChanged!(option),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          child: Text(
                            label,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: option == value
                                  ? (dark ? AppColors.ink : Colors.white)
                                  : palette.body,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
