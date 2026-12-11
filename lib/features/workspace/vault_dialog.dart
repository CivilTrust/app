import 'package:flutter/material.dart';

import '../../app/flow_widgets.dart';
import '../../ui/app_theme.dart';
import 'agreement_vault.dart';
import 'detail_widgets.dart';
import 'vault_views.dart';

/// Rough strength hint for a vault password; not a security guarantee.
({String label, AppTone tone, double value}) vaultPasswordStrength(
  String password,
) {
  if (password.length < 12) {
    return (label: 'Cần ít nhất 12 ký tự', tone: AppTone.danger, value: 0.2);
  }
  var classes = 0;
  for (final pattern in [r'[a-z]', r'[A-Z]', r'\d', r'[^A-Za-z0-9]']) {
    if (RegExp(pattern).hasMatch(password)) classes++;
  }
  if (password.length >= 16 && classes >= 3) {
    return (label: 'Mạnh', tone: AppTone.success, value: 1);
  }
  if (classes >= 2) {
    return (
      label: 'Khá — nên dài hơn 16 ký tự',
      tone: AppTone.info,
      value: 0.65,
    );
  }
  return (
    label: 'Yếu — thêm chữ hoa, số hoặc ký hiệu',
    tone: AppTone.warning,
    value: 0.4,
  );
}

/// Two-step confirmation: consequences first, then typing XOA.
Future<bool> _confirmVaultDestruction(BuildContext context) async {
  final palette = AppPalette.of(context);
  final first = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Xóa toàn bộ kho?'),
      content: const Text(
        'Toàn bộ hợp đồng, quyền thao tác và gói bằng chứng lưu trên máy này sẽ bị xóa vĩnh viễn. '
        'Chỉ tiếp tục nếu bạn đã có gói khôi phục và mật khẩu của gói, hoặc chấp nhận mất toàn bộ dữ liệu.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('Hủy'),
        ),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: palette.alertText),
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('Tôi hiểu, tiếp tục'),
        ),
      ],
    ),
  );
  if (first != true || !context.mounted) return false;

  final typed = TextEditingController();
  var canDelete = false;
  try {
    final second = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, setDialogState) => AlertDialog(
          title: const Text('Xác nhận lần cuối'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Nhập XOA để xóa vĩnh viễn kho trên máy này. Thao tác này không thể hoàn tác.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: typed,
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.characters,
                onChanged: (value) => setDialogState(
                  () => canDelete = value.trim().toUpperCase() == 'XOA',
                ),
                decoration: const InputDecoration(labelText: 'XOA'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Hủy'),
            ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: palette.alertText),
              onPressed: canDelete ? () => Navigator.pop(dialog, true) : null,
              child: const Text('Xóa vĩnh viễn'),
            ),
          ],
        ),
      ),
    );
    return second == true;
  } finally {
    WidgetsBinding.instance.addPostFrameCallback((_) => typed.dispose());
  }
}

Future<bool> unlockVaultDialog(
  BuildContext context,
  AgreementVault vault,
) async {
  if (vault.unlocked) return true;
  var exists = await vault.exists;
  if (!context.mounted) return false;
  final controller = TextEditingController();
  final confirmation = TextEditingController();
  String? error;
  var busy = false;
  var obscure = true;
  var understood = exists;
  final result = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) {
          final palette = AppPalette.of(context);
          final strength = vaultPasswordStrength(controller.text);
          Future<void> submit() async {
            if (!exists && controller.text != confirmation.text) {
              setState(() => error = 'Mật khẩu nhập lại không khớp.');
              return;
            }
            setState(() {
              busy = true;
              error = null;
            });
            try {
              await vault.unlock(controller.text);
              if (dialogContext.mounted) Navigator.pop(dialogContext, true);
            } catch (e) {
              if (dialogContext.mounted) {
                setState(() {
                  error = exists
                      ? 'Không mở được kho. Kiểm tra lại mật khẩu.'
                      : friendlyError(e);
                  busy = false;
                });
              }
            }
          }

          Future<void> destroy() async {
            final confirmed = await _confirmVaultDestruction(dialogContext);
            if (!confirmed || !dialogContext.mounted) return;
            setState(() {
              busy = true;
              error = null;
            });
            try {
              await vault.destroy();
              if (!dialogContext.mounted) return;
              setState(() {
                exists = false;
                busy = false;
                understood = false;
                obscure = true;
                controller.clear();
                confirmation.clear();
              });
            } catch (e) {
              if (dialogContext.mounted) {
                setState(() {
                  busy = false;
                  error = friendlyError(e);
                });
              }
            }
          }

          final canSubmit =
              !busy &&
              controller.text.length >= 12 &&
              (exists || (understood && confirmation.text.isNotEmpty));
          return Scaffold(
            appBar: AppBar(
              leading: IconButton(
                tooltip: 'Hủy',
                icon: const Icon(Icons.close),
                onPressed: busy
                    ? null
                    : () => Navigator.pop(dialogContext, false),
              ),
            ),
            bottomNavigationBar: PinnedActions(
              label: exists ? 'Mở khóa' : 'Tạo kho',
              onPressed: canSubmit ? submit : null,
            ),
            body: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: VaultBadge(
                        icon: exists
                            ? Icons.lock_outline
                            : Icons.shield_outlined,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    Text(
                      exists
                          ? 'Kho hợp đồng đang khóa'
                          : 'Tạo kho hợp đồng mã hóa',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      exists
                          ? 'Mở kho để xem hồ sơ, tiếp tục bản nháp và nhận thông báo. Kho chỉ lưu trên máy này.'
                          : 'Kho lưu bản nháp, quyền truy cập phiên ký và gói bằng chứng '
                                'trên thiết bị này, được mã hóa bằng mật khẩu của bạn.',
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.45,
                        color: palette.body,
                      ),
                    ),
                    if (!exists) ...[
                      const SizedBox(height: 10),
                      for (final line in const [
                        'Mật khẩu từ 12 ký tự; không dùng số căn cước, ngày sinh.',
                        'Không có chức năng khôi phục mật khẩu; quên thì phải xóa kho và tạo lại.',
                        'Sau khi tạo, vào Hồ sơ → … → Sao lưu và bảo mật kho để xuất gói khôi phục.',
                        'Không gửi gói khôi phục cho bên kia của hợp đồng.',
                      ])
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '•  ',
                                style: TextStyle(color: palette.body),
                              ),
                              Expanded(
                                child: Text(
                                  line,
                                  style: TextStyle(
                                    fontSize: 13,
                                    height: 1.4,
                                    color: palette.body,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                    const SizedBox(height: AppSpacing.xl),
                    TextField(
                      controller: controller,
                      obscureText: obscure,
                      autocorrect: false,
                      enableSuggestions: false,
                      autofocus: true,
                      autofillHints: [
                        exists
                            ? AutofillHints.password
                            : AutofillHints.newPassword,
                      ],
                      onChanged: (_) => setState(() => error = null),
                      onSubmitted: (_) => canSubmit ? submit() : null,
                      decoration: InputDecoration(
                        labelText: 'Mật khẩu kho',
                        helperText: exists
                            ? 'Quên mật khẩu? Dùng gói khôi phục'
                            : null,
                        suffixIcon: IconButton(
                          tooltip: obscure ? 'Hiện mật khẩu' : 'Ẩn mật khẩu',
                          icon: Icon(
                            obscure ? Icons.visibility : Icons.visibility_off,
                          ),
                          onPressed: () => setState(() => obscure = !obscure),
                        ),
                      ),
                    ),
                    if (exists) ...[
                      const SizedBox(height: 4),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: busy ? null : destroy,
                          style: TextButton.styleFrom(
                            foregroundColor: AppTone.danger.foreground,
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(0, 40),
                            textStyle: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          child: const Text(
                            'Quên mật khẩu? Xóa kho và tạo lại',
                          ),
                        ),
                      ),
                    ],
                    if (!exists) ...[
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: strength.value,
                        color: strength.tone.foreground,
                        backgroundColor: palette.line,
                        minHeight: 6,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Độ mạnh: ${strength.label}',
                        style: TextStyle(
                          fontSize: 13,
                          color: strength.tone.foreground,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: confirmation,
                        obscureText: obscure,
                        autocorrect: false,
                        enableSuggestions: false,
                        autofillHints: const [AutofillHints.newPassword],
                        onChanged: (_) => setState(() => error = null),
                        decoration: const InputDecoration(
                          labelText: 'Nhập lại mật khẩu',
                        ),
                      ),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: understood,
                        onChanged: busy
                            ? null
                            : (v) => setState(() => understood = v ?? false),
                        title: const Text(
                          'Tôi hiểu mật khẩu không thể khôi phục nếu quên.',
                        ),
                      ),
                    ],
                    if (busy) ...[
                      const SizedBox(height: 8),
                      const LinearProgressIndicator(),
                    ],
                    if (error != null)
                      StatusMessage(error!, tone: AppTone.danger),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
  controller.clear();
  confirmation.clear();
  // Dialog exit animation may still hold the TextFields until the next frame.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    controller.dispose();
    confirmation.dispose();
  });
  return result == true;
}
