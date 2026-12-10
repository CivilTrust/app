import 'package:flutter/material.dart';

import '../../ui/app_theme.dart';
import '../../ui/components.dart';
import '../../ui/form_fields.dart';
import 'document_reader_parser.dart';
import 'identity_service.dart';

/// Unified, NFC-only identity verification card.
/// In real NFC mode (`!isMock`), collects only the 3 ICAO 9303 BAC unlock
/// parameters (document number, birth date, expiry date — or pasted MRZ)
/// required to open the chip's encrypted channel; all identity attributes are
/// then read cryptographically from EF.DG1 / EF.SOD / EF.DG15.
class IdentityVerifyCard extends StatefulWidget {
  const IdentityVerifyCard({
    required this.title,
    required this.consent,
    required this.onConsentChanged,
    required this.onVerify,
    this.identityService,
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
  final IdentityService? identityService;
  final VoidCallback? onCancel;
  final bool busy;
  final bool enabled;
  final bool isMock;
  final String actionLabel;
  final String subtitle;
  final String consentLabel;

  @override
  State<IdentityVerifyCard> createState() => _IdentityVerifyCardState();
}

class _IdentityVerifyCardState extends State<IdentityVerifyCard> {
  final _formKey = GlobalKey<FormState>();
  final _docController = TextEditingController();
  final _dobController = TextEditingController();
  final _expiryController = TextEditingController();
  String? _mrzError;

  @override
  void dispose() {
    _docController.dispose();
    _dobController.dispose();
    _expiryController.dispose();
    super.dispose();
  }

  Future<void> _pasteMrzDialog() async {
    final mrzController = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Dán chuỗi MRZ'),
        content: TextField(
          controller: mrzController,
          maxLines: 4,
          decoration: const InputDecoration(
            hintText: 'Dán 3 dòng MRZ mặt sau CCCD hoặc 2 dòng Hộ chiếu',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, mrzController.text),
            child: const Text('Áp dụng'),
          ),
        ],
      ),
    );
    mrzController.dispose();
    if (result == null || result.trim().isEmpty || !mounted) return;
    try {
      final parsed = DocumentReaderParser.parseMrz(result);
      setState(() {
        _docController.text = parsed.documentNumber;
        if (parsed.dateOfBirth != null) _dobController.text = parsed.dateOfBirth!;
        if (parsed.expiryDate != null) {
          _expiryController.text = parsed.expiryDate!;
        }
        _mrzError = null;
      });
    } on FormatException catch (e) {
      setState(() => _mrzError = e.message);
    }
  }

  void _submit() {
    if (!widget.isMock) {
      if (!(_formKey.currentState?.validate() ?? false)) return;
      final dob = DateFormField.parse(_dobController.text);
      final expiry = DateFormField.parse(_expiryController.text);
      if (dob == null || expiry == null) return;
      try {
        final bacKey = DocumentReaderParser.buildBacKey(
          documentNumber: _docController.text,
          birthDate: dob,
          expiryDate: expiry,
        );
        widget.identityService?.setBacKey(bacKey);
        setState(() => _mrzError = null);
      } on FormatException catch (e) {
        setState(() => _mrzError = e.message);
        return;
      }
    }
    widget.onVerify();
  }

  String? _validateDate(String? value) {
    if (value == null || value.trim().isEmpty) return 'Bắt buộc';
    return DateFormField.parse(value) == null ? 'dd/mm/yyyy' : null;
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: AppLayout.cardPadding,
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.nfc, size: 20, color: scheme.primary),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(widget.title, style: textTheme.titleMedium),
                  ),
                  if (widget.isMock)
                    const StatusChip('Mô phỏng', tone: AppTone.mock),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                widget.subtitle,
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              if (!widget.isMock) ...[
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Khóa mở chip (BAC)',
                        style: textTheme.labelLarge,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: widget.busy ? null : _pasteMrzDialog,
                      icon: const Icon(Icons.paste, size: 16),
                      label: const Text('Dán MRZ'),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                TextFormField(
                  controller: _docController,
                  enabled: !widget.busy,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Số CCCD (12 số) / Hộ chiếu',
                    hintText: 'VD: 001095000001 hoặc C1234567',
                  ),
                  validator: (v) {
                    final cleaned = (v ?? '').trim();
                    if (cleaned.length < 6) return 'Nhập tối thiểu 6 ký tự';
                    return null;
                  },
                ),
                const SizedBox(height: AppSpacing.sm),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _dobController,
                        enabled: !widget.busy,
                        keyboardType: TextInputType.datetime,
                        decoration: const InputDecoration(
                          labelText: 'Ngày sinh',
                          hintText: 'dd/mm/yyyy',
                        ),
                        validator: _validateDate,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: TextFormField(
                        controller: _expiryController,
                        enabled: !widget.busy,
                        keyboardType: TextInputType.datetime,
                        decoration: const InputDecoration(
                          labelText: 'Ngày hết hạn',
                          hintText: 'dd/mm/yyyy',
                        ),
                        validator: _validateDate,
                      ),
                    ),
                  ],
                ),
                if (_mrzError != null) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    _mrzError!,
                    style: textTheme.bodySmall?.copyWith(color: scheme.error),
                  ),
                ],
              ],
              const SizedBox(height: AppSpacing.sm),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: widget.consent,
                onChanged: widget.busy
                    ? null
                    : (v) => widget.onConsentChanged(v ?? false),
                title: Text(widget.consentLabel, style: textTheme.bodyMedium),
              ),
              const SizedBox(height: AppSpacing.sm),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: widget.enabled && !widget.busy && widget.consent
                      ? _submit
                      : null,
                  icon: const Icon(Icons.nfc),
                  label: Text(
                    widget.busy ? 'Đang chờ chạm chip...' : widget.actionLabel,
                  ),
                ),
              ),
              if (widget.busy) ...[
                const SizedBox(height: AppSpacing.sm),
                const LinearProgressIndicator(),
                if (widget.onCancel != null)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: widget.onCancel,
                      child: const Text('Hủy quét'),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
