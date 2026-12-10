import '../agreements/agreement_validator.dart';
import '../artifacts/protected_bundle.dart';
import '../../ui/form_fields.dart';

import 'package:file_saver/file_saver.dart';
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
import '../identity/identity_service.dart';
import '../payment/payment_details.dart';
import '../payment/payment_qr_card.dart';
import '../sessions/invite_url.dart';
import 'workflow_rules.dart';
import 'workspace_overview.dart';
import '../identity/identity_verify_card.dart';
import 'contract_reader_page.dart';
import '../../ui/app_theme.dart';
import '../../ui/notifier.dart';
import '../../ui/components.dart';

import 'package:qr_flutter/qr_flutter.dart';

import 'workspace_artifacts.dart';
import 'workspace_service.dart';
import 'payer_proposal.dart';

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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) refresh();
    });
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

  Future<void> act(WorkflowAction action) => run(() async {
    final before = record['version'];
    final bankValues = {
      for (final e in bank.entries) e.key: e.value.text.trim(),
    };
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
      const SizedBox(height: 8),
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

  List<Widget> _attachmentPreview() {
    if (attachment == null) return const [];
    return [
      if (TransferEvidence.mime(attachment!).startsWith('image/'))
        Image.memory(
          attachment!,
          height: 180,
          errorBuilder: (_, error, stack) => const Text(
            'Ảnh không xem trước được; hãy bỏ tệp hoặc chọn ảnh khác.',
          ),
        )
      else
        const Text(
          'Đã chọn PDF. Hãy kiểm tra và che dữ liệu nhạy cảm trước khi gửi.',
        ),
      TextButton(
        onPressed: () => setState(() {
          attachment = null;
          attachmentReviewed = false;
        }),
        child: const Text('Bỏ chứng từ'),
      ),
      CheckboxListTile(
        value: attachmentReviewed,
        onChanged: (v) => setState(() => attachmentReviewed = v ?? false),
        title: const Text(
          'Tôi đã kiểm tra tệp và loại bỏ thông tin nhạy cảm không cần thiết. Tệp sẽ được chia sẻ mã hóa với A.',
        ),
      ),
    ];
  }

  Future<void> readRecipient() => run(() async {
    final value = await identity.identify(
      context: IdentityContext.create(
        ceremonyId: session.draft.fields['identityCeremonyId']!,
        role: 'partyA',
      ),
      consent: consent,
      profile: widget.service.identityProfileOf(record),
    );
    if (!mounted || !widget.service.vault.unlocked) return;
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
        : 'Đã đọc danh tính mock A. Nhập và kiểm tra tài khoản nhận tiền trước khi khóa bản cuối.';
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
  @override
  Widget build(BuildContext context) {
    if (!widget.service.vault.unlocked) {
      return Scaffold(
        appBar: AppBar(title: const Text('Kho đã khóa')),
        body: Center(
          child: FilledButton(
            onPressed: () async {
              if (await widget.unlock()) {
                loadBank();
                if (mounted) await refresh();
              }
            },
            child: const Text('Mở khóa để xem hợp đồng'),
          ),
        ),
      );
    }
    final current = session, local = record;
    final role = PartyRole.values.byName(local['role'] as String);
    final payerProposal = WorkflowRules.isPayerProposal(current.draft);
    final pendingRecipient =
        payerProposal &&
        !current.events.any((e) => (e['body'] as Map)['action'] == 'approve');
    final payment = pendingRecipient
        ? null
        : PaymentDetails.fromDraft(current.draft);
    return Scaffold(
      appBar: AppBar(title: const Text('Chi tiết hợp đồng')),
      body: ListView(
        padding: AppLayout.pagePadding,
        children: [
          FlowHeader(
            title: current.draft.title,
            subtitle:
                '${role.label} · ${role.businessLabel(current.draft.templateId)} · ${local['isOwner'] == true ? 'Người tạo' : 'Người được mời'}',
          ),
          Builder(
            builder: (context) {
              final overview = overviewOf(local, current);
              final tone = switch (overview.bucket) {
                RecordBucket.action => AppTone.warning,
                RecordBucket.done => AppTone.success,
                _ => AppTone.info,
              };
              final synced = DateTime.tryParse(
                local['lastSyncedAt']?.toString() ?? '',
              );
              return Container(
                padding: AppLayout.compactPadding,
                decoration: BoxDecoration(
                  color: tone.bg(context),
                  borderRadius: AppRadius.large,
                  border: Border.all(color: tone.bd(context)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        StatusChip(
                          agreementCode(current.draft.id),
                          tone: AppTone.info,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            DisplayFormatters.vnd(current.draft.amountVnd),
                            textAlign: TextAlign.end,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      overview.bucket == RecordBucket.action
                          ? 'Việc bạn cần làm'
                          : 'Trạng thái',
                      style: TextStyle(
                        fontSize: 13,
                        color: tone.foreground,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      overview.headline,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (overview.detail != null) Text(overview.detail!),
                    const SizedBox(height: 6),
                    Text(
                      'Cập nhật lúc: ${synced == null ? 'chưa đồng bộ' : DisplayFormatters.dateTime(synced)}. Bấm Làm mới để xem trạng thái mới nhất.',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.inkMuted,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: 'Tiến trình',
            icon: Icons.timeline,
            child: ProgressTimeline(
              entries: timelineOf(
                current,
                finalized: local['finalized'] == true,
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (!payerProposal &&
              WorkflowRules.creator(current.draft) == PartyRole.partyB)
            const TrustNotice(
              title: 'Hồ sơ B tạo ở phiên bản cũ',
              message: 'Phiên này giữ nguyên quy tắc B ký trước, A ký sau. Chỉ đề xuất B tạo mới áp dụng A ký trước; không tự đổi thứ tự của hồ sơ đang có.',
            ),
          if (busy) const LinearProgressIndicator(),
          if (message.isNotEmpty) StatusMessage(message, tone: messageTone),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: busy ? null : refresh,
                icon: const Icon(Icons.refresh),
                label: const Text('Làm mới trạng thái'),
              ),
              if (local['version'] == 0)
                FilledButton(
                  onPressed: busy
                      ? null
                      : () => run(() async {
                          await widget.service.resumeCreation(widget.localId);
                        }),
                  child: const Text('Khôi phục yêu cầu tạo phiên'),
                ),
              if (local['isOwner'] == true)
                OutlinedButton(
                  onPressed: busy
                      ? null
                      : () => run(() async {
                          final code = widget.service.invite(record);
                          final url =
                              {'http', 'https'}.contains(Uri.base.scheme)
                              ? buildInviteUrl(Uri.base, code)
                              : 'join=$code';
                          await Clipboard.setData(ClipboardData(text: url));
                          if (context.mounted) {
                            showAppToast(context, 'Đã sao chép link mời.');
                          }
                          message =
                              'Đã sao chép link mời riêng cho ${WorkflowRules.creator(current.draft).other.label}. Chỉ gửi qua kênh tin cậy.';
                        }),
                  child: const Text('Sao chép lời mời đối tác'),
                ),
              if (local['isOwner'] == true &&
                  {'http', 'https'}.contains(Uri.base.scheme))
                OutlinedButton.icon(
                  onPressed: busy
                      ? null
                      : () => showInviteQr(
                          buildInviteUrl(
                            Uri.base,
                            widget.service.invite(record),
                          ),
                        ),
                  icon: const Icon(Icons.qr_code_2),
                  label: const Text('Hiện QR lời mời'),
                ),
            ],
          ),
          if (local['pending'] != null)
            const Text(
              'Có thao tác chưa xác nhận trên mạng. Làm mới trước khi tiếp tục, không tự ký lại.',
            ),
          if (local['readOnly'] == true)
            const Text(
              'Thiết bị này thiếu khóa hành động gốc. Có thể xem/tải; cần nhập gói khôi phục từ thiết bị đã thao tác để tiếp tục.',
            ),
          const SizedBox(height: 16),
          SectionCard(
            title:
                'Nội dung và revision ${current.draft.fields['revision'] ?? '1'}',
            icon: Icons.description_outlined,
            child: SelectableText(current.draft.terms),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: 'Thông tin nhận tiền của A',
            icon: Icons.account_balance,
            child: Column(
              children: [
                SelectableText(
                  payment?.copyText ??
                      'Chờ A tự cung cấp tài khoản. B không cần nhập thay.',
                ),
                if (payerProposal &&
                    current.draft.fields['partyAIdentitySummary'] != null)
                  SelectableText(
                    'A bổ sung: ${current.draft.fields['partyAIdentitySummary']}',
                  ),
                if (current.state == AgreementState.draft &&
                    role == PartyRole.partyA) ...[
                  const Text(
                    'A kiểm tra/sửa tài khoản nhận trước khi duyệt. Đây không phải xác nhận quyền sở hữu tài khoản từ ngân hàng.',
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
                      actionLabel: 'Quét chip CCCD / Hộ chiếu Bên A',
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
                    onChanged: busy
                        ? null
                        : (v) => setState(() => reviewed = v ?? false),
                    title: const Text(
                      'Tôi là A, đã xem điều khoản và kiểm tra thông tin nhận tiền.',
                    ),
                  ),
                  FilledButton(
                    onPressed:
                        allows(WorkflowAction.approve) &&
                            reviewed &&
                            (!payerProposal ||
                                (consent && recipientPreview != null))
                        ? () => confirmAndAct(WorkflowAction.approve)
                        : null,
                    child: Text(
                      payerProposal
                          ? 'A xác nhận và khóa bản cuối'
                          : 'A duyệt và khóa đề xuất',
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (allows(WorkflowAction.sign)) ...[
            const SizedBox(height: 12),
            TrustNotice(
              tone: identity.isManual ? AppTone.info : AppTone.warning,
              title: identity.isManual
                  ? 'Ký bằng thông tin tự khai của bạn'
                  : 'Ký đúng vai trò bằng danh tính mock',
              message: identity.notice,
            ),
            if (role != WorkflowRules.creator(current.draft))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: TrustNotice(
                  tone: AppTone.warning,
                  title: 'Đối chiếu giấy tờ của bên kia',
                  message:
                      'Thông tin của ${role.other.label} trong hợp đồng do ${role.other.label} tự khai, ứng dụng không xác minh. Nên đối chiếu với giấy tờ tùy thân trước khi ký.',
                ),
              ),
            if (payerProposal && role == PartyRole.partyB)
              const Text(
                'A đã ký. Hãy kiểm tra danh tính A, ngân hàng, số tài khoản và tên nhận bên trên. Điều khoản B đề xuất được giữ nguyên; bạn ký trước khi mở VietQR.',
              ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: busy
                  ? null
                  : () async {
                      final read = await ContractReaderPage.open(
                        context,
                        title: current.draft.title,
                        text: current.draft.terms,
                        code: agreementCode(current.draft.id),
                      );
                      if (read && mounted) setState(() => readToEnd = true);
                    },
              icon: Icon(
                readToEnd ? Icons.check_circle : Icons.menu_book_outlined,
                color: readToEnd ? AppTone.success.foreground : null,
              ),
              label: Text(
                readToEnd
                    ? 'Đã đọc hết toàn văn'
                    : 'Bước 1: Đọc toàn văn hợp đồng',
              ),
            ),
            CheckboxListTile(
              value: reviewed,
              onChanged: readToEnd
                  ? (v) => setState(() => reviewed = v ?? false)
                  : null,
              title: const Text(
                'Tôi đã đọc nội dung, thông tin nhận tiền và đồng ý ký bản đã khóa.',
              ),
              subtitle: readToEnd
                  ? null
                  : const Text('Đọc hết toàn văn trước để mở ô này.'),
            ),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: consent,
              onChanged: busy ? null : (v) => setState(() => consent = v ?? false),
              title: Text(
                identity.isMock
                    ? 'Đồng ý quét danh tính mô phỏng để ký hợp đồng.'
                    : 'Đồng ý quét chip CCCD / Hộ chiếu (NFC) để ký hợp đồng.',
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            FilledButton.icon(
              onPressed: readToEnd && reviewed && consent && !busy
                  ? () => confirmAndAct(WorkflowAction.sign)
                  : null,
              icon: const Icon(Icons.nfc),
              label: Text('${role.label} quét chip & ký hợp đồng'),
            ),
          ],
          if (current.partyA != null && current.partyB != null) ...[
            const SizedBox(height: 12),
            PaymentQrCard(draft: current.draft),
          ],
          if (allows(WorkflowAction.reportTransfer) && !payerProposal)
            FilledButton(
              onPressed: () => confirmAndAct(WorkflowAction.reportTransfer),
              child: const Text('B báo đã chuyển tiền (tự khai)'),
            ),
          if (payerProposal && allows(WorkflowAction.reportTransfer)) ...[
            Text(
              current.response?['action'] == 'reportIssue'
                  ? 'Bên A báo chưa thấy tiền/có sai lệch (${current.response?['note'] ?? ''}). Bạn có thể kiểm tra lại ngân hàng và gửi lại thông tin chuyển khoản hoặc chứng từ.'
                  : 'Chuyển khoản ngoài CivilTrust rồi quay lại báo chuyển. Mở QR không đồng nghĩa thanh toán thành công. Chứng từ là tùy chọn, chưa được ngân hàng kiểm chứng.',
            ),
            TextField(
              controller: reference,
              maxLength: 200,
              decoration: const InputDecoration(
                labelText: 'Mã tham chiếu giao dịch (không bắt buộc)',
              ),
            ),
            OutlinedButton(
              onPressed: busy ? null : pickAttachment,
              child: const Text('Chọn chứng từ PNG/JPEG/PDF, tối đa 1 MiB'),
            ),
            ..._attachmentPreview(),
            CheckboxListTile(
              value: transferDeclared,
              onChanged: (v) => setState(() => transferDeclared = v ?? false),
              title: const Text(
                'Tôi là B, đã thực hiện chuyển khoản; không chỉ mở màn hình QR.',
              ),
            ),
            FilledButton(
              onPressed:
                  transferDeclared &&
                      (attachment == null || attachmentReviewed) &&
                      record['signedArtifactReady'] == true
                  ? () => confirmAndAct(WorkflowAction.reportTransfer)
                  : null,
              child: Text(
                current.response?['action'] == 'reportIssue'
                    ? 'B gửi lại thông báo chuyển khoản và lưu bằng chứng'
                    : 'B gửi thông báo chuyển khoản và lưu bằng chứng',
              ),
            ),
          ],
          if (allows(WorkflowAction.escalateUnconfirmed)) ...[
            const SizedBox(height: AppSpacing.sm),
            Builder(
              builder: (context) {
                final cooldown = WorkflowRules.remainingDisputeCooldown(
                  current,
                  transferReportedAt: DateTime.tryParse(
                    local['transferReportedAt']?.toString() ?? '',
                  ),
                );
                final waiting = cooldown > Duration.zero;
                final hasProof =
                    (attachment != null && attachmentReviewed) ||
                    current.transfer?['attachment'] != null;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!waiting) ...[
                      TextField(
                        controller: feedback,
                        maxLength: 500,
                        decoration: const InputDecoration(
                          labelText: 'Mã giao dịch / ghi chú đối soát',
                          hintText: 'VD: FT26345... hoặc lý do chưa thấy A xác nhận',
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      if (current.transfer?['attachment'] != null &&
                          attachment == null)
                        const Padding(
                          padding: EdgeInsets.only(bottom: AppSpacing.xs),
                          child: Text(
                            'Đã có chứng từ từ lúc báo chuyển (bạn có thể chọn tệp mới để thay thế).',
                          ),
                        ),
                      OutlinedButton.icon(
                        onPressed: busy ? null : pickAttachment,
                        icon: const Icon(Icons.upload_file),
                        label: Text(
                          current.transfer?['attachment'] != null
                              ? 'Thay chứng từ PNG/JPEG/PDF (tối đa 1 MiB)'
                              : 'Tải lên chứng từ chuyển khoản PNG/JPEG/PDF (bắt buộc)',
                        ),
                      ),
                      ..._attachmentPreview(),
                      const SizedBox(height: AppSpacing.xs),
                    ],
                    OutlinedButton.icon(
                      onPressed: busy || waiting || !hasProof
                          ? null
                          : () => confirmAndAct(
                              WorkflowAction.escalateUnconfirmed,
                            ),
                      icon: const Icon(Icons.report_problem_outlined),
                      label: Text(
                        waiting
                            ? 'Mở đối soát sau ${cooldown.inMinutes + 1} phút (chờ A xác nhận)'
                            : 'Báo A chưa xác nhận & khóa bằng chứng',
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
          if (payerProposal && current.transfer != null) ...[
            Text(
              'B tự báo chuyển: ${current.transfer!['reference']} · ${current.transfer!['reportedAt']}',
            ),
            Text(
              current.transfer!['attachment'] == null
                  ? 'Không có chứng từ đính kèm. Chờ A kiểm tra ngân hàng.'
                  : 'Có chứng từ do B cung cấp; chưa được ngân hàng kiểm chứng.',
            ),
            if (current.transfer!['attachment'] is Map &&
                ((current.transfer!['attachment'] as Map)['mime'] as String)
                    .startsWith('image/'))
              Image.memory(
                Uint8List.fromList(
                  base64UrlDecodeNoPadding(
                    (current.transfer!['attachment'] as Map)['bytes'] as String,
                  ),
                ),
                height: 180,
                errorBuilder: (_, error, stack) =>
                    const Text('Không xem trước được ảnh chứng từ.'),
              ),
            if (current.transfer!['attachment'] is Map)
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () => run(() async {
                        final data = current.transfer!['attachment'] as Map;
                        await FileSaver.instance.saveFile(
                          name: 'civiltrust-transfer',
                          bytes: Uint8List.fromList(
                            base64UrlDecodeNoPadding(data['bytes'] as String),
                          ),
                          fileExtension: data['mime'] == 'application/pdf'
                              ? 'pdf'
                              : data['mime'] == 'image/png'
                              ? 'png'
                              : 'jpg',
                          mimeType: data['mime'] == 'application/pdf'
                              ? MimeType.pdf
                              : data['mime'] == 'image/png'
                              ? MimeType.png
                              : MimeType.jpeg,
                        );
                      }),
                child: const Text('Tải chứng từ B cung cấp'),
              ),
          ],
          if (allows(WorkflowAction.confirmReceived)) ...[
            CheckboxListTile(
              value: received,
              onChanged: (v) => setState(() => received = v ?? false),
              title: const Text(
                'Tôi là A, đã tự kiểm tra tiền thực nhận trong app ngân hàng.',
              ),
            ),
            TextField(
              controller: reference,
              decoration: const InputDecoration(
                labelText: 'Ghi chú xác nhận (không chứa dữ liệu nhạy cảm)',
              ),
            ),
            FilledButton(
              onPressed: received
                  ? () => confirmAndAct(WorkflowAction.confirmReceived)
                  : null,
              child: const Text('A xác nhận đã nhận tiền'),
            ),
          ],
          if (payerProposal &&
              role == PartyRole.partyA &&
              (allows(WorkflowAction.decline) ||
                  allows(WorkflowAction.reportIssue))) ...[
            TextField(
              controller: feedback,
              maxLength: 500,
              decoration: const InputDecoration(
                labelText: 'Phản hồi cho B (không ghi dữ liệu nhạy cảm)',
              ),
            ),
            if (allows(WorkflowAction.requestChanges))
              OutlinedButton(
                onPressed: () => confirmAndAct(WorkflowAction.requestChanges),
                child: const Text('Đề nghị B tạo bản chỉnh sửa'),
              ),
            if (allows(WorkflowAction.decline))
              OutlinedButton(
                onPressed: () => confirmAndAct(WorkflowAction.decline),
                child: const Text('Từ chối đề xuất này'),
              ),
            if (allows(WorkflowAction.reportIssue) &&
                current.response?['action'] != 'reportIssue')
              OutlinedButton(
                onPressed: () => confirmAndAct(WorkflowAction.reportIssue),
                child: const Text(
                  'Chưa thấy tiền / có sai lệch — chưa xác nhận nhận đủ',
                ),
              ),
          ],
          if (allows(WorkflowAction.requestCancel) ||
              allows(WorkflowAction.acceptCancel) ||
              allows(WorkflowAction.rejectCancel) ||
              allows(WorkflowAction.abandon)) ...[
            const SizedBox(height: AppSpacing.md),
            SectionCard(
              title: current.state == AgreementState.cancelRequested
                  ? 'Đề nghị hủy thỏa thuận'
                  : 'Hủy thỏa thuận trước thanh toán',
              icon: Icons.cancel_outlined,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (allows(WorkflowAction.requestCancel)) ...[
                    TextField(
                      controller: feedback,
                      maxLength: 500,
                      decoration: const InputDecoration(
                        labelText: 'Lý do hủy (tùy chọn khi rút đơn, bắt buộc khi đề nghị hai bên)',
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: feedback,
                      builder: (_, value, _) => OutlinedButton.icon(
                        onPressed: busy || value.text.trim().isEmpty
                            ? null
                            : () => confirmAndAct(WorkflowAction.requestCancel),
                        icon: const Icon(Icons.cancel_outlined),
                        label: const Text('Đề nghị hai bên hủy thỏa thuận'),
                      ),
                    ),
                  ],
                  if (allows(WorkflowAction.abandon)) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Builder(
                      builder: (context) {
                        final grace = WorkflowRules.remainingAbandonCooldown(
                          current,
                          actor: role,
                          bothSignedAt: DateTime.tryParse(
                            local['bothSignedAt']?.toString() ?? '',
                          ),
                        );
                        final waiting = grace > Duration.zero;
                        final label = switch (current.state) {
                          AgreementState.draft => 'Rút / hủy đề xuất này',
                          AgreementState.bothSigned
                              when role == PartyRole.partyA =>
                            waiting
                                ? 'Hủy do B chưa chuyển (sau ${grace.inMinutes + 1} phút)'
                                : 'Hủy vì B chưa chuyển tiền',
                          AgreementState.bothSigned =>
                            'Hủy & không chuyển tiền',
                          _ => 'Hủy thỏa thuận (bên kia chưa ký)',
                        };
                        return OutlinedButton.icon(
                          onPressed: busy || waiting
                              ? null
                              : () => confirmAndAct(WorkflowAction.abandon),
                          icon: const Icon(Icons.delete_sweep_outlined),
                          label: Text(label),
                        );
                      },
                    ),
                  ],
                  if (allows(WorkflowAction.acceptCancel) ||
                      allows(WorkflowAction.rejectCancel)) ...[
                    Text(
                      '${WorkflowRules.cancelRequester(current)?.label ?? 'Bên kia'} đã đề nghị hủy thỏa thuận. Lý do: ${current.response?['note'] ?? ''}',
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (allows(WorkflowAction.acceptCancel))
                          FilledButton(
                            onPressed: busy
                                ? null
                                : () =>
                                      confirmAndAct(WorkflowAction.acceptCancel),
                            child: const Text('Đồng ý hủy'),
                          ),
                        if (allows(WorkflowAction.rejectCancel))
                          OutlinedButton(
                            onPressed: busy
                                ? null
                                : () =>
                                      confirmAndAct(WorkflowAction.rejectCancel),
                            child: const Text('Từ chối hủy · Tiếp tục'),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (current.response != null &&
              (current.response!['note']?.toString().trim().isNotEmpty ??
                  false))
            Text(
              '${current.response!['by'] == 'partyB' ? 'Ghi chú B' : 'Phản hồi A'}: ${current.response!['note']}',
            ),
          if (current.partyA != null &&
              current.partyB != null &&
              (payerProposal ||
                  current.state == AgreementState.awaitingReceipt ||
                  current.state == AgreementState.paymentDisputed))
            OutlinedButton(
              onPressed: busy
                  ? null
                  : () => run(() async {
                      if (current.state == AgreementState.paymentConfirmed &&
                          role == PartyRole.partyA &&
                          local['finalized'] != true) {
                        await artifacts.finalize(widget.localId);
                      } else if (current.state ==
                              AgreementState.awaitingReceipt ||
                          current.state == AgreementState.paymentDisputed) {
                        await artifacts.saveDisputeEvidence(widget.localId);
                      } else {
                        await artifacts.savePayerStage(widget.localId);
                      }
                      message =
                          'Đã lưu gói bằng chứng; PDF nguyên bản không đổi.';
                    }),
              child: const Text(
                'Lưu / khôi phục gói hồ sơ ở trạng thái hiện tại',
              ),
            ),
          const SizedBox(height: 12),
          Text(
            'Chữ ký A: ${current.partyA == null ? 'chưa có' : 'có, đã kiểm kỹ thuật'} · B: ${current.partyB == null ? 'chưa có' : 'có, đã kiểm kỹ thuật'}',
          ),
          const Text(
            'Chữ ký demo không xác thực CCCD/chủ thẻ. VietQR không chứng minh tiền đã đến. ZIP/SCT và on-chain là các lớp kiểm chứng riêng.',
          ),
          if (current.state == AgreementState.paymentConfirmed &&
              role == PartyRole.partyA &&
              local['finalized'] != true)
            FilledButton(
              onPressed: busy
                  ? null
                  : () => run(() async {
                      await artifacts.finalize(widget.localId);
                      message = 'Đã lưu nguyên bản ZIP và công bố cho đối tác. SCT/proof kiểm riêng.';
                    }),
              child: Text(
                payerProposal
                    ? 'A lưu và công bố xác nhận nhận tiền'
                    : 'A tạo và lưu PDF/ZIP nguyên bản',
              ),
            ),
          if (local['finalized'] == true)
            OutlinedButton(
              onPressed: busy
                  ? null
                  : () => run(() async {
                      await artifacts.fetch(widget.localId);
                      message =
                          'Đã tải và kiểm hồ sơ nguyên bản từ coordinator.';
                    }),
              child: const Text('Lấy ZIP nguyên bản từ coordinator'),
            ),
          if (local['archive'] != null) ...[
            Text(
              (local['archive'] as Map)['note']?.toString() ??
                  'Có ZIP lưu cục bộ.',
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: busy ? null : download,
                  child: const Text('Tải ZIP đã lưu trên thiết bị'),
                ),
                if (widget.config.notaryEnabled || widget.config.hasRegistry)
                  OutlinedButton.icon(
                    onPressed: busy
                        ? null
                        : () => run(() async {
                            final synced = await artifacts
                                .syncProofAndCheckChain(widget.localId);
                            message = synced.detail;
                          }),
                    icon: const Icon(Icons.verified_outlined),
                    label: const Text('Kiểm tra Notary & Blockchain'),
                  ),
              ],
            ),
          ],
          if (local['finalized'] == true &&
              {'loan-v1', 'deposit-v1', 'lease-v1'}
                  .contains(current.draft.templateId))
            OutlinedButton.icon(
              onPressed: busy
                  ? null
                  : () => widget.copyDraft({
                      'localId': 'draft:${createIdentityNonce()}',
                      'kind': 'form',
                      'creatorRole': role.other.name,
                      'templateId': 'settlement-v1',
                      'fields': {
                        'referenceCode': agreementCode(current.draft.id),
                        'settlementReason': current.draft.templateId == 'loan-v1'
                            ? 'Hoàn trả khoản vay theo hợp đồng ${agreementCode(current.draft.id)}'
                            : 'Hoàn trả / tất toán tiền cọc theo hợp đồng ${agreementCode(current.draft.id)}',
                        'settlementAmount': current.draft.amountVnd.toString(),
                      },
                      'revision': 1,
                      'supersedesAgreementId': current.draft.id,
                    }),
              icon: const Icon(Icons.task_alt_outlined),
              label: const Text('Tạo biên bản tất toán / hoàn trả'),
            ),
          TextButton(
            onPressed: busy
                ? null
                : () => widget.copyDraft({
                    'localId': 'draft:${createIdentityNonce()}',
                    'kind': 'form',
                    'creatorRole': role.name,
                    'templateId': current.draft.templateId,
                    'fields': current.draft.fields,
                    'revision':
                        (int.tryParse(
                              current.draft.fields['revision'] ?? '1',
                            ) ??
                            1) +
                        1,
                    'supersedesAgreementId': current.draft.id,
                  }),
            child: const Text(
              'Tạo đề xuất mới từ nội dung này (không sửa bản đã ký)',
            ),
          ),
          if (local['endpoint'] != widget.config.coordinatorBaseUrl)
            OutlinedButton(
              onPressed: busy
                  ? null
                  : () => run(() async {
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
                    }),
              child: const Text('Khôi phục sau khi nhóm đổi URL coordinator'),
            ),
        ],
      ),
    );
  }
}
