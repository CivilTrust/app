import 'package:flutter/material.dart';

import '../../ui/app_theme.dart';
import '../../ui/components.dart';

/// Unified, chip-first identity verification card (no manual CCCD entry).
/// Used across Create, Join, and Workspace flows.
class IdentityVerifyCard extends StatelessWidget {
  const IdentityVerifyCard({
    required this.title,
    required this.consent,
    required this.onConsentChanged,
    required this.onVerify,
    this.onCancel,
    this.busy = false,
    this.enabled = true,
    this.isMock = false,
    this.actionLabel = 'Quét chip CCCD / Hộ chiếu (NFC)',
    this.subtitle =
        'Chạm CCCD gắn chip hoặc Hộ chiếu vào mặt sau thiết bị để xác thực.',
    this.consentLabel =
        'Tôi đồng ý quét chip CCCD / Hộ chiếu để lập và ký hợp đồng.',
    super.key,
  });

  final String title;
  final bool consent;
  final ValueChanged<bool> onConsentChanged;
  final VoidCallback onVerify;
  final VoidCallback? onCancel;
  final bool busy;
  final bool enabled;
  final bool isMock;
  final String actionLabel;
  final String subtitle;
  final String consentLabel;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: AppLayout.cardPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.nfc, size: 20, color: scheme.primary),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(title, style: textTheme.titleMedium),
                ),
                if (isMock)
                  const StatusChip('Mô phỏng', tone: AppTone.mock),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              subtitle,
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: consent,
              onChanged: busy ? null : (v) => onConsentChanged(v ?? false),
              title: Text(consentLabel, style: textTheme.bodyMedium),
            ),
            const SizedBox(height: AppSpacing.sm),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: enabled && !busy && consent ? onVerify : null,
                icon: const Icon(Icons.nfc),
                label: Text(busy ? 'Đang chờ chạm chip...' : actionLabel),
              ),
            ),
            if (busy) ...[
              const SizedBox(height: AppSpacing.sm),
              const LinearProgressIndicator(),
              if (onCancel != null)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: onCancel,
                    child: const Text('Hủy quét'),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
