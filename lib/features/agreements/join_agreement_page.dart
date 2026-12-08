import 'agreement_validator.dart';

import 'package:flutter/material.dart';

import '../../app/flow_widgets.dart';
import '../../ui/app_theme.dart';
import '../../ui/notifier.dart';
import '../../core/config/app_config.dart';
import '../../core/crypto/hash_service.dart';
import '../../core/encoding/encoding_utils.dart';
import '../../core/formatting/display_formatters.dart';
import '../../core/models/agreement.dart';
import '../../core/models/identity_evidence.dart';
import '../../core/models/party_role.dart';
import '../identity/identity_service.dart';
import '../identity/identity_context.dart';
import '../payment/payment_qr_card.dart';
import '../payment/payment_details.dart';
import '../sessions/remote_session_repository.dart';
import '../sessions/session_models.dart';
import '../sessions/invite_url.dart';
import '../signing/mock_party_signer.dart';
import '../signing/session_validator.dart';
import '../signing/signing_context.dart';
import '../legal/legal_pages.dart';
import '../identity/identity_form.dart';
import '../../core/models/identity_profile.dart';

class JoinAgreementPage extends StatefulWidget {
  const JoinAgreementPage({
    required this.config,
    this.identityService,
    this.onWorkspaceInvite,
    super.key,
  });
  final AppConfig config;
  final IdentityService? identityService;
  final Future<void> Function(SessionCapabilities)? onWorkspaceInvite;

  @override
  State<JoinAgreementPage> createState() => _JoinAgreementPageState();
}

class _JoinAgreementPageState extends State<JoinAgreementPage>
    with WidgetsBindingObserver {
  late final identityService =
      widget.identityService ??
      IdentityService.forMode(widget.config.identityMode);
  final signer = MockPartySigner();
  final inviteController = TextEditingController();
  SessionCapabilities? capability;
  SigningSession? session;
  IdentityEvidence? identityB;
  int? version;
  var accepted = false;
  var identityConsent = false;
  var busy = false;
  var step = 0;
  DateTime? expiresAt;
  String _message = '';
  AppTone messageTone = AppTone.success;
  String get message => _message;
  set message(String value) {
    _message = value;
    messageTone = AppTone.success;
  }

  void fail(String value) {
    _message = value;
    messageTone = AppTone.danger;
    // The inline status sits at the top of a long page; also surface the
    // error where the user is looking (they just tapped a lower button).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showAppToast(context, value, tone: AppTone.danger);
    });
  }

  RemoteSessionRepository get repository =>
      RemoteSessionRepository(widget.config.coordinatorBaseUrl);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final fragment = Uri.base.fragment;
    if (fragment.startsWith('join=')) {
      inviteController.text = fragment.substring(5);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) identityService.cancel();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    identityService.dispose();
    inviteController.dispose();
    super.dispose();
  }

  Future<void> open() => _run(() async {
    final opened = parseParticipantInvite(inviteController.text);
    if (opened.workflowProfile != null) {
      if (widget.onWorkspaceInvite == null) {
        throw StateError('Mở lời mời này bằng giao diện Hồ sơ mới.');
      }
      await widget.onWorkspaceInvite!(opened);
      return;
    }
    final snapshot = await repository.read(opened);
    await SessionValidator(
      const HashService(),
      MockPartySigner(),
    ).validate(snapshot.value);
    capability = opened;
    session = snapshot.value;
    identityB = null;
    identityConsent = false;
    accepted = false;
    version = snapshot.version;
    expiresAt = snapshot.expiresAt;
    if (snapshot.value.payment != null) {
      step = 4;
      message = 'Bên A đã xác nhận nhận tiền và đóng gói hồ sơ.';
    } else if (snapshot.value.state == AgreementState.paymentPending) {
      step = 4;
      message = 'Bạn đã báo chuyển tiền. Đang chờ Bên A xác nhận.';
    } else if (snapshot.value.partyB != null) {
      step = 3;
      message = 'Chữ ký Bên B đã có. Hãy thực hiện chuyển khoản.';
    } else {
      step = 1;
      message = 'Link hợp lệ. Hãy đọc toàn bộ nội dung trước khi xác minh.';
    }
  });

  Future<void> identify([IdentityProfile? profile]) => _run(() async {
    PaymentDetails.fromDraft(session!.draft);
    final context = SigningContext.fromDraft(session!.draft);
    final evidence = await identityService.identify(
      context: IdentityContext.create(
        ceremonyId: context.ceremonyId,
        role: 'partyB',
      ),
      consent: identityConsent,
      profile: profile,
    );
    if (!mounted) return;
    final ageError = const AgreementValidator().signerAgeError(
      evidence.attributes['dateOfBirth']?.toString(),
    );
    if (ageError != null) throw StateError(ageError);
    identityB = evidence;
    step = 2;
    message = identityService.isManual
        ? 'Đã xác nhận thông tin tự khai của Bên B.'
        : 'Đã điền thông tin Bên B từ CCCD mock.';
  });

  Future<void> sign() => _run(() async {
    PaymentDetails.fromDraft(session!.draft);
    if (!accepted) {
      throw StateError('Bạn phải xác nhận đã đọc và đồng ý.');
    }
    final signature = await signer.sign(
      role: 'partyB',
      digest: hexToBytes(session!.frozenDigest!),
      identity: identityB!,
      context: SigningContext.fromDraft(session!.draft),
    );
    final updated = session!.copyWith(
      state: AgreementState.partyBSigned,
      partyB: signature,
    );
    version = await repository.update(capability!, updated, version!);
    session = updated;
    step = 3;
    message = 'Đã ký hợp đồng. Chuyển khoản bằng app ngân hàng rồi xác nhận bên dưới.';
  });

  Future<void> markTransferred() => _run(() async {
    final updated = session!.copyWith(state: AgreementState.paymentPending);
    version = await repository.update(capability!, updated, version!);
    session = updated;
    step = 4;
    message =
        'Đã báo Bên A. Hợp đồng chỉ hoàn tất sau khi A kiểm tra tiền thực tế.';
  });

  Future<void> refreshCompletion() => _run(() async {
    final snapshot = await repository.read(capability!);
    await SessionValidator(
      const HashService(),
      MockPartySigner(),
    ).validate(snapshot.value, requirePartyB: true);
    session = snapshot.value;
    version = snapshot.version;
    expiresAt = snapshot.expiresAt;
    message = session!.payment == null
        ? 'Bên A chưa xác nhận nhận tiền.'
        : 'Bên A đã xác nhận nhận tiền. Hãy nhận ZIP cuối từ Bên A.';
  });

  Future<void> _run(Future<void> Function() operation) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await operation();
    } catch (error) {
      fail('Không thể tiếp tục: ${friendlyError(error)}');
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
    children: [
      const FlowHeader(
        title: 'Bên B tham gia ký',
        subtitle:
            'Mở link an toàn, đọc hợp đồng, xác minh CCCD, ký và chuyển khoản.',
      ),
      FlowProgress(
        current: step,
        labels: const [
          'Mở link',
          'Đọc hợp đồng',
          'Danh tính B',
          'Ký & chuyển',
          'Chờ A',
        ],
      ),
      const SizedBox(height: 22),
      if (busy) const LinearProgressIndicator(),
      if (message.isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: StatusMessage(message, tone: messageTone),
        ),
      if (step == 0) _openStep(),
      if (step == 1) _readStep(),
      if (step == 2) _identityStep(),
      if (step == 3) _paymentStep(),
      if (step == 4) _waitingStep(),
    ],
  );

  Widget _openStep() => SectionCard(
    title: 'Link mời từ Bên A',
    icon: Icons.link,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: inviteController,
          minLines: 2,
          maxLines: 5,
          decoration: const InputDecoration(labelText: 'Dán link hoặc mã mời'),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: busy ? null : open,
          icon: const Icon(Icons.lock_open),
          label: const Text('Mở và kiểm tra phiên ký'),
        ),
      ],
    ),
  );

  Widget _readStep() {
    PaymentDetails? payment;
    try {
      payment = PaymentDetails.fromDraft(session!.draft);
    } on FormatException {
      /* Show a safe error below, not untrusted values. */
    } on ArgumentError {
      /* Legacy unsupported fields must not crash the page. */
    }
    return Column(
      children: [
        SectionCard(
          title: session!.draft.title,
          icon: Icons.description_outlined,
          child: Container(
            width: double.infinity,
            constraints: const BoxConstraints(maxHeight: 480),
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.dark
                  ? AppDarkColors.paper
                  : const Color(0xfffffdf7),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: Theme.of(context).brightness == Brightness.dark
                    ? AppDarkColors.border
                    : const Color(0xffe7dfcc),
              ),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                session!.draft.terms,
                style: const TextStyle(height: 1.55),
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (payment != null)
          SectionCard(
            title: 'Thông tin chuyển khoản đã khóa',
            icon: Icons.account_balance,
            child: SelectableText(payment.copyText),
          )
        else
          const TrustNotice(
            title: 'Thông tin chuyển khoản chưa được hỗ trợ',
            message: 'Hãy liên hệ Bên A để kiểm tra và tạo phiên mới. Không sửa nội dung đã ký.',
          ),
        const SizedBox(height: 14),
        SectionCard(
          title: 'Thông tin phiên ký',
          icon: Icons.shield_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Vai trò: Bên B · ${PartyRole.partyB.businessLabel(session!.draft.templateId)}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text(
                'Số tiền chuyển: ${DisplayFormatters.vnd(session!.draft.amountVnd)}',
              ),
              if (expiresAt != null)
                Text(
                  'Phiên hết hạn: ${DisplayFormatters.dateTime(expiresAt!)}',
                ),
              const SizedBox(height: 10),
              TrustNotice(
                title: 'Chữ ký demo',
                message: identityService.isManual
                    ? 'Thông tin của Bên A do Bên A tự khai, ứng dụng không xác minh; nên đối chiếu giấy tờ. Chữ ký điện tử trong ứng dụng chưa phải chữ ký số được chứng thực.'
                    : '${identityService.notice} Chữ ký demo v2 ràng buộc danh tính mô phỏng với nội dung; chưa phải chữ ký số được chứng nhận.',
              ),
              const SizedBox(height: 10),
              IdentityDataNotice(mock: identityService.isMock),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: identityConsent,
                onChanged: (value) =>
                    setState(() => identityConsent = value ?? false),
                title: Text(
                  identityService.isManual
                      ? 'Tôi đã đọc thông báo trên và đồng ý cho xử lý thông tin cá nhân để lập hợp đồng'
                      : identityService.isMock
                      ? 'Tôi đã đọc thông báo trên và đồng ý cho xử lý dữ liệu căn cước (mô phỏng) để lập hợp đồng'
                      : 'Tôi đồng ý bắt đầu kiểm tra khả năng NFC (chưa đọc CCCD thật)',
                ),
                subtitle: const Text(
                  'Đồng ý này không đồng nghĩa đồng ý nội dung hợp đồng.',
                ),
                controlAffinity: ListTileControlAffinity.leading,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (identityService.isManual)
          SectionCard(
            title: 'Thông tin của Bên B',
            icon: Icons.badge_outlined,
            child: IdentityForm(
              enabled: !busy && identityConsent && payment != null,
              confirmLabel: 'Tôi đã đọc · Xác nhận thông tin Bên B',
              onConfirmed: (profile) => identify(profile),
            ),
          )
        else
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: !busy && identityConsent && payment != null
                  ? identify
                  : null,
              icon: const Icon(Icons.nfc),
              label: const Text('Tôi đã đọc · Xác minh CCCD Bên B'),
            ),
          ),
        if (busy)
          TextButton(
            onPressed: identityService.cancel,
            child: const Text('Hủy đọc danh tính'),
          ),
      ],
    );
  }

  Widget _identityStep() => Column(
    children: [
      SectionCard(
        title:
            'Bên B · ${PartyRole.partyB.businessLabel(session!.draft.templateId)}',
        icon: Icons.badge_outlined,
        child: IdentitySummary(
          identity: identityB!.toJson(),
          role:
              'Bên B · ${PartyRole.partyB.businessLabel(session!.draft.templateId)}',
        ),
      ),
      const SizedBox(height: 12),
      CheckboxListTile(
        value: accepted,
        onChanged: (value) => setState(() => accepted = value ?? false),
        title: const Text(
          'Tôi xác nhận thông tin đúng, đã đọc và đồng ý toàn bộ hợp đồng.',
        ),
        subtitle: const Text(
          'Chữ ký điện tử gắn thông tin của Bên B với đúng nội dung và vai trò; thông tin là tự khai, chưa xác minh chip.',
        ),
        controlAffinity: ListTileControlAffinity.leading,
      ),
      SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: busy || !accepted ? null : sign,
          icon: const Icon(Icons.draw),
          label: const Text('Đồng ý và ký hợp đồng'),
        ),
      ),
      TextButton(
        onPressed: busy
            ? null
            : () => setState(() {
                identityB = null;
                accepted = false;
                identityConsent = false;
                step = 1;
              }),
        child: Text(
          identityService.isManual
              ? 'Sửa thông tin cá nhân'
              : 'Đọc lại danh tính / làm mới challenge',
        ),
      ),
    ],
  );

  Widget _paymentStep() {
    final draft = session!.draft;
    return PaymentQrCard(
      draft: draft,
      footer: FilledButton.icon(
        onPressed: busy ? null : markTransferred,
        icon: const Icon(Icons.send),
        label: const Text('Tôi đã thực hiện chuyển khoản'),
      ),
    );
  }

  Widget _waitingStep() => SectionCard(
    child: Column(
      children: [
        const CircleAvatar(
          radius: 32,
          backgroundColor: Color(0xfffef3c7),
          child: Icon(Icons.hourglass_top, color: Color(0xffb45309), size: 34),
        ),
        const SizedBox(height: 14),
        Text(
          session?.payment == null
              ? 'Đang chờ Bên A xác nhận'
              : 'Bên A đã xác nhận nhận tiền',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          session?.payment == null
              ? 'Bên A sẽ kiểm tra tiền thực tế trong app ngân hàng, sau đó tạo PDF cuối và hồ sơ bằng chứng.'
              : 'PDF/ZIP cuối không được lưu trên coordinator trong MVP. Hãy nhận hồ sơ ZIP trực tiếp từ Bên A.',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: busy ? null : refreshCompletion,
          icon: const Icon(Icons.refresh),
          label: const Text('Kiểm tra trạng thái Bên A'),
        ),
      ],
    ),
  );
}
