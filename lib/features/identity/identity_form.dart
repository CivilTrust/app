import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/flow_widgets.dart';
import '../../core/models/identity_profile.dart';
import '../../ui/app_theme.dart';
import '../../ui/form_fields.dart';
import '../agreements/agreement_validator.dart';
import '../workspace/agreement_vault.dart';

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
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.next,
            maxLength: 12,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            autovalidateMode: AutovalidateMode.onUserInteraction,
            decoration: const InputDecoration(
              labelText: 'Số giấy tờ (12 số)',
              helperText: 'Số định danh cá nhân in trên căn cước/CCCD.',
            ),
            validator: (v) =>
                _validator.validateDocumentNumber(v, dateOfBirth: dob.text),
          ),
          const SizedBox(height: 4),
          DateFormField(
            controller: issued,
            enabled: enabled,
            label: 'Ngày cấp',
            firstDate: DateTime(2016),
            lastDate: now,
            validator: (v) =>
                _validator.validateIssuedDate(v, dateOfBirth: dob.text),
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
