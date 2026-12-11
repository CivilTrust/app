import 'package:flutter/material.dart';

import '../../ui/app_theme.dart';
import 'detail_widgets.dart';

/// Round grey icon badge used on vault screens (Figma K1).
class VaultBadge extends StatelessWidget {
  const VaultBadge({this.icon = Icons.lock_outline, super.key});
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(color: palette.fill, shape: BoxShape.circle),
      child: Icon(icon, size: 26, color: palette.ink),
    );
  }
}

/// Placeholder shown where a record needs the vault open (Figma K1).
class VaultLockedView extends StatelessWidget {
  const VaultLockedView({required this.onUnlock, super.key});
  final VoidCallback onUnlock;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
            children: [
              const Align(alignment: Alignment.centerLeft, child: VaultBadge()),
              const SizedBox(height: AppSpacing.lg),
              Text(
                'Kho hợp đồng đang khóa',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'Mở kho để xem hồ sơ, tiếp tục bản nháp và nhận thông báo. Kho chỉ lưu trên máy này.',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: palette.body,
                ),
              ),
            ],
          ),
        ),
        PinnedActions(label: 'Mở khóa để xem hợp đồng', onPressed: onUnlock),
      ],
    );
  }
}

/// Figma K2 · Sao lưu & bảo mật kho.
Future<void> showVaultBackupSheet(
  BuildContext context, {
  required VoidCallback onExport,
  required VoidCallback onImport,
  required VoidCallback onLock,
  required bool unlocked,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (sheet) {
    void tap(VoidCallback action) {
      Navigator.pop(sheet);
      action();
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Sao lưu và bảo mật kho',
            style: Theme.of(sheet).textTheme.headlineSmall,
          ),
          const SizedBox(height: AppSpacing.md),
          if (unlocked)
            LinkTile(
              icon: Icons.upload_outlined,
              title: 'Xuất gói khôi phục',
              subtitle: 'Lưu toàn bộ hợp đồng, có mật khẩu',
              onTap: () => tap(onExport),
            ),
          LinkTile(
            icon: Icons.download_outlined,
            title: 'Nhập gói khôi phục',
            subtitle: 'Khi đổi máy hoặc cài lại app',
            onTap: () => tap(onImport),
          ),
          if (unlocked)
            LinkTile(
              icon: Icons.lock_outline,
              title: 'Khóa kho ngay',
              subtitle: 'Ẩn hồ sơ cho tới khi nhập mật khẩu',
              onTap: () => tap(onLock),
            ),
          const SizedBox(height: AppSpacing.md),
          const InfoNote(
            'Gói khôi phục chứa quyền thao tác hợp đồng. Cất cùng mật khẩu ở nơi an toàn; không gửi cho bên kia.',
          ),
        ],
      ),
    );
  },
);
