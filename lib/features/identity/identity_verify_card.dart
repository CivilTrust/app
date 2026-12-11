import 'package:flutter/material.dart';

import '../../app/flow_widgets.dart';
import '../../ui/app_theme.dart';
import '../../ui/components.dart';
import '../../ui/form_fields.dart';
import 'document_guide.dart';
import 'document_reader_parser.dart';
import 'identity_service.dart';
import 'mrz_ocr_service.dart';

/// Unified, NFC-only identity verification card.
/// In real NFC mode (`!isMock`), captures a temporary camera shot of the MRZ
/// (back of CCCD or passport data page) via on-device ML Kit OCR to extract the
/// ICAO 9303 BAC key, deletes the temporary photo immediately, and starts NFC.
/// Manual BAC entry is hidden by default and only exposed as a fallback.
class IdentityVerifyCard extends StatefulWidget {
  const IdentityVerifyCard({
    required this.title,
    required this.consent,
    required this.onConsentChanged,
    required this.onVerify,
    this.identityService,
    this.ocrService,
    this.onCancel,
    this.busy = false,
    this.enabled = true,
    this.isMock = false,
    this.actionLabel = 'Chụp MRZ & Quét chip NFC',
    this.subtitle = 'Chụp nhanh mặt sau CCCD / trang Hộ chiếu để mở khóa chip, rồi chạm vào mặt sau máy.',
    this.consentLabel =
        'Tôi đồng ý quét chip CCCD / Hộ chiếu để lập và ký hợp đồng.',
    super.key,
  });

  final String title;
  final bool consent;
  final ValueChanged<bool> onConsentChanged;
  final VoidCallback onVerify;
  final IdentityService? identityService;
  final MrzOcrService? ocrService;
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
  late final MrzOcrService _ocr = widget.ocrService ?? MrzOcrService();
  bool _ocrBusy = false;
  bool _showManualFallback = false;
  ScanDocument _document = ScanDocument.cccd;
  bool _showGuide = false;
  String? _mrzError;

  @override
  void dispose() {
    _docController.dispose();
    _dobController.dispose();
    _expiryController.dispose();
    super.dispose();
  }

  Future<void> _scanMrzAndVerify() async {
    if (widget.isMock) {
      widget.onVerify();
      return;
    }
    setState(() {
      _ocrBusy = true;
      _mrzError = null;
    });
    try {
      final bacKey = await _ocr.captureAndExtractBacKey();
      if (!mounted) return;
      if (bacKey == null) {
        setState(() => _ocrBusy = false);
        return;
      }
      widget.identityService?.setBacKey(bacKey);
      setState(() => _ocrBusy = false);
      widget.onVerify();
    } on FormatException catch (e) {
      if (!mounted) return;
      setState(() {
        _ocrBusy = false;
        _mrzError = e.message;
      });
    } on StateError catch (e) {
      if (!mounted) return;
      setState(() {
        _ocrBusy = false;
        _mrzError = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _ocrBusy = false;
        _mrzError = 'Không quét được ảnh MRZ. Hãy chụp lại rõ nét hoặc dùng nhập thủ công bên dưới.';
      });
    }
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
        if (parsed.dateOfBirth != null) {
          _dobController.text = parsed.dateOfBirth!;
        }
        if (parsed.expiryDate != null) {
          _expiryController.text = parsed.expiryDate!;
        }
        _mrzError = null;
      });
    } on FormatException catch (e) {
      setState(() => _mrzError = e.message);
    }
  }

  void _submitManualFallback() {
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
      widget.onVerify();
    } on FormatException catch (e) {
      setState(() => _mrzError = e.message);
    }
  }

  String? _validateDate(String? value) {
    if (value == null || value.trim().isEmpty) return 'Bắt buộc';
    return DateFormField.parse(value) == null ? 'dd/mm/yyyy' : null;
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final isBusy = widget.busy || _ocrBusy;
    final canAct = widget.enabled && !isBusy && widget.consent;
    final palette = AppPalette.of(context);
    return Padding(
      padding: EdgeInsets.zero,
      child: Padding(
        padding: EdgeInsets.zero,
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.title,
                style: textTheme.bodyMedium?.copyWith(color: palette.body),
              ),
              const SizedBox(height: AppSpacing.lg),
              Text('Loại giấy tờ', style: textTheme.titleSmall),
              const SizedBox(height: AppSpacing.sm),
              SegmentedPills<ScanDocument>(
                options: [
                  for (final doc in ScanDocument.values) (doc, doc.label),
                ],
                value: _document,
                onChanged: isBusy
                    ? null
                    : (doc) => setState(() => _document = doc),
              ),
              const SizedBox(height: AppSpacing.md),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: AppRadius.card,
                  border: Border.all(color: palette.ink, width: 1.5),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: AppColors.signal,
                        borderRadius: AppRadius.medium,
                      ),
                      child: const Icon(
                        Icons.nfc,
                        size: 22,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _document.optionTitle,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: palette.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            widget.isMock
                                ? widget.subtitle
                                : _document.optionSubtitle,
                            style: TextStyle(
                              fontSize: 13,
                              color: palette.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (widget.isMock) ...[
                      const SizedBox(width: AppSpacing.sm),
                      const StatusChip('Mô phỏng', tone: AppTone.mock),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() => _showGuide = !_showGuide),
                  icon: Icon(
                    _showGuide ? Icons.expand_less : Icons.help_outline,
                    size: 18,
                  ),
                  label: Text(
                    _showGuide
                        ? 'Ẩn hướng dẫn'
                        : _document == ScanDocument.cccd
                        ? 'Dòng MRZ và chip CCCD ở đâu?'
                        : 'Dòng MRZ và chip hộ chiếu ở đâu?',
                  ),
                ),
              ),
              if (_showGuide) ...[
                DocumentGuide(document: _document),
                const SizedBox(height: AppSpacing.md),
              ],
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: widget.consent,
                onChanged: isBusy
                    ? null
                    : (v) => widget.onConsentChanged(v ?? false),
                title: Text(widget.consentLabel, style: textTheme.bodyMedium),
              ),
              const SizedBox(height: AppSpacing.sm),
              const TrustNotice(
                tone: AppTone.info,
                icon: Icons.lock_outline,
                title: 'Khi ký, bạn sẽ chạm thẻ lần nữa',
                message:
                    'Để xác nhận đúng là bạn. Dữ liệu chỉ xử lý trên máy này.',
              ),
              if (_mrzError != null) ...[
                const SizedBox(height: AppSpacing.xs),
                StatusMessage(_mrzError!, tone: AppTone.danger),
              ],
              const SizedBox(height: AppSpacing.xl),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: canAct ? _scanMrzAndVerify : null,
                  icon: Icon(
                    widget.isMock ? Icons.nfc : Icons.camera_alt_outlined,
                  ),
                  label: Text(
                    _ocrBusy
                        ? 'Đang đọc MRZ từ ảnh...'
                        : widget.busy
                        ? _document.tapHint
                        : widget.actionLabel,
                  ),
                ),
              ),
              if (!widget.isMock) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: isBusy
                        ? null
                        : () => setState(
                            () => _showManualFallback = !_showManualFallback,
                          ),
                    child: Text(
                      _showManualFallback
                          ? 'Ẩn nhập thủ công'
                          : 'Không quét được MRZ? Nhập khóa thủ công',
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                if (_showManualFallback) ...[
                  const Divider(height: AppSpacing.md),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Dự phòng: Khóa mở chip (BAC)',
                          style: textTheme.labelLarge,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: isBusy ? null : _pasteMrzDialog,
                        icon: const Icon(Icons.paste, size: 16),
                        label: const Text('Dán MRZ'),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  TextFormField(
                    controller: _docController,
                    enabled: !isBusy,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: _document.manualNumberLabel,
                      hintText: _document.manualNumberHint,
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
                          enabled: !isBusy,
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
                          enabled: !isBusy,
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
                  const SizedBox(height: AppSpacing.sm),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: canAct ? _submitManualFallback : null,
                      icon: const Icon(Icons.nfc),
                      label: const Text(
                        'Mở khóa bằng thông tin dự phòng & Quét NFC',
                      ),
                    ),
                  ),
                ],
              ],
              if (isBusy) ...[
                const SizedBox(height: AppSpacing.sm),
                const LinearProgressIndicator(),
                if (widget.busy && widget.onCancel != null)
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
