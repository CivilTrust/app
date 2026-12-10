import 'package:flutter/material.dart';

import '../../ui/app_theme.dart';
import '../../ui/components.dart';
import '../agreements/contract_template_service.dart';
import '../legal/legal_pages.dart';

class HomePage extends StatelessWidget {
  const HomePage({
    required this.onCreate,
    required this.onJoin,
    required this.onRecords,
    required this.onVerify,
    this.onSelectTemplate,
    this.mockIdentity = false,
    this.verificationOnly = false,
    super.key,
  });

  final VoidCallback onCreate;
  final VoidCallback onJoin;
  final VoidCallback onRecords;
  final VoidCallback onVerify;
  final ValueChanged<String>? onSelectTemplate;
  final bool mockIdentity;
  final bool verificationOnly;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      children: [
        PageContainer(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (mockIdentity) ...[
                Container(
                  padding: AppLayout.compactPadding,
                  decoration: BoxDecoration(
                    color: AppTone.mock.bg(context),
                    borderRadius: AppRadius.medium,
                    border: Border.all(color: AppTone.mock.bd(context)),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        AppTone.mock.icon,
                        size: 18,
                        color: AppTone.mock.fg(context),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          'Chế độ mô phỏng (không dùng CCCD thật).',
                          style: textTheme.bodySmall?.copyWith(
                            color: AppTone.mock.fg(context),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              if (verificationOnly)
                _VerificationOnlyCard(onVerify: onVerify)
              else ...[
                Text(
                  'Hợp đồng dân sự',
                  style: textTheme.headlineMedium,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Lập hợp đồng, xác minh chip CCCD / Hộ chiếu (NFC) và xuất PDF có chữ ký kiểm chứng.',
                  style: textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: onCreate,
                        icon: const Icon(Icons.add_circle_outline, size: 18),
                        label: const Text('Tạo mới'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: onJoin,
                        icon: const Icon(Icons.qr_code_scanner, size: 18),
                        label: const Text('Tham gia ký'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: onRecords,
                        icon: const Icon(Icons.folder_outlined, size: 18),
                        label: const Text('Hồ sơ'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: onVerify,
                        icon: const Icon(Icons.verified_outlined, size: 18),
                        label: const Text('Kiểm chứng'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.lg),
                Text(
                  'Chọn nhanh mẫu hợp đồng',
                  style: textTheme.titleMedium,
                ),
                const SizedBox(height: AppSpacing.sm),
                for (final template in ContractTemplateService.templates) ...[
                  _QuickTemplateCard(
                    title: template.title,
                    subtitle: template.subtitle,
                    onTap: () => onSelectTemplate != null
                        ? onSelectTemplate!(template.id)
                        : onCreate(),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],
              ],
              const SizedBox(height: AppSpacing.md),
              const LegalLinks(),
            ],
          ),
        ),
      ],
    );
  }
}

class _VerificationOnlyCard extends StatelessWidget {
  const _VerificationOnlyCard({required this.onVerify});
  final VoidCallback onVerify;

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
                Icon(Icons.verified_outlined, color: scheme.primary),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'Kiểm chứng hợp đồng',
                    style: textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Bản Web dùng để kiểm tra chữ ký và tính toàn vẹn của gói hồ sơ (.zip / .ctbundle). '
              'Việc lập và ký hợp đồng dùng app Android để quét chip CCCD / Hộ chiếu qua NFC.',
              style: textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: onVerify,
                icon: const Icon(Icons.verified_outlined),
                label: const Text('Mở Kiểm chứng'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickTemplateCard extends StatelessWidget {
  const _QuickTemplateCard({
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: InkWell(
        borderRadius: AppRadius.large,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
          child: Row(
            children: [
              Icon(Icons.description_outlined, color: scheme.primary, size: 20),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}
