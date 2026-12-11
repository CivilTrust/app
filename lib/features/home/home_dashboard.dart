import 'package:flutter/material.dart';

import '../../ui/app_theme.dart';
import '../agreements/contract_template.dart';
import '../agreements/contract_template_service.dart';
import '../workspace/record_summary.dart';
import '../workspace/workspace_overview.dart';
import '../workspace/workspace_service.dart';

/// Templates in the order and wording of the Figma home grid / chooser.
const homeTemplateOrder = [
  ContractKind.lease,
  ContractKind.loan,
  ContractKind.deposit,
  ContractKind.settlement,
];

List<ContractTemplate> orderedTemplates() => [
  for (final kind in homeTemplateOrder)
    ...ContractTemplateService.templates.where((t) => t.kind == kind),
];

String templateShortTitle(ContractTemplate template) => switch (template.kind) {
  ContractKind.lease => 'Thuê nhà',
  ContractKind.loan => 'Vay tiền',
  ContractKind.deposit => 'Đặt cọc',
  ContractKind.settlement => 'Tất toán',
};

IconData templateIcon(ContractTemplate template) => switch (template.kind) {
  ContractKind.lease => Icons.apartment_outlined,
  ContractKind.loan => Icons.payments_outlined,
  ContractKind.deposit => Icons.key_outlined,
  ContractKind.settlement => Icons.receipt_long_outlined,
};

/// Figma S03 · Trang chủ: greeting, "your turn" card, template grid, recent.
class HomeDashboard extends StatelessWidget {
  const HomeDashboard({
    required this.service,
    required this.onTemplate,
    required this.onOpenRecord,
    required this.onSeeAll,
    required this.onUnlock,
    this.onNotifications,
    this.unread = 0,
    this.hasUpdate,
    super.key,
  });

  final WorkspaceService service;
  final ValueChanged<ContractTemplate> onTemplate;
  final Future<void> Function(RecordSummary summary) onOpenRecord;
  final VoidCallback onSeeAll;
  final Future<bool> Function() onUnlock;
  final VoidCallback? onNotifications;
  final int unread;
  final bool Function(String localId)? hasUpdate;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: service.vault,
    builder: (context, _) {
      final palette = AppPalette.of(context);
      final unlocked = service.vault.unlocked;
      final items = listRecords(service);
      final summaries = [
        for (final item in items)
          if (item.summary != null) item.summary!,
      ];
      final mine = summaries
          .where((s) => s.overview.bucket == RecordBucket.action)
          .firstOrNull;
      final name = savedGivenName(service);
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          _HomeHeader(
            greeting: name == null ? 'Xin chào' : 'Chào $name',
            unread: unread,
            onNotifications: onNotifications,
          ),
          const SizedBox(height: AppSpacing.xl),
          if (!unlocked)
            _TurnCard(
              eyebrow: 'KHO ĐANG KHÓA',
              title: 'Mở kho hợp đồng',
              body:
                  'Hồ sơ được mã hóa trên máy này. Mở kho để xem việc cần làm.',
              action: 'Mở kho',
              onAction: () => onUnlock(),
            )
          else if (mine != null)
            _TurnCard(
              eyebrow: 'ĐẾN LƯỢT BẠN',
              title: mine.title,
              body: mine.overview.headline,
              action: 'Xử lý ngay',
              onAction: () => onOpenRecord(mine),
            ),
          if (!unlocked || mine != null) const SizedBox(height: AppSpacing.xl),
          Text(
            'Tạo hợp đồng mới',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: AppSpacing.lg),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final template in orderedTemplates())
                Expanded(
                  child: _TemplateTile(
                    icon: templateIcon(template),
                    label: templateShortTitle(template),
                    tooltip: template.title,
                    onTap: () => onTemplate(template),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xl),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Gần đây',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              TextButton(
                onPressed: onSeeAll,
                style: TextButton.styleFrom(
                  foregroundColor: palette.muted,
                  textStyle: const TextStyle(
                    fontFamily: AppFonts.sans,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                child: const Text('Xem tất cả'),
              ),
            ],
          ),
          if (summaries.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
              child: Text(
                unlocked
                    ? 'Chưa có hợp đồng nào. Chọn một mẫu ở trên để bắt đầu.'
                    : 'Mở kho để xem các hợp đồng gần đây.',
                style: TextStyle(fontSize: 14, color: palette.muted),
              ),
            ),
          for (final summary in summaries.take(3))
            RecordRow(
              summary: summary,
              hasUpdate: hasUpdate?.call(summary.localId) ?? false,
              onTap: () => onOpenRecord(summary),
            ),
        ],
      );
    },
  );
}

class _HomeHeader extends StatelessWidget {
  const _HomeHeader({
    required this.greeting,
    required this.unread,
    this.onNotifications,
  });

  final String greeting;
  final int unread;
  final VoidCallback? onNotifications;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Row(
      children: [
        ClipOval(
          child: Image.asset(
            AppBrand.markAsset,
            width: 36,
            height: 36,
            fit: BoxFit.cover,
            semanticLabel: 'CivilTrust',
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Text(
            greeting,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: palette.ink,
            ),
          ),
        ),
        if (onNotifications != null)
          SquareIconButton(
            tooltip: unread == 0
                ? 'Thông báo'
                : 'Thông báo: $unread chưa đọc',
            onPressed: onNotifications!,
            child: Badge(
              isLabelVisible: unread > 0,
              label: Text('$unread'),
              child: const Icon(Icons.notifications_none, size: 22),
            ),
          ),
      ],
    );
  }
}

/// 40×40 outlined square button used in Figma headers (bell, more, share).
class SquareIconButton extends StatelessWidget {
  const SquareIconButton({
    required this.tooltip,
    required this.onPressed,
    required this.child,
    super.key,
  });

  final String tooltip;
  final VoidCallback onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        excludeSemantics: true,
        onTap: onPressed,
        child: Material(
          color: palette.surface,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadius.large,
            side: BorderSide(color: palette.line),
          ),
          child: InkWell(
            customBorder: RoundedRectangleBorder(
              borderRadius: AppRadius.large,
            ),
            onTap: onPressed,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Center(
                child: IconTheme.merge(
                  data: IconThemeData(color: palette.ink),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TurnCard extends StatelessWidget {
  const _TurnCard({
    required this.eyebrow,
    required this.title,
    required this.body,
    required this.action,
    required this.onAction,
  });

  final String eyebrow;
  final String title;
  final String body;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.inkCard,
        borderRadius: AppRadius.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            eyebrow,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
              color: AppColors.signal,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            title,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            body,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              height: 1.45,
              color: Color(0xFFBDBDBD),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          FilledButton(onPressed: onAction, child: Text(action)),
        ],
      ),
    );
  }
}

class _TemplateTile extends StatelessWidget {
  const _TemplateTile({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Semantics(
      button: true,
      label: tooltip,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        borderRadius: AppRadius.card,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: palette.fill,
                  borderRadius: AppRadius.large,
                ),
                child: Icon(icon, size: 24, color: palette.ink),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: palette.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
