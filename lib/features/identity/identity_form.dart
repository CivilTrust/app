import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/flow_widgets.dart';
import '../../core/models/identity_profile.dart';
import '../../ui/app_theme.dart';
import '../../ui/form_fields.dart';
import '../agreements/agreement_validator.dart';
import '../workspace/agreement_vault.dart';
import 'csca_trust_store_loader.dart';
import 'document_reader_parser.dart';
import 'icao_pkd_parser.dart';

/// Vault record id for the user's own reusable details.
const savedProfileId = 'profile:self';

IdentityProfile? loadSavedProfile(AgreementVault? vault) {
  if (vault == null || !vault.unlocked) return null;
  final record = vault.records
      .where((r) => r['localId'] == savedProfileId)
      .firstOrNull;
  try {
    return record == null
        ? null
        : IdentityProfile.fromJson(
            Map<String, dynamic>.from(record['profile'] as Map),
          );
  } catch (_) {
    return null;
  }
}

Future<void> saveProfile(AgreementVault vault, IdentityProfile profile) =>
    vault.put(savedProfileId, {
      'localId': savedProfileId,
      'kind': 'profile',
      'profile': profile.toJson(),
    });

/// Form for self-declared personal details. Calls [onConfirmed] with a
/// normalized profile (fresh salt) once every field and the declaration are
/// valid. Never reads a chip and never uses mock data.
class IdentityForm extends StatefulWidget {
  const IdentityForm({
    required this.onConfirmed,
    this.initial,
    this.vault,
    this.enabled = true,
    this.confirmLabel = 'Xác nhận thông tin',
    super.key,
  });

  final Future<void> Function(IdentityProfile profile) onConfirmed;
  final IdentityProfile? initial;

  /// When unlocked, offers "use saved details" and "save for next time".
  final AgreementVault? vault;
  final bool enabled;
  final String confirmLabel;

  @override
  State<IdentityForm> createState() => _IdentityFormState();
}

class _IdentityFormState extends State<IdentityForm> {
  final _formKey = GlobalKey<FormState>();
  final _validator = const AgreementValidator();
  final name = TextEditingController();
  final dob = TextEditingController();
  final number = TextEditingController();
  final issued = TextEditingController();
  final issuedBy = TextEditingController();
  final permanent = TextEditingController();
  final current = TextEditingController();
  String documentType = 'can-cuoc';
  bool sameAddress = true;
  bool declared = false;
  bool saveForReuse = true;
  bool busy = false;
  DocumentAutofillResult? lastAutofill;

  @override
  void initState() {
    super.initState();
    final start = widget.initial ?? loadSavedProfile(widget.vault);
    if (start != null) _fill(start);
  }

  void _fill(IdentityProfile p) {
    name.text = p.fullName;
    dob.text = p.dateOfBirth;
    documentType = IdentityProfile.documentTypes.containsKey(p.documentType)
        ? p.documentType
        : 'can-cuoc';
    number.text = p.documentNumber;
    issued.text = p.issuedDate;
    issuedBy.text = p.issuedBy;
    permanent.text = p.permanentAddress;
    current.text = p.currentAddress;
    sameAddress = p.currentAddress == p.permanentAddress;
    declared = false;
  }

  void _applyAutofill(DocumentAutofillResult result) {
    setState(() {
      documentType = IdentityProfile.documentTypes.containsKey(result.documentType)
          ? result.documentType
          : 'cccd';
      name.text = result.fullName;
      number.text = result.documentNumber;
      if (result.dateOfBirth != null) dob.text = result.dateOfBirth!;
      if (result.issuedDate != null) issued.text = result.issuedDate!;
      if (result.issuedBy != null && result.issuedBy!.isNotEmpty) {
        issuedBy.text = result.issuedBy!;
      }
      if (result.permanentAddress != null &&
          result.permanentAddress!.isNotEmpty) {
        permanent.text = result.permanentAddress!;
        if (sameAddress) current.text = result.permanentAddress!;
      }
      declared = false;
      lastAutofill = result;
    });
  }

  Future<void> _openAutofillSheet() async {
    CscaTrustStore? trustStore;
    try {
      trustStore = await CscaTrustStoreLoader.load();
    } catch (_) {
      // Trust store is optional for QR/MRZ autofill.
    }
    if (!mounted) return;
    final result = await showModalBottomSheet<DocumentAutofillResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => _DocumentAutofillSheet(trustStore: trustStore),
    );
    if (result != null && mounted) {
      _applyAutofill(result);
    }
  }
  @override
  void dispose() {
    for (final c in [name, dob, number, issued, issuedBy, permanent, current]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (!declared) return;
    setState(() => busy = true);
    try {
      final profile = IdentityProfile.create(
        fullName: name.text,
        dateOfBirth: dob.text,
        documentType: documentType,
        documentNumber: number.text,
        issuedDate: issued.text,
        issuedBy: issuedBy.text,
        permanentAddress: permanent.text,
        currentAddress: sameAddress ? permanent.text : current.text,
      );
      final vault = widget.vault;
      if (saveForReuse && vault != null && vault.unlocked) {
        await saveProfile(vault, profile);
      }
      await widget.onConfirmed(profile);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final saved = loadSavedProfile(widget.vault);
    final now = DateTime.now();
    final enabled = widget.enabled && !busy;
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: OutlinedButton.icon(
              onPressed: enabled ? _openAutofillSheet : null,
              icon: const Icon(Icons.qr_code_scanner_outlined),
              label: const Text(
                'Điền nhanh từ CCCD / Hộ chiếu (QR · MRZ · Chip)',
              ),
            ),
          ),
          if (lastAutofill != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TrustNotice(
                tone: lastAutofill!.warnings.isEmpty
                    ? AppTone.info
                    : AppTone.warning,
                title: 'Đã điền nhanh từ ${lastAutofill!.sourceLabel}',
                message: [
                  if (lastAutofill!.checkDigitsValid == true)
                    'Check digit ICAO 9303 hợp lệ.',
                  if (lastAutofill!.passiveAuthResult != null)
                    lastAutofill!.passiveAuthResult!.details,
                  ...lastAutofill!.warnings,
                  'Hãy kiểm tra lại các trường bên dưới và tích cam đoan trước khi xác nhận.',
                ].join(' '),
              ),
            ),
          if (saved != null && widget.initial == null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: OutlinedButton.icon(
                onPressed: enabled ? () => setState(() => _fill(saved)) : null,
                icon: const Icon(Icons.person_search_outlined),
                label: Text('Dùng thông tin đã lưu (${saved.fullName})'),
              ),
            ),
          TextFormField(
            controller: name,
            enabled: enabled,
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.name],
            maxLength: 70,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            decoration: const InputDecoration(
              labelText: 'Họ và tên',
              helperText: 'Ghi đúng như trên giấy tờ tùy thân.',
            ),
            validator: _validator.validateFullName,
          ),
          const SizedBox(height: 8),
          DateFormField(
            controller: dob,
            enabled: enabled,
            label: 'Ngày sinh',
            helper: 'Người ký phải đủ 18 tuổi.',
            firstDate: DateTime(1900),
            lastDate: now,
            validator: _validator.validateDateOfBirth,
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: documentType,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Loại giấy tờ'),
            items: [
              for (final entry in IdentityProfile.documentTypes.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: enabled
                ? (v) => setState(() => documentType = v ?? documentType)
                : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: number,
            enabled: enabled,
            keyboardType: documentType == 'ho-chieu'
                ? TextInputType.text
                : TextInputType.number,
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.next,
            maxLength: 12,
            inputFormatters: [
              documentType == 'ho-chieu'
                  ? FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]'))
                  : FilteringTextInputFormatter.digitsOnly,
            ],
            autovalidateMode: AutovalidateMode.onUserInteraction,
            decoration: InputDecoration(
              labelText: documentType == 'ho-chieu'
                  ? 'Số hộ chiếu'
                  : 'Số giấy tờ (12 số)',
              helperText: documentType == 'ho-chieu'
                  ? 'Số hộ chiếu (6–12 ký tự chữ/số, ví dụ: C1234567).'
                  : 'Số định danh cá nhân in trên căn cước/CCCD.',
            ),
            validator: (v) => _validator.validateDocumentNumber(
              v,
              dateOfBirth: dob.text,
              documentType: documentType,
            ),
          ),
          const SizedBox(height: 4),
          DateFormField(
            controller: issued,
            enabled: enabled,
            label: 'Ngày cấp',
            firstDate: documentType == 'ho-chieu'
                ? DateTime(1990)
                : DateTime(2016),
            lastDate: now,
            validator: (v) => _validator.validateIssuedDate(
              v,
              dateOfBirth: dob.text,
              documentType: documentType,
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: issuedBy,
            enabled: enabled,
            textInputAction: TextInputAction.next,
            maxLength: 120,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            decoration: const InputDecoration(
              labelText: 'Nơi cấp',
              helperText: 'Ghi như trên giấy tờ.',
            ),
            validator: _validator.validateIssuedBy,
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final suggestion in const [
                'Bộ Công an',
                'Cục Cảnh sát QLHC về TTXH',
                'Cục Quản lý xuất nhập cảnh',
              ])
                ActionChip(
                  label: Text(suggestion),
                  onPressed: enabled
                      ? () => setState(() => issuedBy.text = suggestion)
                      : null,
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: permanent,
            enabled: enabled,
            minLines: 2,
            maxLines: 3,
            maxLength: 200,
            textCapitalization: TextCapitalization.sentences,
            autofillHints: const [AutofillHints.fullStreetAddress],
            autovalidateMode: AutovalidateMode.onUserInteraction,
            decoration: const InputDecoration(
              labelText: 'Địa chỉ thường trú',
              helperText: 'Số nhà, đường, phường/xã, tỉnh/thành phố.',
            ),
            validator: _validator.validateAddress,
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: sameAddress,
            onChanged: enabled
                ? (v) => setState(() => sameAddress = v ?? true)
                : null,
            title: const Text('Nơi ở hiện tại giống địa chỉ thường trú'),
          ),
          if (!sameAddress)
            TextFormField(
              controller: current,
              enabled: enabled,
              minLines: 2,
              maxLines: 3,
              maxLength: 200,
              textCapitalization: TextCapitalization.sentences,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              decoration: const InputDecoration(labelText: 'Nơi ở hiện tại'),
              validator: _validator.validateAddress,
            ),
          const SizedBox(height: 8),
          // Material (not a coloured Container) so the tile's ink is visible.
          Material(
            color: AppTone.warning.background,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: AppTone.warning.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: CheckboxListTile(
              controlAffinity: ListTileControlAffinity.leading,
              value: declared,
              onChanged: enabled
                  ? (v) => setState(() => declared = v ?? false)
                  : null,
              title: const Text(
                'Tôi cam đoan thông tin trên là của chính tôi, đúng với giấy tờ tùy thân và chịu trách nhiệm trước pháp luật nếu khai sai.',
              ),
            ),
          ),
          if (widget.vault?.unlocked == true)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: saveForReuse,
              onChanged: enabled
                  ? (v) => setState(() => saveForReuse = v ?? false)
                  : null,
              title: const Text('Lưu vào kho mã hóa để dùng cho hợp đồng sau'),
            ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: enabled && declared ? _submit : null,
            icon: const Icon(Icons.how_to_reg_outlined),
            label: Text(widget.confirmLabel),
          ),
        ],
      ),
    );
  }
}

/// Read-only card for confirmed self-declared details.
class IdentityProfileCard extends StatelessWidget {
  const IdentityProfileCard({
    required this.profile,
    required this.role,
    this.onEdit,
    super.key,
  });
  final IdentityProfile profile;
  final String role;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) => IdentitySummary(
    role: role,
    identity: {
      'displayName': profile.fullName,
      'source': 'self-declared',
      'attributes': profile.toJson(),
    },
    trailing: onEdit == null
        ? null
        : TextButton(onPressed: onEdit, child: const Text('Sửa')),
  );
}

class _DocumentAutofillSheet extends StatefulWidget {
  const _DocumentAutofillSheet({this.trustStore});
  final CscaTrustStore? trustStore;

  @override
  State<_DocumentAutofillSheet> createState() => _DocumentAutofillSheetState();
}

class _DocumentAutofillSheetState extends State<_DocumentAutofillSheet> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    if (data?.text != null && data!.text!.trim().isNotEmpty) {
      setState(() {
        _controller.text = data.text!;
        _error = null;
      });
    }
  }

  void _parseAndApply() {
    try {
      final parsed = DocumentReaderParser.parseAuto(
        _controller.text,
        trustStore: widget.trustStore,
      );
      Navigator.of(context).pop(parsed);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = 'Không đọc được dữ liệu: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Đọc & điền nhanh CCCD / Hộ chiếu',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Dán chuỗi QR trên mặt trước CCCD, 2–3 dòng MRZ (Hộ chiếu / CCCD mặt sau), hoặc JSON chip NFC (dg1 + sod). Dữ liệu được xử lý hoàn toàn cục bộ trên thiết bị.',
            ),
            if (widget.trustStore != null) ...[
              const SizedBox(height: 8),
              Text(
                'Trust anchor sẵn sàng: ${widget.trustStore!.certificates.length} CSCA (${widget.trustStore!.countries.length} quốc gia, có CSCA ePassport Việt Nam).',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _controller,
              minLines: 4,
              maxLines: 8,
              decoration: InputDecoration(
                labelText: 'Dữ liệu QR / MRZ / Chip JSON',
                hintText:
                    'VD QR CCCD: 001099012345||NGUYEN VAN A|01011990|Nam|Ha Noi|15052021\n'
                    'Hoặc MRZ Hộ chiếu 2 dòng (44 ký tự/dòng)...',
                errorText: _error,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                OutlinedButton.icon(
                  onPressed: _pasteFromClipboard,
                  icon: const Icon(Icons.content_paste),
                  label: const Text('Dán'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Đóng'),
                ),
                FilledButton.icon(
                  onPressed: _parseAndApply,
                  icon: const Icon(Icons.auto_fix_high),
                  label: const Text('Phân tích & điền'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
