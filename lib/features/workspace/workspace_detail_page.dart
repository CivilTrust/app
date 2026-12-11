import '../agreements/agreement_validator.dart';
import '../artifacts/protected_bundle.dart';
import '../../ui/form_fields.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';

import '../../core/encoding/encoding_utils.dart';

import '../../app/flow_widgets.dart';
import '../../core/config/app_config.dart';
import '../../core/config/environment_check.dart';
import '../../core/models/agreement.dart';
import '../../core/formatting/display_formatters.dart';
import '../../core/models/identity_evidence.dart';
import '../../core/models/party_role.dart';
import '../identity/identity_context.dart';
import '../identity/nfc_scan_page.dart';
import '../identity/identity_service.dart';
import '../payment/payment_details.dart';
import '../payment/payment_qr_card.dart';
import '../sessions/invite_url.dart';
import 'workflow_rules.dart';
import 'workspace_overview.dart';
import '../identity/identity_verify_card.dart';
import '../identity/mrz_ocr_service.dart';
import '../identity/mrz_scan_outcome.dart';
import 'contract_reader_page.dart';
import '../../ui/app_theme.dart';
import '../../ui/save_bytes.dart';
import '../../ui/notifier.dart';
import '../../ui/components.dart';

import 'package:qr_flutter/qr_flutter.dart';

import 'workspace_artifacts.dart';
import 'workspace_service.dart';
import 'payer_proposal.dart';
import '../../app/more_menu.dart';
import '../../core/models/party_signature.dart';
import '../agreements/contract_template.dart';
import '../agreements/contract_template_service.dart';
import '../home/home_dashboard.dart' show SquareIconButton;
import '../payment/vietqr_banks.dart';
import 'detail_widgets.dart';
import 'vault_views.dart';

class WorkspaceDetailPage extends StatefulWidget {
  const WorkspaceDetailPage({
    required this.service,
    required this.localId,
    required this.config,
    required this.unlock,
    required this.copyDraft,
    super.key,
  });
  final WorkspaceService service;
  final String localId;
  final AppConfig config;
  final Future<bool> Function() unlock;
  final Future<void> Function(Map<String, dynamic>) copyDraft;
  @override
  State<WorkspaceDetailPage> createState() => _WorkspaceDetailPageState();
}

class _WorkspaceDetailPageState extends State<WorkspaceDetailPage>
    with WidgetsBindingObserver {
  late final identity = IdentityService.forMode(widget.config.identityMode);
  late final artifacts = WorkspaceArtifacts(widget.service, widget.config);
  final bank = {
    for (final key in ['bankBin', 'accountNumber', 'accountName'])
      key: TextEditingController(),
  };
  final reference = TextEditingController();
  final feedback = TextEditingController();
  Uint8List? attachment;
  IdentityEvidence? recipientPreview;
  bool transferDeclared = false, attachmentReviewed = false;
  bool busy = false, reviewed = false, consent = false, received = false;
  bool readToEnd = false;
  String _message = '';
  AppTone messageTone = AppTone.success;
  String get message => _message;
  set message(String value) {
    _message = value;
    messageTone = AppTone.success;
  }

  void warn(String value) {
    _message = value;
    messageTone = AppTone.warning;
  }

  Map<String, dynamic> get record => widget.service.record(widget.localId);
  SigningSession get session => widget.service.session(record);
  @override
  void initState() {
    super.initState();
    widget.service.vault.addListener(changed);
    WidgetsBinding.instance.addObserver(this);
    loadBank();
    loadIdentityBac();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) refresh();
    });
  }

  /// Restores the MRZ BAC key saved with this record so retries and the later
  /// signing step only need a chip tap instead of rescanning the document.
  void loadIdentityBac() {
    if (!widget.service.vault.unlocked) return;
    final key = widget.service.bacKeyOf(record);
    if (key != null) identity.setBacKey(key);
  }

  void loadBank() {
    if (!widget.service.vault.unlocked) return;
    for (final entry in bank.entries) {
      entry.value.text = session.draft.fields[entry.key] ?? '';
    }
  }

  void changed() {
    if (!mounted) return;
    if (!widget.service.vault.unlocked) {
      for (final controller in bank.values) {
        controller.clear();
      }
      reference.clear();
      feedback.clear();
      recipientPreview = null;
      attachment = null;
      transferDeclared = false;
      attachmentReviewed = false;
      reviewed = false;
      readToEnd = false;
      consent = false;
      received = false;
    } else {
      loadIdentityBac();
    }
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) identity.cancel();
  }

  @override
  void dispose() {
    widget.service.vault.removeListener(changed);
    WidgetsBinding.instance.removeObserver(this);
    identity.dispose();
    for (final c in bank.values) {
      c.dispose();
    }
    reference.dispose();
    feedback.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) {
        setState(() {
          _message = 'Không thể tiếp tục: ${friendlyError(e)}';
          messageTone = AppTone.danger;
        });
        showAppToast(context, friendlyError(e), tone: AppTone.danger);
      }
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> refresh() => run(() async {
    await widget.service.sync(widget.localId);
    if (!mounted) return;
    loadBank();
    recipientPreview = null;
    reviewed = false;
    readToEnd = false;
    consent = false;
    received = false;
    message = 'Đã cập nhật trạng thái mới nhất và kiểm tra chuỗi chữ ký.';
    if (WorkflowRules.isPayerProposal(session.draft) &&
        session.partyA != null &&
        session.partyB != null &&
        record['pending'] == null) {
      try {
        await artifacts.savePayerStage(widget.localId);
      } catch (_) {
        warn(
          'Đã đồng bộ nhưng chưa lưu/tải được gói PDF nguyên bản. Dùng nút lưu hồ sơ để thử lại, không ký lại.',
        );
      }
    }
    if (record['finalized'] == true && record['archive'] == null) {
      await artifacts.fetch(widget.localId);
    }
  });
  bool allows(WorkflowAction action) {
    if (busy ||
        record['readOnly'] == true ||
        record['pending'] != null ||
        record['version'] == 0 ||
        record['finalized'] == true) {
      return false;
    }
    try {
      WorkflowRules.next(
        session.state,
        PartyRole.values.byName(record['role'] as String),
        WorkflowRules.creator(session.draft),
        action,
        payerProposal: WorkflowRules.isPayerProposal(session.draft),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> act(
    WorkflowAction action, {
    IdentityEvidence? signerEvidence,
  }) => run(() async {
    final before = record['version'];
    final bankValues = {
      for (final e in bank.entries) e.key: e.value.text.trim(),
    };
    loadIdentityBac();
    final fresh = await widget.service.sync(widget.localId);
    if (fresh['version'] != before) {
      loadBank();
      recipientPreview = null;
      reviewed = false;
      consent = false;
      received = false;
      throw StateError(
        'Phiên đã thay đổi. Xem lại trạng thái/nội dung mới rồi xác nhận lại.',
      );
    }
    await widget.service.act(
      widget.localId,
      action,
      identityService: identity,
      consent: consent && reviewed,
      bankFields: action == WorkflowAction.approve ? bankValues : null,
      paymentReference: reference.text,
      attachment: attachment,
      responseNote: feedback.text,
      recipientEvidence: recipientPreview,
      signerEvidence: signerEvidence,
    );
    reviewed = false;
    recipientPreview = null;
    consent = false;
    received = false;
    loadBank();
    message = 'Đã lưu và gửi thao tác cho bên kia.';
    if (action == WorkflowAction.reportTransfer ||
        action == WorkflowAction.escalateUnconfirmed ||
        (WorkflowRules.isPayerProposal(session.draft) &&
            session.partyA != null &&
            session.partyB != null)) {
      try {
        if (action == WorkflowAction.confirmReceived) {
          await artifacts.finalize(widget.localId);
        } else if (action == WorkflowAction.reportTransfer ||
            action == WorkflowAction.escalateUnconfirmed) {
          await artifacts.saveDisputeEvidence(widget.localId);
        } else {
          await artifacts.savePayerStage(widget.localId);
        }
        message = 'Đã đồng bộ thao tác, đóng gói ZIP và gửi Notary (nếu bật).';
        attachment = null;
        transferDeclared = false;
        attachmentReviewed = false;
        reference.clear();
      } catch (_) {
        warn(
          'Thao tác đã đồng bộ nhưng gói hồ sơ chưa lưu/công bố xong. Làm mới hoặc dùng nút lưu hồ sơ để tiếp tục, không ký/báo chuyển lại.',
        );
      }
    }
  });
  Future<void> confirmAndAct(WorkflowAction action) async {
    final payer = WorkflowRules.isPayerProposal(session.draft);
    final (title, points, label, destructive) = switch (action) {
      WorkflowAction.approve => (
        payer ? 'Khóa bản cuối của hợp đồng?' : 'Khóa nội dung hợp đồng?',
        [
          payer
              ? 'Danh tính và tài khoản nhận tiền của Bên A được ghi vào bản cuối.'
              : 'Điều khoản và tài khoản nhận tiền được khóa lại.',
          'Sau khi khóa không sửa được nội dung; muốn thay đổi phải tạo đề xuất mới.',
        ],
        'Khóa nội dung',
        false,
      ),
      WorkflowAction.sign => (
        'Ký hợp đồng?',
        [
          'Bạn ký cho đúng nội dung đang hiển thị, bằng danh tính vừa đọc.',
          'Chữ ký được gửi cho bên kia và lưu làm bằng chứng.',
        ],
        'Ký hợp đồng',
        false,
      ),
      WorkflowAction.reportTransfer => (
        'Báo đã chuyển khoản?',
        [
          'Bạn xác nhận đã thực sự chuyển tiền, không chỉ mở mã QR.',
          'Thông báo và chứng từ (nếu có) được gửi cho Bên A.',
        ],
        'Báo đã chuyển',
        false,
      ),
      WorkflowAction.confirmReceived => (
        'Xác nhận đã nhận tiền?',
        [
          'Bạn đã tự thấy tiền về tài khoản trong app ngân hàng.',
          'Xác nhận này được ghi vào gói hồ sơ hoàn tất gửi cho Bên B.',
        ],
        'Xác nhận đã nhận',
        false,
      ),
      WorkflowAction.requestChanges => (
        'Đề nghị Bên B chỉnh sửa?',
        [
          'Đề xuất hiện tại sẽ đóng lại.',
          'Bên B cần tạo đề xuất mới từ nội dung cũ.',
        ],
        'Gửi đề nghị sửa',
        true,
      ),
      WorkflowAction.decline => (
        'Từ chối đề xuất?',
        ['Đề xuất sẽ đóng lại và không thể ký tiếp.'],
        'Từ chối',
        true,
      ),
      WorkflowAction.reportIssue => (
        'Báo chưa thấy tiền?',
        [
          'Bên B nhận phản hồi rằng bạn chưa thấy tiền hoặc có sai lệch.',
          'Bên B có thể gửi lại thông tin hoặc chứng từ chuyển khoản.',
        ],
        'Gửi phản hồi',
        true,
      ),
      WorkflowAction.escalateUnconfirmed => (
        'Báo Bên A chưa xác nhận?',
        [
          'Ghi nhận trạng thái tranh chấp khi bạn đã chuyển tiền nhưng Bên A chưa xác nhận.',
          'Bạn có thể xuất ngay gói PDF/ZIP chứa đủ 2 chữ ký, danh tính NFC và mã giao dịch làm bằng chứng.',
        ],
        'Khóa bằng chứng đối soát',
        true,
      ),
      WorkflowAction.requestCancel => (
        'Đề nghị hủy thỏa thuận?',
        [
          'Thỏa thuận tạm dừng ở trạng thái chờ bên kia xác nhận đồng ý hủy.',
          'Bên kia có quyền đồng ý hủy hẳn hoặc từ chối để tiếp tục.',
        ],
        'Gửi đề nghị hủy',
        true,
      ),
      WorkflowAction.acceptCancel => (
        'Đồng ý hủy thỏa thuận?',
        [
          'Thỏa thuận sẽ đóng vĩnh viễn và không thể ký hay thanh toán tiếp.',
          'Lịch sử các chữ ký trước đó vẫn được giữ lại làm bằng chứng.',
        ],
        'Xác nhận hủy',
        true,
      ),
      WorkflowAction.rejectCancel => (
        'Từ chối đề nghị hủy?',
        ['Thỏa thuận quay lại bước đang thực hiện trước đó.'],
        'Tiếp tục thỏa thuận',
        false,
      ),
      WorkflowAction.abandon => (
        'Hủy thỏa thuận này?',
        [
          'Thỏa thuận sẽ đóng lại ngay lập tức (chưa có chuyển khoản nào được ghi nhận).',
          'Các chữ ký/lịch sử trước đó (nếu có) vẫn được giữ làm nhật ký đối chiếu.',
        ],
        'Xác nhận hủy thỏa thuận',
        true,
      ),
    };
    if (await confirmIrreversible(
      context,
      title: title,
      points: points,
      confirmLabel: label,
      destructive: destructive,
    )) {
      if (action == WorkflowAction.escalateUnconfirmed &&
          feedback.text.trim().isEmpty) {
        feedback.text = 'Đã chuyển khoản nhưng Bên A chưa xác nhận';
      }
      if (action == WorkflowAction.abandon && feedback.text.trim().isEmpty) {
        feedback.text = switch (session.state) {
          AgreementState.draft => 'Người tạo rút đề xuất',
          AgreementState.bothSigned => 'Hủy do chưa phát sinh chuyển khoản',
          _ => 'Hủy do chưa đủ chữ ký xác nhận',
        };
      }
      await act(action);
    }
  }

  Future<void> showInviteQr(String url) => showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Mã QR lời mời'),
      content: SizedBox(
        width: 280,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(12),
              child: QrImageView(
                data: url,
                size: 240,
                semanticsLabel: 'Mã QR chứa link mời ký',
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Chỉ cho đúng bên kia quét trực tiếp. Mã này là quyền truy cập hợp đồng; không chụp màn hình gửi lên nhóm chat công khai.',
              style: TextStyle(color: AppTone.warning.foreground),
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Đóng'),
        ),
      ],
    ),
  );

  Future<void> pickAttachment() => run(() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['png', 'jpg', 'jpeg', 'pdf'],
    );
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty || bytes.length > TransferEvidence.maxAttachmentBytes) {
      throw const FormatException('Chứng từ tối đa 1 MiB.');
    }
    TransferEvidence.mime(bytes);
    attachment = bytes;
    attachmentReviewed = false;
  });
  List<Widget> _recipientFields(bool payerProposal) {
    final enabled = !busy && (!payerProposal || recipientPreview != null);
    void changed() {
      if (payerProposal) setState(() => reviewed = false);
    }

    const validator = AgreementValidator();
    return [
      const SizedBox(height: 20),
      BankPickerFormField(
        controller: bank['bankBin']!,
        enabled: enabled,
        validator: validator.validateBankBin,
        onChanged: changed,
      ),
      const SizedBox(height: 12),
      TextFormField(
        controller: bank['accountNumber'],
        enabled: enabled,
        onChanged: (_) => changed(),
        maxLength: 19,
        autocorrect: false,
        enableSuggestions: false,
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp('[0-9A-Za-z]')),
        ],
        autovalidateMode: AutovalidateMode.onUserInteraction,
        validator: validator.validateAccountNumber,
        decoration: const InputDecoration(
          labelText: 'Số tài khoản nhận tiền',
          helperText: '4–19 ký tự chữ hoặc số, không có khoảng trắng.',
        ),
      ),
      const SizedBox(height: 4),
      TextFormField(
        controller: bank['accountName'],
        enabled: enabled,
        onChanged: (_) => changed(),
        maxLength: 70,
        textCapitalization: TextCapitalization.characters,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        validator: validator.validateAccountName,
        decoration: const InputDecoration(
          labelText: 'Tên người nhận do A xác nhận',
          helperText: 'Ghi đúng như trong app ngân hàng.',
        ),
      ),
    ];
  }

  Future<void> readRecipient() => run(() async {
    loadIdentityBac();
    final value = await NfcScanPage.show(
      context,
      identityService: identity,
      identityContext: IdentityContext.create(
        ceremonyId: session.draft.fields['identityCeremonyId']!,
        role: 'partyA',
      ),
      consent: consent,
      roleLabel: 'Bên A',
      profile: widget.service.identityProfileOf(record),
    );
    if (value == null || !mounted || !widget.service.vault.unlocked) return;
    final ageError = const AgreementValidator().signerAgeError(
      value.attributes['dateOfBirth']?.toString(),
    );
    if (ageError != null) throw StateError(ageError);
    recipientPreview = value;
    if (bank['bankBin']!.text.isEmpty) bank['bankBin']!.text = '970436';
    if (bank['accountName']!.text.isEmpty) {
      bank['accountName']!.text = value.displayName;
    }
    reviewed = false;
    message = identity.isManual
        ? 'Đã xác nhận thông tin của A. Nhập và kiểm tra tài khoản nhận tiền trước khi khóa bản cuối.'
        : identity.isMock
        ? 'Đã đọc danh tính mock A. Nhập và kiểm tra tài khoản nhận tiền trước khi khóa bản cuối.'
        : 'Đã đọc danh tính A từ chip CCCD / Hộ chiếu. Nhập và kiểm tra tài khoản nhận tiền trước khi khóa bản cuối.';
  });
  Future<void> download() => run(() async {
    final bundle = await artifacts.local(widget.localId);
    if (!mounted) return;
    await exportBundleWithOptionalPassword(
      context,
      baseName: 'civiltrust-${session.draft.id}',
      zipBytes: bundle.zip,
    );
  });
  // ---------------------------------------------------------------------
  // Figma detail screens: one panel per stage, primary action pinned at
  // the bottom, secondary actions as sheets or in the "…" menu.
  // ---------------------------------------------------------------------

  String get _inviteUrl {
    final code = widget.service.invite(record);
    return {'http', 'https'}.contains(Uri.base.scheme)
        ? buildInviteUrl(Uri.base, code)
        : 'join=$code';
  }

  Future<void> copyInvite() => run(() async {
    await Clipboard.setData(ClipboardData(text: _inviteUrl));
    if (mounted) showAppToast(context, 'Đã sao chép link mời.');
    message =
        'Đã sao chép link mời riêng cho ${WorkflowRules.creator(session.draft).other.label}. Chỉ gửi qua kênh tin cậy.';
  });

  static String? _nameOf(PartySignature? party) {
    if (party == null) return null;
    final attributes = party.identity['attributes'];
    final name = attributes is Map ? attributes['fullName'] : null;
    return (name ?? party.identity['displayName'])?.toString();
  }

  String _vnd(int value) =>
      DisplayFormatters.vnd(value).replaceAll(' VNĐ', '₫');

  List<({String label, String value, bool mono})> _termRows(SigningSession s) {
    final draft = s.draft;
    final template = ContractTemplateService.templates
        .where((t) => t.id == draft.templateId)
        .firstOrNull;
    final rows = <({String label, String value, bool mono})>[];
    for (final (role, party) in [
      (PartyRole.partyA, s.partyA),
      (PartyRole.partyB, s.partyB),
    ]) {
      final name = _nameOf(party);
      if (name != null && name.isNotEmpty) {
        rows.add(info(role.businessLabel(draft.templateId), name));
      }
    }
    var count = 0;
    for (final spec in template?.fields ?? const <ContractFieldSpec>[]) {
      final value = draft.fields[spec.key]?.trim() ?? '';
      if (value.isEmpty || spec.multiline || count >= 5) continue;
      count++;
      rows.add(switch (spec.kind) {
        FieldKind.money => info(
          spec.label,
          _vnd(int.tryParse(value) ?? 0),
          mono: true,
        ),
        FieldKind.percent => info(spec.label, '$value%/năm'),
        _ => info(spec.label, value),
      });
    }
    if (rows.length < 2) {
      rows.add(info('Số tiền', _vnd(draft.amountVnd), mono: true));
    }
    return rows;
  }

  List<({String label, String value, bool mono})> _paymentRows(
    PaymentDetails payment,
  ) => [
    info('Ngân hàng', bankByBin(payment.bankBin)?.shortName ?? payment.bankBin),
    info('Số tài khoản', payment.accountNumber, mono: true),
    info('Tên người nhận', payment.accountName),
  ];

  List<({String label, String value, bool mono})> _transferRows(
    SigningSession s,
  ) {
    final transfer = s.transfer;
    final at = DateTime.tryParse(transfer?['reportedAt']?.toString() ?? '');
    final reference = transfer?['reference']?.toString().trim() ?? '';
    return [
      if (at != null) info('Đã báo lúc', DisplayFormatters.dateTime(at)),
      info('Số tiền', _vnd(s.draft.amountVnd), mono: true),
      if (transfer != null)
        info('Mã giao dịch', reference.isEmpty ? '—' : reference, mono: true),
      if (transfer != null)
        info('Chứng từ', transfer['attachment'] == null ? 'Không có' : '1 tệp'),
    ];
  }

  Widget _transferAttachment(SigningSession s) {
    final data = s.transfer?['attachment'];
    if (data is! Map) return const SizedBox.shrink();
    final mime = data['mime'] as String;
    final bytes = Uint8List.fromList(
      base64UrlDecodeNoPadding(data['bytes'] as String),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: AppSpacing.md),
        if (mime.startsWith('image/'))
          ClipRRect(
            borderRadius: AppRadius.large,
            child: Image.memory(
              bytes,
              height: 180,
              fit: BoxFit.cover,
              errorBuilder: (_, error, stack) =>
                  const Text('Không xem trước được ảnh chứng từ.'),
            ),
          ),
        LinkTile(
          icon: Icons.download_outlined,
          title: 'Tải chứng từ B cung cấp',
          subtitle: 'Chưa được ngân hàng kiểm chứng',
          onTap: busy
              ? null
              : () => run(() async {
                  final extension = mime == 'application/pdf'
                      ? 'pdf'
                      : mime == 'image/png'
                      ? 'png'
                      : 'jpg';
                  await saveBytes(
                    fileName: 'civiltrust-transfer.$extension',
                    bytes: bytes,
                    mimeType: mime,
                  );
                }),
        ),
      ],
    );
  }

  Future<void> openReader() async {
    final read = await ContractReaderPage.open(
      context,
      title: session.draft.title,
      text: session.draft.terms,
      code: agreementCode(session.draft.id),
    );
    if (read && mounted) setState(() => readToEnd = true);
  }

  TextField _sheetField(
    TextEditingController controller,
    String label, {
    String? helper,
    String? hint,
    VoidCallback? onChanged,
    int maxLength = 500,
  }) => TextField(
    controller: controller,
    maxLength: maxLength,
    minLines: 1,
    maxLines: 3,
    onChanged: onChanged == null ? null : (_) => onChanged(),
    decoration: InputDecoration(
      labelText: label,
      helperText: helper,
      hintText: hint,
      counterText: '',
    ),
  );

  /// S11 · Xác nhận ký hợp đồng.
  Future<void> signSheet(PartyRole role) async {
    final ceremonyId = session.draft.fields['identityCeremonyId'];
    bool usable(IdentityEvidence? e) =>
        e != null &&
        e.acceptedForSigning &&
        e.context?.role == role.name &&
        e.context?.ceremonyId == ceremonyId;
    final canReuse =
        usable(identity.lastEvidence) ||
        usable(widget.service.storedIdentityOf(record)) ||
        usable(widget.service.globalIdentity());
    var agreed = reviewed, scan = consent || canReuse;
    final payer = WorkflowRules.isPayerProposal(session.draft);
    final ok = await showActionSheet(
      context,
      title: 'Xác nhận ký hợp đồng',
      description:
          'Bạn ký với vai trò ${role.businessLabel(session.draft.templateId)}. '
          'Sau khi ký, nội dung bị khóa${role == PartyRole.partyB ? ' và bạn cần chuyển tiền cho ${PartyRole.partyA.businessLabel(session.draft.templateId).toLowerCase()}' : ''}.',
      confirmLabel: 'Xác minh & ký',
      canSubmit: () => agreed && scan,
      body: (sheet, refresh) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InfoTable(
            rows: [
              info(
                role == PartyRole.partyB
                    ? 'Cần chuyển sau khi ký'
                    : 'Số tiền nhận',
                _vnd(session.draft.amountVnd),
                mono: true,
              ),
              info('Mã hợp đồng', agreementCode(session.draft.id), mono: true),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          CheckboxListTile(
            value: agreed,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            onChanged: (v) {
              agreed = v ?? false;
              refresh();
            },
            title: Text(
              payer && role == PartyRole.partyB
                  ? 'Tôi đã kiểm tra danh tính và tài khoản của Bên A, đã đọc hết và đồng ý ký bản đã khóa.'
                  : 'Tôi đã đọc hết hợp đồng, thông tin nhận tiền và đồng ý với các điều khoản.',
            ),
          ),
          if (canReuse)
            const InfoNote(
              'Danh tính đã xác thực trước đó được dùng để ký. Bạn không phải quét lại CCCD / hộ chiếu.',
            )
          else
            CheckboxListTile(
              value: scan,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: (v) {
                scan = v ?? false;
                refresh();
              },
              secondary: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: AppPalette.of(sheet).signalTint,
                  borderRadius: AppRadius.medium,
                ),
                child: const Icon(Icons.nfc, size: 20),
              ),
              title: Text(
                identity.isMock
                    ? 'Đồng ý quét danh tính mô phỏng để ký'
                    : identity.isManual
                    ? 'Ký bằng thông tin tự khai của bạn'
                    : !identity.hasBacKey
                    ? 'Quét giấy tờ rồi chạm chip CCCD / hộ chiếu'
                    : 'Chạm CCCD / hộ chiếu vào mặt sau điện thoại',
              ),
              subtitle: const Text('Xác nhận đúng người ký bằng chip'),
            ),
        ],
      ),
    );
    if (!ok || !mounted) return;
    if (!canReuse &&
        !identity.isMock &&
        !identity.isManual &&
        !identity.hasBacKey) {
      final outcome = await const MrzOcrService().scanMrz(context);
      if (!mounted) return;
      final key = outcome.result?.mrzBacKey ?? '';
      if (outcome.exit == MrzScanExit.cancelled) return;
      if (outcome.exit != MrzScanExit.captured ||
          outcome.result?.checkDigitsValid != true ||
          key.isEmpty) {
        final message =
            'Chưa đọc được mã giấy tờ. Quét lại mặt sau CCCD / trang ảnh hộ chiếu.';
        setState(() {
          _message = message;
          messageTone = AppTone.danger;
        });
        showAppToast(context, message, tone: AppTone.danger);
        return;
      }
      identity.setBacKey(key);
    }
    IdentityEvidence? fresh;
    if (!canReuse) {
      fresh = await NfcScanPage.show(
        context,
        identityService: identity,
        identityContext: IdentityContext.create(
          ceremonyId: ceremonyId!,
          role: role.name,
        ),
        consent: true,
        roleLabel: role.label,
        profile: widget.service.identityProfileOf(record),
      );
      if (fresh == null || !mounted) return;
    }
    setState(() {
      reviewed = true;
      consent = true;
    });
    await act(WorkflowAction.sign, signerEvidence: fresh);
  }

  /// T1 · Báo đã chuyển khoản.
  Future<void> transferSheet() async {
    final reported = session.response?['action'] == 'reportIssue';
    final ready = record['signedArtifactReady'] == true;
    final ok = await showActionSheet(
      context,
      title: 'Báo đã chuyển ${_vnd(session.draft.amountVnd)}',
      description:
          '${PartyRole.partyA.businessLabel(session.draft.templateId)} sẽ nhận thông báo và tự kiểm tra tài khoản ngân hàng.',
      confirmLabel: reported ? 'Gửi lại thông báo' : 'Gửi thông báo',
      canSubmit: () =>
          ready &&
          transferDeclared &&
          (attachment == null || attachmentReviewed),
      body: (sheet, refresh) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sheetField(
            reference,
            'Mã giao dịch (không bắt buộc)',
            helper: 'Xem trong lịch sử giao dịch của app ngân hàng',
            maxLength: 200,
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            'Chứng từ (không bắt buộc)',
            style: Theme.of(sheet).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          if (attachment == null)
            DropZone(
              icon: Icons.image_outlined,
              title: 'Chọn ảnh hoặc PDF chuyển khoản',
              subtitle: 'PNG, JPEG hoặc PDF · tối đa 1 MB',
              onTap: busy
                  ? null
                  : () async {
                      await pickAttachment();
                      refresh();
                    },
            )
          else ...[
            LinkTile(
              icon: TransferEvidence.mime(attachment!).startsWith('image/')
                  ? Icons.image_outlined
                  : Icons.picture_as_pdf_outlined,
              title: TransferEvidence.mime(attachment!).startsWith('image/')
                  ? 'Ảnh chứng từ'
                  : 'Tệp PDF chứng từ',
              subtitle: '${(attachment!.length / 1024).ceil()} KB',
              onTap: null,
              trailing: IconButton(
                tooltip: 'Bỏ chứng từ',
                icon: const Icon(Icons.close),
                onPressed: () {
                  setState(() {
                    attachment = null;
                    attachmentReviewed = false;
                  });
                  refresh();
                },
              ),
            ),
            CheckboxListTile(
              value: attachmentReviewed,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: (v) {
                setState(() => attachmentReviewed = v ?? false);
                refresh();
              },
              title: const Text(
                'Tôi đã kiểm tra tệp và che thông tin nhạy cảm không cần thiết.',
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          const InfoNote(
            'Đây là thông tin bạn tự khai. Hợp đồng chỉ hoàn tất khi bên nhận xác nhận đã nhận tiền.',
          ),
          CheckboxListTile(
            value: transferDeclared,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            onChanged: (v) {
              setState(() => transferDeclared = v ?? false);
              refresh();
            },
            title: const Text(
              'Tôi đã thực sự chuyển khoản, không chỉ mở mã QR.',
            ),
          ),
          if (!ready)
            const StatusMessage(
              'Gói hợp đồng đã ký chưa lưu xong. Làm mới trạng thái rồi thử lại.',
              tone: AppTone.warning,
            ),
        ],
      ),
    );
    if (ok) await act(WorkflowAction.reportTransfer);
  }

  /// T5 · A xác nhận đã nhận tiền.
  Future<void> receivedSheet() async {
    var checked = received;
    final ok = await showActionSheet(
      context,
      title: 'Xác nhận đã nhận ${_vnd(session.draft.amountVnd)}',
      confirmLabel: 'Xác nhận đã nhận tiền',
      canSubmit: () => checked,
      body: (sheet, refresh) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sheetField(
            reference,
            'Ghi chú xác nhận (không bắt buộc)',
            helper: 'Không chứa dữ liệu nhạy cảm',
            maxLength: 200,
          ),
          const SizedBox(height: AppSpacing.md),
          const TrustNotice(
            title: 'Sau khi xác nhận, hợp đồng hoàn tất',
            message: 'Không thể hủy một phía. Xác nhận này được ghi vào gói hồ sơ gửi cho bên chuyển tiền.',
          ),
          CheckboxListTile(
            value: checked,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            onChanged: (v) {
              checked = v ?? false;
              refresh();
            },
            title: const Text(
              'Tôi đã tự kiểm tra tiền thực nhận trong app ngân hàng.',
            ),
          ),
        ],
      ),
    );
    if (!ok || !mounted) return;
    setState(() => received = true);
    await act(WorkflowAction.confirmReceived);
  }

  /// Sheet with one note field that sends [action] (T3, P4, X1, D1, decline).
  Future<void> noteSheet(
    WorkflowAction action, {
    required String title,
    required String description,
    required String fieldLabel,
    required String confirmLabel,
    String? helper,
    String? initial,
    bool required = true,
    CtaStyle style = CtaStyle.signal,
  }) async {
    feedback.text = initial ?? '';
    final ok = await showActionSheet(
      context,
      title: title,
      description: description,
      confirmLabel: confirmLabel,
      style: style,
      canSubmit: () => !required || feedback.text.trim().isNotEmpty,
      body: (sheet, refresh) => _sheetField(
        feedback,
        fieldLabel,
        helper: helper ?? 'Không ghi dữ liệu nhạy cảm',
        onChanged: refresh,
      ),
    );
    if (ok) await act(action);
  }

  /// D1 · B báo A chưa xác nhận: mã giao dịch + chứng từ bắt buộc.
  Future<void> escalateSheet() async {
    final existingProof = session.transfer?['attachment'] != null;
    feedback.text = session.transfer?['reference']?.toString() ?? '';
    final ok = await showActionSheet(
      context,
      title: 'Báo Bên A chưa xác nhận',
      description: 'Ghi mã giao dịch và đính kèm chứng từ chuyển khoản để khóa bằng chứng đối soát. Sau đó không bên nào hủy được hợp đồng; nếu A xác nhận muộn, hợp đồng vẫn hoàn tất.',
      confirmLabel: 'Khóa bằng chứng đối soát',
      style: CtaStyle.alert,
      canSubmit: () =>
          feedback.text.trim().isNotEmpty &&
          ((attachment != null && attachmentReviewed) ||
              (attachment == null && existingProof)),
      body: (sheet, refresh) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sheetField(
            feedback,
            'Mã giao dịch ngân hàng (bắt buộc)',
            helper: 'VD: FT2701020930 — được ký vào chuỗi sự kiện',
            onChanged: refresh,
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            existingProof
                ? 'Chứng từ (đã có từ lúc báo chuyển)'
                : 'Chứng từ chuyển khoản (bắt buộc)',
            style: Theme.of(sheet).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          if (attachment == null)
            DropZone(
              icon: Icons.upload_file,
              title: existingProof
                  ? 'Chọn tệp mới để thay thế (không bắt buộc)'
                  : 'Tải lên ảnh hoặc PDF chuyển khoản',
              subtitle: 'PNG, JPEG hoặc PDF · tối đa 1 MB',
              onTap: busy
                  ? null
                  : () async {
                      await pickAttachment();
                      refresh();
                    },
            )
          else ...[
            LinkTile(
              icon: TransferEvidence.mime(attachment!).startsWith('image/')
                  ? Icons.image_outlined
                  : Icons.picture_as_pdf_outlined,
              title: TransferEvidence.mime(attachment!).startsWith('image/')
                  ? 'Ảnh chứng từ'
                  : 'Tệp PDF chứng từ',
              subtitle: '${(attachment!.length / 1024).ceil()} KB',
              onTap: null,
              trailing: IconButton(
                tooltip: 'Bỏ chứng từ',
                icon: const Icon(Icons.close),
                onPressed: () {
                  setState(() {
                    attachment = null;
                    attachmentReviewed = false;
                  });
                  refresh();
                },
              ),
            ),
            CheckboxListTile(
              value: attachmentReviewed,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: (v) {
                setState(() => attachmentReviewed = v ?? false);
                refresh();
              },
              title: const Text(
                'Tôi đã kiểm tra tệp và che thông tin nhạy cảm. Tệp được chia sẻ mã hóa với A.',
              ),
            ),
          ],
        ],
      ),
    );
    if (ok) await act(WorkflowAction.escalateUnconfirmed);
  }

  Future<void> requestCancelSheet() => noteSheet(
    WorkflowAction.requestCancel,
    title: 'Đề nghị hủy thỏa thuận',
    description: 'Chỉ hủy được khi bên kia đồng ý, và chỉ trước khi thanh toán. Hợp đồng vẫn được lưu làm bằng chứng.',
    fieldLabel: 'Lý do đề nghị hủy (bắt buộc)',
    helper: 'Bên kia sẽ đọc được lý do này',
    confirmLabel: 'Gửi đề nghị hủy',
    style: CtaStyle.alert,
  );

  Future<void> exportEvidence() => run(() async {
    await artifacts.saveDisputeEvidence(widget.localId);
    final bundle = await artifacts.local(widget.localId);
    if (!mounted) return;
    await exportBundleWithOptionalPassword(
      context,
      baseName: 'civiltrust-${session.draft.id}',
      zipBytes: bundle.zip,
    );
    message = 'Đã lưu gói bằng chứng; PDF nguyên bản không đổi.';
  });

  void reviseDraft(PartyRole role) => widget.copyDraft({
    'localId': 'draft:${createIdentityNonce()}',
    'kind': 'form',
    'creatorRole': role.name,
    'templateId': session.draft.templateId,
    'fields': session.draft.fields,
    'revision':
        (int.tryParse(session.draft.fields['revision'] ?? '1') ?? 1) + 1,
    'supersedesAgreementId': session.draft.id,
  });

  Future<void> migrateEndpoint() => run(() async {
    final local = record;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Xác nhận đổi địa chỉ coordinator'),
        content: Text(
          'Hồ sơ cũ thuộc ${endpointOrigin(local['endpoint'] as String)}. App hiện dùng ${endpointOrigin(widget.config.coordinatorBaseUrl)}. Chỉ tiếp tục nếu nhóm kiểm soát server mới và đã giữ database. Capability sẽ được gửi đến server mới; app phải giải mã/kiểm đúng hồ sơ trước khi lưu thay đổi.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Tôi xác nhận server của nhóm'),
          ),
        ],
      ),
    );
    if (approved == true) {
      await widget.service.migrateToConfiguredEndpoint(
        widget.localId,
        confirmed: true,
      );
      message = 'Đã kiểm đúng hồ sơ và cập nhật endpoint.';
    }
  });

  void showMore() {
    final current = session, local = record;
    final role = PartyRole.values.byName(local['role'] as String);
    final payer = WorkflowRules.isPayerProposal(current.draft);
    showMoreMenuSheet(
      context,
      () => [
        MoreMenuEntry(
          icon: Icons.refresh,
          title: 'Làm mới trạng thái',
          onTap: refresh,
        ),
        if (local['isOwner'] == true) ...[
          MoreMenuEntry(
            icon: Icons.link,
            title: 'Sao chép lời mời đối tác',
            subtitle: 'Chỉ gửi qua kênh tin cậy',
            onTap: copyInvite,
          ),
          MoreMenuEntry(
            icon: Icons.qr_code_2,
            title: 'Hiện QR lời mời',
            onTap: () => showInviteQr(_inviteUrl),
          ),
        ],
        if (allows(WorkflowAction.requestCancel))
          MoreMenuEntry(
            icon: Icons.cancel_outlined,
            title: 'Đề nghị hủy thỏa thuận',
            subtitle: 'Cần bên kia đồng ý',
            onTap: requestCancelSheet,
          ),
        if (current.partyA != null &&
            current.partyB != null &&
            (payer ||
                current.state == AgreementState.awaitingReceipt ||
                current.state == AgreementState.paymentDisputed))
          MoreMenuEntry(
            icon: Icons.inventory_2_outlined,
            title: 'Lưu / khôi phục gói hồ sơ',
            subtitle: 'Ở trạng thái hiện tại',
            onTap: () => run(() async {
              if (current.state == AgreementState.paymentConfirmed &&
                  role == PartyRole.partyA &&
                  local['finalized'] != true) {
                await artifacts.finalize(widget.localId);
              } else if (current.state == AgreementState.awaitingReceipt ||
                  current.state == AgreementState.paymentDisputed) {
                await artifacts.saveDisputeEvidence(widget.localId);
              } else {
                await artifacts.savePayerStage(widget.localId);
              }
              message = 'Đã lưu gói bằng chứng; PDF nguyên bản không đổi.';
            }),
          ),
        if (local['finalized'] == true)
          MoreMenuEntry(
            icon: Icons.cloud_download_outlined,
            title: 'Lấy ZIP nguyên bản từ coordinator',
            onTap: () => run(() async {
              await artifacts.fetch(widget.localId);
              message = 'Đã tải và kiểm hồ sơ nguyên bản từ coordinator.';
            }),
          ),
        if (local['archive'] != null)
          MoreMenuEntry(
            icon: Icons.download_outlined,
            title: 'Tải ZIP đã lưu trên thiết bị',
            onTap: download,
          ),
        MoreMenuEntry(
          icon: Icons.content_copy,
          title: 'Tạo đề xuất mới từ nội dung này',
          subtitle: 'Không sửa bản đã ký',
          onTap: () => reviseDraft(role),
        ),
      ],
    );
  }

  Widget _sectionTitle(String text, {String? trailing}) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xl, bottom: AppSpacing.sm),
      child: Row(
        children: [
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.titleLarge),
          ),
          if (trailing != null)
            Text(
              trailing,
              style: TextStyle(fontSize: 13, color: palette.muted),
            ),
        ],
      ),
    );
  }

  Widget _refreshButton() => Align(
    alignment: Alignment.centerLeft,
    child: OutlinedButton(
      onPressed: busy ? null : refresh,
      child: const Text('Làm mới trạng thái'),
    ),
  );

  Widget _muted(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 13,
        height: 1.45,
        color: AppPalette.of(context).body,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (!widget.service.vault.unlocked) {
      return Scaffold(
        appBar: AppBar(),
        body: VaultLockedView(
          onUnlock: () async {
            if (await widget.unlock()) {
              loadBank();
              loadIdentityBac();
              if (mounted) await refresh();
            }
          },
        ),
      );
    }
    final current = session, local = record;
    final role = PartyRole.values.byName(local['role'] as String);
    final creator = WorkflowRules.creator(current.draft);
    final payerProposal = WorkflowRules.isPayerProposal(current.draft);
    final approved = current.events.any(
      (e) => (e['body'] as Map)['action'] == 'approve',
    );
    final payment = payerProposal && !approved
        ? null
        : PaymentDetails.fromDraft(current.draft);
    final overview = overviewOf(local, current);
    final compact = compactTimeline(
      timelineOf(current, finalized: local['finalized'] == true),
    );
    final synced = DateTime.tryParse(local['lastSyncedAt']?.toString() ?? '');
    final palette = AppPalette.of(context);
    final otherSignature = role == PartyRole.partyA
        ? current.partyB
        : current.partyA;
    final mySignature = role == PartyRole.partyA
        ? current.partyA
        : current.partyB;
    final responseNote = current.response?['note']?.toString().trim() ?? '';
    final responseAction = current.response?['action'];
    final otherLabel = role.other.businessLabel(current.draft.templateId);
    final disputeWait = WorkflowRules.remainingDisputeCooldown(
      current,
      transferReportedAt: DateTime.tryParse(
        local['transferReportedAt']?.toString() ?? '',
      ),
    );
    final abandonWait = WorkflowRules.remainingAbandonCooldown(
      current,
      actor: role,
      bothSignedAt: DateTime.tryParse(local['bothSignedAt']?.toString() ?? ''),
    );
    final abandonLabel = switch (current.state) {
      AgreementState.draft => 'Rút / hủy đề xuất này',
      AgreementState.bothSigned when role == PartyRole.partyA =>
        abandonWait > Duration.zero
            ? 'Hủy do B chưa chuyển (sau ${abandonWait.inMinutes + 1} phút)'
            : 'Hủy vì B chưa chuyển tiền',
      AgreementState.bothSigned => 'Hủy & không chuyển tiền',
      _ => 'Hủy thỏa thuận (bên kia chưa ký)',
    };

    final stage = switch (current.state) {
      _ when local['version'] == 0 => _Stage.resume,
      AgreementState.cancelled || AgreementState.abandoned => _Stage.cancelled,
      AgreementState.cancelRequested
          when allows(WorkflowAction.acceptCancel) ||
              allows(WorkflowAction.rejectCancel) =>
        _Stage.cancelIncoming,
      AgreementState.cancelRequested => _Stage.cancelOutgoing,
      AgreementState.changesRequested => _Stage.changes,
      AgreementState.declined => _Stage.declined,
      AgreementState.draft
          when role == PartyRole.partyA && allows(WorkflowAction.approve) =>
        _Stage.approve,
      _ when allows(WorkflowAction.sign) => _Stage.sign,
      _ when allows(WorkflowAction.reportTransfer) => _Stage.pay,
      _ when allows(WorkflowAction.confirmReceived) => _Stage.confirm,
      AgreementState.paymentDisputed when role == PartyRole.partyB =>
        _Stage.disputed,
      AgreementState.awaitingReceipt when role == PartyRole.partyB =>
        _Stage.transferred,
      _ when overview.bucket == RecordBucket.done => _Stage.done,
      _
          when local['isOwner'] == true &&
              otherSignature == null &&
              !(payerProposal && approved) =>
        _Stage.invite,
      _ => _Stage.waiting,
    };

    final (eyebrow, eyebrowColor) = switch (overview.bucket) {
      _ when overview.disputed => (
        'ĐANG TRANH CHẤP THANH TOÁN',
        palette.alertText,
      ),
      _ when stage == _Stage.cancelled => ('ĐÃ HỦY', palette.muted),
      _ when stage == _Stage.invite => ('', palette.muted),
      _ when payerProposal && stage == _Stage.approve => (
        'ĐỀ XUẤT TỪ ${PartyRole.partyB.label.toUpperCase()}',
        palette.alertText,
      ),
      RecordBucket.action => ('ĐẾN LƯỢT BẠN', palette.alertText),
      RecordBucket.done => ('ĐÃ XONG', palette.signalText),
      _ => ('ĐANG CHỜ BÊN KIA', palette.muted),
    };
    final headline = switch (stage) {
      _Stage.invite =>
        mySignature != null ? 'Bạn đã ký xong' : 'Mời $otherLabel tham gia',
      _Stage.cancelled when current.state == AgreementState.abandoned =>
        'Thỏa thuận đã được hủy',
      _Stage.cancelled => 'Hai bên đã đồng thuận hủy',
      _Stage.cancelIncoming =>
        '${_nameOf(otherSignature) ?? WorkflowRules.cancelRequester(current)?.label ?? 'Bên kia'} đề nghị hủy thỏa thuận',
      _Stage.cancelOutgoing => 'Chờ ${otherLabel.toLowerCase()} đồng ý hủy',
      _Stage.changes when role == creator =>
        '${_nameOf(otherSignature) ?? role.other.label} đề nghị chỉnh sửa',
      _Stage.pay when responseAction == 'reportIssue' =>
        '${role.other.businessLabel(current.draft.templateId)} chưa thấy đủ tiền',
      _ => overview.headline,
    };
    final lead = switch (stage) {
      _Stage.invite =>
        'Gửi link mời cho ${otherLabel.toLowerCase()} qua Zalo, tin nhắn… Hoặc cho họ xem QR này.',
      _ => overview.detail,
    };

    // Pinned footer per stage.
    final PinnedActions? footer = switch (stage) {
      _Stage.resume => PinnedActions(
        label: 'Khôi phục yêu cầu tạo phiên',
        onPressed: busy
            ? null
            : () => run(() async {
                await widget.service.resumeCreation(widget.localId);
              }),
      ),
      _Stage.invite => PinnedActions(
        label: 'Sao chép link mời',
        icon: Icons.link,
        onPressed: busy ? null : copyInvite,
        secondaryLabel: 'Để sau',
        onSecondary: () => Navigator.maybePop(context),
      ),
      _Stage.approve => PinnedActions(
        label: payerProposal
            ? 'Duyệt & khóa bản cuối'
            : 'A duyệt và khóa đề xuất',
        onPressed:
            allows(WorkflowAction.approve) &&
                reviewed &&
                (!payerProposal || (consent && recipientPreview != null))
            ? () => confirmAndAct(WorkflowAction.approve)
            : null,
        secondaryLabel: payerProposal && allows(WorkflowAction.decline)
            ? 'Từ chối đề xuất'
            : null,
        onSecondary: busy
            ? null
            : () => noteSheet(
                WorkflowAction.decline,
                title: 'Từ chối đề xuất?',
                description: 'Đề xuất sẽ đóng lại và không thể ký tiếp. Bên B có thể tạo đề xuất khác.',
                fieldLabel: 'Lý do (không bắt buộc)',
                confirmLabel: 'Từ chối đề xuất',
                required: false,
                style: CtaStyle.alert,
              ),
      ),
      _Stage.sign => PinnedActions(
        label: readToEnd ? 'Ký hợp đồng' : 'Đọc toàn văn hợp đồng',
        icon: readToEnd ? Icons.nfc : Icons.menu_book_outlined,
        onPressed: busy
            ? null
            : (readToEnd ? () => signSheet(role) : openReader),
      ),
      _Stage.pay => PinnedActions(
        label: responseAction == 'reportIssue'
            ? 'Gửi lại thông tin chuyển khoản'
            : 'Tôi đã chuyển khoản',
        onPressed: busy
            ? null
            : payerProposal
            ? transferSheet
            : () => confirmAndAct(WorkflowAction.reportTransfer),
      ),
      _Stage.confirm => PinnedActions(
        label: 'Xác nhận đã nhận tiền',
        onPressed: busy ? null : receivedSheet,
        secondaryLabel:
            payerProposal &&
                allows(WorkflowAction.reportIssue) &&
                responseAction != 'reportIssue'
            ? 'Chưa thấy tiền / có sai lệch'
            : null,
        onSecondary: busy
            ? null
            : () => noteSheet(
                WorkflowAction.reportIssue,
                title: 'Báo chưa thấy tiền?',
                description:
                    '${role.other.businessLabel(current.draft.templateId)} sẽ nhận phản hồi để kiểm tra lại ngân hàng và gửi lại thông tin.',
                fieldLabel:
                    'Phản hồi cho ${role.other.businessLabel(current.draft.templateId).toLowerCase()}',
                confirmLabel: 'Gửi phản hồi',
                style: CtaStyle.ink,
              ),
      ),
      _Stage.transferred when allows(WorkflowAction.escalateUnconfirmed) =>
        PinnedActions(
          label: disputeWait > Duration.zero
              ? 'Mở đối soát sau ${disputeWait.inMinutes + 1} phút'
              : 'Báo A chưa xác nhận & khóa bằng chứng',
          style: CtaStyle.alert,
          onPressed: busy || disputeWait > Duration.zero ? null : escalateSheet,
        ),
      _Stage.disputed => PinnedActions(
        label: 'Xuất gói bằng chứng (ZIP)',
        icon: Icons.inventory_2_outlined,
        onPressed: busy ? null : exportEvidence,
      ),
      _Stage.cancelIncoming => PinnedActions(
        label: 'Đồng ý hủy',
        style: CtaStyle.alert,
        onPressed: busy || !allows(WorkflowAction.acceptCancel)
            ? null
            : () => confirmAndAct(WorkflowAction.acceptCancel),
        secondaryLabel: allows(WorkflowAction.rejectCancel)
            ? 'Từ chối hủy · Tiếp tục hợp đồng'
            : null,
        onSecondary: busy
            ? null
            : () => confirmAndAct(WorkflowAction.rejectCancel),
      ),
      _Stage.cancelled when local['archive'] != null => PinnedActions(
        label: 'Xuất hồ sơ (ZIP)',
        style: CtaStyle.ink,
        onPressed: busy ? null : download,
      ),
      _Stage.changes when role == creator => PinnedActions(
        label: 'Tạo bản chỉnh sửa',
        onPressed: busy ? null : () => reviseDraft(role),
      ),
      _Stage.done
          when current.state == AgreementState.paymentConfirmed &&
              role == PartyRole.partyA &&
              local['finalized'] != true =>
        PinnedActions(
          label: payerProposal
              ? 'A lưu và công bố xác nhận nhận tiền'
              : 'A tạo và lưu PDF/ZIP nguyên bản',
          onPressed: busy
              ? null
              : () => run(() async {
                  await artifacts.finalize(widget.localId);
                  message = 'Đã lưu nguyên bản ZIP và công bố cho đối tác. SCT/proof kiểm riêng.';
                }),
        ),
      _Stage.done when local['archive'] != null => PinnedActions(
        label: 'Tải ZIP đã lưu trên thiết bị',
        icon: Icons.download_outlined,
        onPressed: busy ? null : download,
        secondaryLabel: widget.config.notaryEnabled || widget.config.hasRegistry
            ? 'Kiểm tra Notary & Blockchain'
            : null,
        onSecondary: busy
            ? null
            : () => run(() async {
                final synced = await artifacts.syncProofAndCheckChain(
                  widget.localId,
                );
                message = synced.detail;
              }),
      ),
      _Stage.done when local['finalized'] == true => PinnedActions(
        label: 'Lấy ZIP nguyên bản từ coordinator',
        onPressed: busy
            ? null
            : () => run(() async {
                await artifacts.fetch(widget.localId);
                message = 'Đã tải và kiểm hồ sơ nguyên bản từ coordinator.';
              }),
      ),
      _ => null,
    };

    final panel = <Widget>[
      ...switch (stage) {
        _Stage.invite => [
          _InviteCard(
            url: _inviteUrl,
            code: agreementCode(current.draft.id),
            onCopy: busy ? null : copyInvite,
          ),
        ],
        _Stage.approve => [
          InfoTable(rows: _termRows(current)),
          if (payerProposal) ...[
            const SizedBox(height: AppSpacing.md),
            _muted(
              'Nếu đồng ý, bạn xác minh danh tính, nhập tài khoản nhận tiền rồi ký trước.',
            ),
            if (allows(WorkflowAction.requestChanges))
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                  onPressed: busy
                      ? null
                      : () => noteSheet(
                          WorkflowAction.requestChanges,
                          title: 'Đề nghị Bên B sửa',
                          description: 'Đề xuất hiện tại sẽ đóng lại. Bên B tạo bản chỉnh sửa từ nội dung cũ.',
                          fieldLabel: 'Bạn muốn sửa gì?',
                          confirmLabel: 'Gửi đề nghị sửa',
                          style: CtaStyle.ink,
                        ),
                  child: const Text('Đề nghị B sửa'),
                ),
              ),
          ],
          _sectionTitle('Tài khoản nhận tiền của bạn'),
          _muted(
            'Kiểm tra/sửa tài khoản nhận trước khi duyệt. Đây không phải xác nhận quyền sở hữu tài khoản từ ngân hàng.',
          ),
          if (payerProposal) ...[
            IdentityVerifyCard(
              title: 'Xác minh danh tính Bên A',
              identityService: identity,
              isMock: identity.isMock,
              consent: consent,
              onConsentChanged: (v) => setState(() => consent = v),
              busy: busy,
              onVerify: readRecipient,
              actionLabel: 'Quét CCCD / Hộ chiếu → chip NFC Bên A',
            ),
            if (recipientPreview != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: StatusMessage(
                  'Đã xác minh: ${recipientPreview!.displayName} · ${recipientPreview!.documentNumberMasked}',
                  tone: AppTone.success,
                ),
              ),
          ],
          ..._recipientFields(payerProposal),
          CheckboxListTile(
            value: reviewed,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            onChanged: busy
                ? null
                : (v) => setState(() => reviewed = v ?? false),
            title: const Text(
              'Tôi là A, đã xem điều khoản và kiểm tra thông tin nhận tiền.',
            ),
          ),
        ],
        _Stage.sign => [
          if (role != creator)
            InfoNote(
              '${_nameOf(otherSignature) ?? role.other.label} mời bạn ký với vai trò ${role.businessLabel(current.draft.templateId)} (${role.label}).',
            ),
          if (payerProposal && role == PartyRole.partyB)
            const InfoNote(
              'A đã ký. Kiểm tra danh tính A, ngân hàng, số tài khoản và tên nhận. Điều khoản bạn đề xuất được giữ nguyên.',
              icon: Icons.verified_user_outlined,
            ),
          const SizedBox(height: AppSpacing.md),
          InfoTable(rows: _termRows(current)),
          if (payment != null) ...[
            _sectionTitle('Tài khoản nhận tiền'),
            InfoTable(rows: _paymentRows(payment)),
          ],
          _sectionTitle(
            'Nội dung hợp đồng',
            trailing:
                '${RegExp(r'^(Điều|ĐIỀU) \d+', multiLine: true).allMatches(current.draft.terms).length} điều',
          ),
          _TermsPreview(text: current.draft.terms, onOpen: openReader),
          const SizedBox(height: AppSpacing.md),
          if (readToEnd)
            const StatusMessage(
              'Đã đọc hết toàn văn. Bấm “Ký hợp đồng” để xác nhận.',
              tone: AppTone.success,
            ),
          if (role != creator)
            TrustNotice(
              tone: AppTone.warning,
              title: 'Đối chiếu giấy tờ của bên kia',
              message:
                  'Thông tin của ${role.other.label} trong hợp đồng do ${role.other.label} tự khai, ứng dụng không xác minh. Nên đối chiếu với giấy tờ tùy thân trước khi ký.',
            ),
        ],
        _Stage.pay => [
          if (responseAction == 'reportIssue') ...[
            NoteCard(
              label:
                  'Phản hồi của ${role.other.businessLabel(current.draft.templateId).toLowerCase()}',
              text: responseNote,
            ),
            _muted(
              'Kiểm tra lại app ngân hàng. Nếu đã chuyển đủ, gửi lại mã giao dịch hoặc chứng từ.',
            ),
          ] else if (payerProposal)
            _muted(
              'Chuyển khoản ngoài CivilTrust rồi quay lại báo chuyển. Mở QR không đồng nghĩa thanh toán thành công.',
            ),
          PaymentQrCard(draft: current.draft),
        ],
        _Stage.transferred || _Stage.disputed => [
          InfoTable(rows: _transferRows(current)),
          if (stage == _Stage.disputed && responseNote.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            NoteCard(label: 'Ghi chú đối soát bạn đã khóa', text: responseNote),
          ],
          _muted(
            stage == _Stage.disputed
                ? 'Không bên nào hủy được hợp đồng nữa. Gói bằng chứng có đủ 2 chữ ký, danh tính và mã giao dịch; nếu A xác nhận muộn, hợp đồng vẫn hoàn tất.'
                : 'Bạn sẽ nhận thông báo khi ${otherLabel.toLowerCase()} xác nhận. Ứng dụng tự kiểm tra khoảng mỗi 45 giây khi đang mở.',
          ),
          _refreshButton(),
          if (stage == _Stage.transferred &&
              allows(WorkflowAction.escalateUnconfirmed)) ...[
            const SizedBox(height: AppSpacing.lg),
            TrustNotice(
              title: 'Đã chuyển mà Bên A chưa xác nhận?',
              message: disputeWait > Duration.zero
                  ? 'Cho Bên A ${disputeWait.inMinutes + 1} phút nữa để kiểm tra ngân hàng. Sau đó bạn có thể khóa bằng chứng đối soát bằng mã giao dịch.'
                  : 'Ghi lại mã giao dịch ngân hàng để khóa bằng chứng đối soát. Sau đó không bên nào hủy được hợp đồng; bạn xuất được gói PDF/ZIP có đủ 2 chữ ký và danh tính.',
            ),
          ],
        ],
        _Stage.confirm => [
          if (overview.disputed && responseNote.isNotEmpty) ...[
            NoteCard(
              label:
                  'Ghi chú đối soát của ${role.other.businessLabel(current.draft.templateId).toLowerCase()}',
              text: responseNote,
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          InfoTable(rows: _transferRows(current)),
          _transferAttachment(current),
          _muted(
            'Mở app ngân hàng và tự kiểm tra tiền thực nhận. Ảnh chứng từ do bên chuyển cung cấp, chưa được ngân hàng kiểm chứng.',
          ),
        ],
        _Stage.cancelIncoming => [
          NoteCard(label: 'Lý do', text: responseNote),
          const SizedBox(height: AppSpacing.md),
          const InfoNote(
            'Đồng ý: hợp đồng bị hủy với sự đồng thuận của hai bên. Từ chối: hợp đồng tiếp tục như cũ.',
          ),
        ],
        _Stage.cancelOutgoing => [
          NoteCard(label: 'Lý do bạn gửi', text: responseNote),
          _muted('Trong lúc chờ, không bên nào ký hay chuyển tiền được.'),
          _refreshButton(),
        ],
        _Stage.cancelled => [
          InfoTable(
            rows: [
              info(
                current.state == AgreementState.abandoned
                    ? 'Hủy bởi'
                    : 'Đề nghị bởi',
                (current.state == AgreementState.abandoned
                            ? PartyRole.values
                                  .where(
                                    (r) => r.name == current.response?['by'],
                                  )
                                  .firstOrNull
                            : WorkflowRules.cancelRequester(current))
                        ?.label ??
                    '—',
              ),
              info('Mã hợp đồng', agreementCode(current.draft.id), mono: true),
              if (responseNote.isNotEmpty) info('Lý do', responseNote),
            ],
          ),
          _muted('Hồ sơ hủy vẫn có chữ ký hai bên và kiểm tra lại được.'),
        ],
        _Stage.changes || _Stage.declined => [
          NoteCard(
            label: role == creator
                ? 'Phản hồi của ${role.other.label}'
                : 'Phản hồi bạn đã gửi',
            text: responseNote,
          ),
          const SizedBox(height: AppSpacing.md),
          if (stage == _Stage.changes && role == creator)
            InfoNote(
              'Bản chỉnh sửa (lần ${(int.tryParse(current.draft.fields['revision'] ?? '1') ?? 1) + 1}) sẽ thay thế đề xuất cũ. Các thông tin khác được giữ nguyên để bạn sửa nhanh.',
            )
          else
            _muted(
              stage == _Stage.declined
                  ? 'Đề xuất đã đóng. Có thể tạo đề xuất mới từ nội dung này trong menu “…”.'
                  : 'Đang chờ bên kia tạo bản chỉnh sửa.',
            ),
        ],
        _Stage.done => [
          InfoTable(
            rows: [
              ..._termRows(current),
              info('Mã hợp đồng', agreementCode(current.draft.id), mono: true),
            ],
          ),
          if (local['archive'] != null)
            _muted(
              (local['archive'] as Map)['note']?.toString() ??
                  'Có ZIP lưu cục bộ.',
            ),
          if (local['finalized'] == true &&
              {
                'loan-v1',
                'deposit-v1',
                'lease-v1',
              }.contains(current.draft.templateId))
            LinkTile(
              icon: Icons.task_alt_outlined,
              title: 'Tạo biên bản tất toán / hoàn trả',
              subtitle: 'Khi đã trả lại tiền cọc hoặc khoản vay',
              onTap: busy
                  ? null
                  : () => widget.copyDraft({
                      'localId': 'draft:${createIdentityNonce()}',
                      'kind': 'form',
                      'creatorRole': role.other.name,
                      'templateId': 'settlement-v1',
                      'fields': {
                        'referenceCode': agreementCode(current.draft.id),
                        'settlementReason':
                            current.draft.templateId == 'loan-v1'
                            ? 'Hoàn trả khoản vay theo hợp đồng ${agreementCode(current.draft.id)}'
                            : 'Hoàn trả / tất toán tiền cọc theo hợp đồng ${agreementCode(current.draft.id)}',
                        'settlementAmount': current.draft.amountVnd.toString(),
                      },
                      'revision': 1,
                      'supersedesAgreementId': current.draft.id,
                    }),
            ),
        ],
        _Stage.waiting || _Stage.resume => [
          if (payment != null) ...[
            InfoTable(rows: _termRows(current)),
            const SizedBox(height: AppSpacing.md),
          ],
          _refreshButton(),
        ],
      },
    ];

    final fullName = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(current.draft.title),
        actions: [
          IconButton(
            tooltip: 'Làm mới trạng thái',
            onPressed: busy ? null : refresh,
            icon: const Icon(Icons.refresh),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: SquareIconButton(
              tooltip: 'Thêm thao tác',
              onPressed: showMore,
              child: const Icon(Icons.more_horiz, size: 22),
            ),
          ),
        ],
      ),
      bottomNavigationBar: footer,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              if (stage == _Stage.done || stage == _Stage.invite) ...[
                const ResultBadge(icon: Icons.check),
                const SizedBox(height: AppSpacing.lg),
              ],
              if (stage == _Stage.cancelled) ...[
                const ResultBadge(icon: Icons.block, positive: false),
                const SizedBox(height: AppSpacing.lg),
              ],
              if (eyebrow.isNotEmpty) ...[
                Text(
                  eyebrow,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.2,
                    color: eyebrowColor,
                  ),
                ),
                const SizedBox(height: 6),
              ],
              Text(headline, style: fullName.headlineMedium),
              if (lead != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  lead,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.45,
                    color: palette.body,
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.xl),
              if (stage != _Stage.cancelled) ...[
                StepDots(
                  labels: compact.labels,
                  current: compact.current,
                  alert: overview.disputed,
                ),
                const SizedBox(height: AppSpacing.xl),
              ],
              if (busy) const LinearProgressIndicator(),
              if (message.isNotEmpty) flowMessage(message, messageTone),
              if (local['pending'] != null)
                const Padding(
                  padding: EdgeInsets.only(bottom: AppSpacing.md),
                  child: TrustNotice(
                    title: 'Có thao tác chưa xác nhận trên mạng',
                    message: 'Làm mới trước khi tiếp tục, không tự ký lại.',
                  ),
                ),
              if (local['readOnly'] == true)
                const Padding(
                  padding: EdgeInsets.only(bottom: AppSpacing.md),
                  child: TrustNotice(
                    title: 'Thiết bị này chỉ xem được',
                    message: 'Thiết bị thiếu khóa hành động gốc. Có thể xem/tải; cần nhập gói khôi phục từ thiết bị đã thao tác để tiếp tục.',
                  ),
                ),
              if (local['endpoint'] != widget.config.coordinatorBaseUrl)
                LinkTile(
                  icon: Icons.dns_outlined,
                  title: 'Khôi phục sau khi nhóm đổi URL coordinator',
                  subtitle: 'Hồ sơ thuộc máy chủ cũ',
                  onTap: busy ? null : migrateEndpoint,
                ),
              ...panel,
              if (stage != _Stage.sign) ...[
                const SizedBox(height: AppSpacing.lg),
                Divider(color: palette.divider, height: 1),
                LinkTile(
                  icon: Icons.description_outlined,
                  title: 'Đọc toàn văn hợp đồng',
                  subtitle:
                      'Revision ${current.draft.fields['revision'] ?? '1'} · ${agreementCode(current.draft.id)}',
                  onTap: openReader,
                ),
              ],
              if (stage != _Stage.cancelled &&
                  stage != _Stage.cancelIncoming &&
                  stage != _Stage.cancelOutgoing &&
                  allows(WorkflowAction.requestCancel))
                LinkTile(
                  icon: Icons.cancel_outlined,
                  title: 'Đề nghị hủy thỏa thuận',
                  subtitle: 'Chỉ trước khi thanh toán, cần bên kia đồng ý',
                  onTap: busy ? null : requestCancelSheet,
                ),
              if (stage != _Stage.cancelled && allows(WorkflowAction.abandon))
                LinkTile(
                  icon: Icons.delete_sweep_outlined,
                  title: abandonLabel,
                  subtitle: 'Đóng ngay, chưa có chuyển khoản nào được ghi nhận',
                  onTap: busy || abandonWait > Duration.zero
                      ? null
                      : () {
                          feedback.clear();
                          confirmAndAct(WorkflowAction.abandon);
                        },
                ),
              Theme(
                data: Theme.of(context)
                    .copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 12),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: palette.fill,
                      borderRadius: AppRadius.medium,
                    ),
                    child: Icon(Icons.code, size: 20, color: palette.ink),
                  ),
                  title: const Text(
                    'Thông tin kỹ thuật',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    'Dành cho người cần kiểm tra sâu',
                    style: TextStyle(fontSize: 13, color: palette.muted),
                  ),
                  children: [
                    for (final line in [
                      '${role.label} · ${role.businessLabel(current.draft.templateId)} · ${local['isOwner'] == true ? 'Người tạo' : 'Người được mời'}',
                      'Chữ ký A: ${current.partyA == null ? 'chưa có' : 'có, đã kiểm kỹ thuật'} · B: ${current.partyB == null ? 'chưa có' : 'có, đã kiểm kỹ thuật'}',
                      'Trạng thái: ${current.state.name} · revision ${current.draft.fields['revision'] ?? '1'}',
                      'Cập nhật lúc: ${synced == null ? 'chưa đồng bộ' : DisplayFormatters.dateTime(synced)}',
                      if (payment != null) payment.copyText,
                      if (payerProposal &&
                          current.draft.fields['partyAIdentitySummary'] != null)
                        'A bổ sung: ${current.draft.fields['partyAIdentitySummary']}',
                      if (!payerProposal && creator == PartyRole.partyB) 'Hồ sơ B tạo ở phiên bản cũ: giữ nguyên quy tắc B ký trước, A ký sau.',
                      'Chữ ký demo không xác thực CCCD/chủ thẻ. VietQR không chứng minh tiền đã đến. ZIP/SCT và on-chain là các lớp kiểm chứng riêng.',
                    ])
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: SelectableText(
                          line,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.45,
                            color: palette.body,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _Stage {
  resume,
  invite,
  approve,
  sign,
  pay,
  transferred,
  disputed,
  confirm,
  cancelIncoming,
  cancelOutgoing,
  cancelled,
  changes,
  declined,
  done,
  waiting,
}

/// S08 · QR + code chip for the invite link.
class _InviteCard extends StatelessWidget {
  const _InviteCard({
    required this.url,
    required this.code,
    required this.onCopy,
  });
  final String url;
  final String code;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: AppRadius.card,
        border: Border.all(color: palette.line),
      ),
      child: Column(
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.all(8),
            child: QrImageView(
              data: url,
              size: 180,
              semanticsLabel: 'Mã QR chứa link mời ký',
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Material(
            color: palette.fill,
            borderRadius: AppRadius.medium,
            child: InkWell(
              borderRadius: AppRadius.medium,
              onTap: onCopy,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      code,
                      style: TextStyle(
                        fontFamily: AppFonts.mono,
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                        color: palette.ink,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(Icons.copy, size: 16, color: palette.muted),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            'Mã QR là quyền mở hợp đồng. Chỉ cho đúng bên kia quét trực tiếp; không gửi lên nhóm chat công khai.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, height: 1.4, color: palette.muted),
          ),
        ],
      ),
    );
  }
}

/// S10 · grey preview box of the first clauses; tap opens the reader.
class _TermsPreview extends StatelessWidget {
  const _TermsPreview({required this.text, required this.onOpen});
  final String text;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return InkWell(
      borderRadius: AppRadius.large,
      onTap: onOpen,
      child: Container(
        width: double.infinity,
        height: 180,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
        decoration: BoxDecoration(
          color: palette.fill,
          borderRadius: AppRadius.large,
        ),
        child: ShaderMask(
          shaderCallback: (rect) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.black, Colors.black, Colors.transparent],
            stops: [0, 0.7, 1],
          ).createShader(rect),
          blendMode: BlendMode.dstIn,
          child: Text(
            text,
            overflow: TextOverflow.fade,
            style: TextStyle(fontSize: 14, height: 1.55, color: palette.body),
          ),
        ),
      ),
    );
  }
}
