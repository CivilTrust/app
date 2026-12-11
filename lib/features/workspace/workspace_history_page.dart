import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';

import '../../app/flow_widgets.dart';
import '../../app/more_menu.dart';
import '../home/home_dashboard.dart' show SquareIconButton;
import 'record_summary.dart';
import 'agreement_vault.dart';
import 'detail_widgets.dart';
import 'vault_views.dart';
import 'workspace_overview.dart';
import 'workspace_service.dart';
import '../../core/models/agreement.dart';
import '../../ui/app_theme.dart';
import '../../ui/components.dart';

class WorkspaceHistoryPage extends StatefulWidget {
  const WorkspaceHistoryPage({
    required this.service,
    required this.unlock,
    required this.open,
    required this.resumeForm,
    this.hasUpdate,
    this.onMore,
    super.key,
  });
  final bool Function(String localId)? hasUpdate;

  /// Opens the shared "Thêm" sheet with page-specific rows on top.
  final Future<void> Function(List<MoreMenuEntry> extra)? onMore;
  final WorkspaceService service;
  final Future<bool> Function() unlock;
  final Future<void> Function(String) open;
  final Future<void> Function(Map<String, dynamic>) resumeForm;
  @override
  State<WorkspaceHistoryPage> createState() => _WorkspaceHistoryPageState();
}

class _WorkspaceHistoryPageState extends State<WorkspaceHistoryPage> {
  AgreementVault get vault => widget.service.vault;
  bool busy = false;
  String message = '';
  AppTone messageTone = AppTone.success;
  @override
  void initState() {
    super.initState();
    vault.addListener(changed);
  }

  void changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    vault.removeListener(changed);
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) {
        setState(() {
          message = friendlyError(e);
          messageTone = AppTone.danger;
        });
      }
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> importBackup() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (picked == null) return;
    final bytes = await picked.readAsBytes();
    if (bytes.length > 64 * 1024 * 1024) {
      throw const FormatException('Backup quá lớn.');
    }
    if (!mounted) return;
    final password = TextEditingController();
    final ok = await showActionSheet(
      context,
      title: 'Nhập gói khôi phục',
      description: 'Nhập mật khẩu đã dùng khi xuất gói. Hồ sơ đang có không bị thay bằng bản cũ hơn.',
      confirmLabel: 'Nhập gói',
      canSubmit: () => password.text.isNotEmpty,
      body: (sheet, refresh) => TextField(
        controller: password,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        onChanged: (_) => refresh(),
        decoration: const InputDecoration(labelText: 'Mật khẩu gói khôi phục'),
      ),
    );
    final value = ok ? password.text : null;
    password.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      password.dispose();
    });
    if (value == null) return;
    await vault.importEncrypted(utf8.decode(bytes), value);
    if (mounted) {
      setState(() {
        message = 'Đã nhập gói khôi phục. Hồ sơ đang có không bị thay bằng bản cũ hơn.';
        messageTone = AppTone.success;
      });
    }
  }

  String query = '';
  RecordBucket? filter;

  Future<void> exportBackup() async {
    final encrypted = await vault.exportEncrypted();
    await FileSaver.instance.saveFile(
      name: 'civiltrust-recovery',
      bytes: Uint8List.fromList(utf8.encode(encrypted)),
      fileExtension: 'json',
      mimeType: MimeType.json,
    );
    if (mounted) {
      setState(
        () => message = 'Đã xuất gói khôi phục. Cất cùng mật khẩu ở nơi an toàn; không gửi cho bên kia.',
      );
    }
  }

  bool _matches(Map<String, dynamic> record, SigningSession? session) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final haystack = [
      if (session != null) ...[
        session.draft.title,
        agreementCode(session.draft.id),
        session.draft.fields['assetDescription'] ?? '',
        session.draft.fields['loanPurpose'] ?? '',
      ],
      record['templateId']?.toString() ?? '',
    ].join(' ').toLowerCase();
    return haystack.contains(q);
  }

  void _more() => widget.onMore?.call([
    MoreMenuEntry(
      icon: Icons.shield_outlined,
      title: 'Sao lưu và bảo mật kho',
      subtitle: vault.unlocked
          ? 'Xuất / nhập gói khôi phục, khóa kho'
          : 'Nhập gói khôi phục',
      onTap: () => showVaultBackupSheet(
        context,
        unlocked: vault.unlocked,
        onExport: () => run(exportBackup),
        onImport: () => run(importBackup),
        onLock: vault.lock,
      ),
    ),
  ]);

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final items = listRecords(widget.service);
    final records = [for (final item in items) item.record];
    final visible = items.where((s) {
      final summary = s.summary;
      if (summary == null) return filter == null;
      if (filter != null && summary.overview.bucket != filter) return false;
      return _matches(s.record, summary.session);
    }).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Hồ sơ',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
            ),
            if (widget.onMore != null)
              SquareIconButton(
                tooltip: 'Thêm',
                onPressed: _more,
                child: const Icon(Icons.more_horiz, size: 22),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        if (busy) const LinearProgressIndicator(),
        if (message.isNotEmpty) StatusMessage(message, tone: messageTone),
        if (!vault.unlocked) ...[
          const SizedBox(height: AppSpacing.md),
          const Align(alignment: Alignment.centerLeft, child: VaultBadge()),
          const SizedBox(height: AppSpacing.lg),
          Text(
            'Kho hợp đồng đang khóa',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Mở kho để xem hồ sơ, tiếp tục bản nháp và nhận thông báo. Kho chỉ lưu trên máy này. Đổi máy? Nhập gói khôi phục trong menu “…”.',
            style: TextStyle(fontSize: 14, height: 1.45, color: palette.body),
          ),
          const SizedBox(height: AppSpacing.lg),
          FilledButton.icon(
            onPressed: busy
                ? null
                : () => run(() async {
                    await widget.unlock();
                  }),
            icon: const Icon(Icons.lock_open),
            label: const Text('Mở / tạo kho hợp đồng'),
          ),
        ] else ...[
          TextField(
            onChanged: (value) => setState(() => query = value),
            style: const TextStyle(fontSize: 15),
            decoration: InputDecoration(
              prefixIcon: Icon(Icons.search, color: palette.muted),
              hintText: 'Tìm theo mã CT-…, tên mẫu, tài sản',
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 14,
              ),
              filled: true,
              fillColor: palette.fill,
              border: OutlineInputBorder(
                borderRadius: AppRadius.large,
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: AppRadius.large,
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          _FilterSegmented(
            value: filter,
            onChanged: (value) => setState(() => filter = value),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (visible.isEmpty)
            EmptyState(
              icon: records.isEmpty ? Icons.folder_open : Icons.search_off,
              title: records.isEmpty
                  ? 'Chưa có hợp đồng nào trên thiết bị này'
                  : 'Không có hợp đồng phù hợp',
              message: records.isEmpty
                  ? 'Tạo hợp đồng mới hoặc mở link mời từ bên kia.'
                  : 'Thử bỏ bộ lọc hoặc đổi từ khóa tìm kiếm.',
            ),
          for (final item in visible)
            item.summary == null
                ? const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: TrustNotice(
                      tone: AppTone.danger,
                      title: 'Có hồ sơ không đọc được',
                      message:
                          'Giữ gói khôi phục và kiểm tra phiên bản ứng dụng.',
                    ),
                  )
                : RecordRow(
                    summary: item.summary!,
                    hasUpdate:
                        widget.hasUpdate?.call(item.summary!.localId) ?? false,
                    onTap: busy
                        ? null
                        : () => run(
                            () => item.summary!.isDraft
                                ? widget.resumeForm(item.record)
                                : widget.open(item.summary!.localId),
                          ),
                  ),
        ],
      ],
    );
  }
}

/// Figma segmented filter: Tất cả · Cần xử lý · Hoàn tất.
class _FilterSegmented extends StatelessWidget {
  const _FilterSegmented({required this.value, required this.onChanged});
  final RecordBucket? value;
  final ValueChanged<RecordBucket?> onChanged;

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
          for (final (bucket, label) in const [
            (null, 'Tất cả'),
            (RecordBucket.action, 'Cần xử lý'),
            (RecordBucket.done, 'Hoàn tất'),
          ])
            Expanded(
              child: Semantics(
                button: true,
                selected: value == bucket,
                child: Material(
                  color: value == bucket ? palette.ink : Colors.transparent,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    onTap: () => onChanged(bucket),
                    child: SizedBox(
                      height: 44,
                      child: Center(
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: value == bucket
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
        ],
      ),
    );
  }
}
