import 'package:flutter/material.dart';

import '../ui/app_theme.dart';

/// One row of the Figma M1 "Menu Thêm" sheet.
class MoreMenuEntry {
  const MoreMenuEntry({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.keepOpen = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  /// Leave the sheet open after the tap (e.g. theme toggle).
  final bool keepOpen;
}

/// Bottom sheet with icon tiles, titles and chevrons (Figma M1).
/// [entriesBuilder] is re-run after each tap so live rows can update.
Future<void> showMoreMenuSheet(
  BuildContext context,
  List<MoreMenuEntry> Function() entriesBuilder,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (sheet) => StatefulBuilder(
    builder: (sheet, setSheet) {
      final palette = AppPalette.of(sheet);
      final entries = entriesBuilder();
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in entries)
              InkWell(
                borderRadius: AppRadius.large,
                onTap: () {
                  if (entry.keepOpen) {
                    entry.onTap();
                    setSheet(() {});
                  } else {
                    Navigator.pop(sheet);
                    entry.onTap();
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: palette.fill,
                          borderRadius: AppRadius.medium,
                        ),
                        child: Icon(entry.icon, size: 22, color: palette.ink),
                      ),
                      const SizedBox(width: AppSpacing.lg),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              entry.title,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: palette.ink,
                              ),
                            ),
                            if (entry.subtitle != null)
                              Text(
                                entry.subtitle!,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: palette.muted,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right, color: palette.muted),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
    },
  ),
);
