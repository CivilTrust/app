import 'package:flutter/services.dart';

import 'agreement_validator.dart';

import 'package:flutter/material.dart';

import '../../app/flow_widgets.dart';
import '../../ui/app_theme.dart';
import '../payment/vietqr_banks.dart';
import '../workspace/detail_widgets.dart';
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
import '../identity/nfc_scan_page.dart';
import '../payment/payment_qr_card.dart';
import '../payment/payment_details.dart';
import '../sessions/remote_session_repository.dart';
import '../sessions/session_models.dart';
import '../sessions/invite_url.dart';
import '../signing/mock_party_signer.dart';
import '../signing/session_validator.dart';
import '../signing/signing_context.dart';
import '../identity/identity_verify_card.dart';
import '../../core/models/identity_profile.dart';

class JoinAgreementPage extends StatefulWidget {
  const JoinAgreementPage({
    required this.config,
    this.identityService,
    this.onWorkspaceInvite,
    this.backController,
    super.key,
  });
  final AppConfig config;
  final IdentityService? identityService;
  final Future<void> Function(SessionCapabilities)? onWorkspaceInvite;
  final TabBackController? backController;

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
    widget.backController?.onBack = _handleBack;
    final fragment = Uri.base.fragment;
    if (fragment.startsWith('join=')) {
      inviteController.text = fragment.substring(5);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) identityService.cancel();
  }

  bool _handleBack() {
    if (step > 0 && step < 3) {
      setState(() => step--);
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    if (widget.backController?.onBack == _handleBack) {
      widget.backController?.onBack = null;
    }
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
    ).validateInBackground(snapshot.value);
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
    } else if (snapshot.value.state == AgreementState.awaitingReceipt) {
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
    final evidence = await NfcScanPage.show(
      this.context,
      identityService: identityService,
      identityContext: IdentityContext.create(
        ceremonyId: context.ceremonyId,
        role: 'partyB',
      ),
      consent: identityConsent,
      roleLabel: 'Bên B',
      profile: profile,
    );
    if (evidence == null || !mounted) return;
    final ageError = const AgreementValidator().signerAgeError(
      evidence.attributes['dateOfBirth']?.toString(),
    );
    if (ageError != null) throw StateError(ageError);
    if (session?.partyA != null &&
        hasSamePartyCardTag(session!.partyA!.identity, evidence.toJson())) {
      throw StateError(
        'Không thể tự ký hợp đồng với chính mình (cùng CCCD / Hộ chiếu với Bên A).',
      );
    }
    identityB = evidence;
    step = 2;
    message = identityService.isManual
        ? 'Đã xác nhận thông tin tự khai của Bên B.'
        : identityService.isMock
        ? 'Đã điền thông tin Bên B từ CCCD mock.'
        : 'Đã điền thông tin Bên B từ chip CCCD / Hộ chiếu.';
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
    final updated = session!.copyWith(state: AgreementState.awaitingReceipt);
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
    ).validateInBackground(snapshot.value, requirePartyB: true);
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
    padding: AppLayout.pagePadding,
    children: [
      FlowHeader(
        title: step == 0 ? 'Tham gia hợp đồng' : 'Bên B tham gia ký',
        subtitle: step == 0
            ? 'Bấm vào link mời bên kia gửi — ứng dụng tự mở hợp đồng. Hoặc dán link / mã vào ô dưới.'
            : 'Đọc hợp đồng, xác minh danh tính, ký rồi chuyển khoản.',
      ),
      if (step > 0) ...[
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
        const SizedBox(height: AppSpacing.md),
      ],
      if (busy) const LinearProgressIndicator(),
      if (message.isNotEmpty) flowMessage(message, messageTone),
      if (step == 0) _openStep(),
      if (step == 1) _readStep(),
      if (step == 2) _identityStep(),
      if (step == 3) _paymentStep(),
      if (step == 4) _waitingStep(),
    ],
  );

  Widget _openStep() {
    final palette = AppPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
          decoration: BoxDecoration(
            color: palette.fill,
            borderRadius: AppRadius.card,
          ),
          child: Column(
            children: [
              Icon(Icons.link, size: 28, color: palette.ink),
              const SizedBox(height: AppSpacing.md),
              Text(
                'Mở link mời trong Zalo / SMS',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: palette.ink,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Ứng dụng tự nhận lời mời và mở hợp đồng',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: palette.muted),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
        TextField(
          controller: inviteController,
          minLines: 1,
          maxLines: 4,
          style: const TextStyle(fontSize: 15),
          decoration: const InputDecoration(
            labelText: 'Link hoặc mã mời',
            hintText: 'Dán link hoặc mã mời',
            helperText: 'Link chứa khóa mở hợp đồng, đừng gửi cho người lạ',
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            onPressed: busy
                ? null
                : () async {
                    final data = await Clipboard.getData(Clipboard.kTextPlain);
                    final text = data?.text?.trim() ?? '';
                    if (text.isNotEmpty) inviteController.text = text;
                  },
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 48),
              shape: RoundedRectangleBorder(borderRadius: AppRadius.large),
            ),
            child: const Text('Dán từ bộ nhớ tạm'),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        FilledButton(
          onPressed: busy ? null : open,
          child: const Text('Mở và kiểm tra'),
        ),
      ],
    );
  }

  Widget _readStep() {
    PaymentDetails? payment;
    try {
      payment = PaymentDetails.fromDraft(session!.draft);
    } on FormatException {
      /* Show a safe error below, not untrusted values. */
    } on ArgumentError {
      /* Legacy unsupported fields must not crash the page. */
    }
    final palette = AppPalette.of(context);
    final templateId = session!.draft.templateId;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InfoNote(
          'Bạn được mời ký với vai trò ${PartyRole.partyB.businessLabel(templateId)} (Bên B).',
        ),
        const SizedBox(height: AppSpacing.md),
        InfoTable(
          rows: [
            info('Hợp đồng', session!.draft.title),
            info(
              'Số tiền chuyển',
              DisplayFormatters.vnd(session!.draft.amountVnd)
                  .replaceAll(' VNĐ', '₫'),
              mono: true,
            ),
            if (payment != null) ...[
              info(
                'Ngân hàng nhận',
                bankByBin(payment.bankBin)?.shortName ?? payment.bankBin,
              ),
              info('Số tài khoản', payment.accountNumber, mono: true),
              info('Tên người nhận', payment.accountName),
            ],
            if (expiresAt != null)
              info('Phiên hết hạn', DisplayFormatters.dateTime(expiresAt!)),
          ],
        ),
        if (payment == null) ...[
          const SizedBox(height: AppSpacing.md),
          const TrustNotice(
            title: 'Thông tin chuyển khoản chưa được hỗ trợ',
            message: 'Hãy liên hệ Bên A để kiểm tra và tạo phiên mới. Không sửa nội dung đã ký.',
          ),
        ],
        const SizedBox(height: AppSpacing.xl),
        Row(
          children: [
            Expanded(
              child: Text(
                'Nội dung hợp đồng',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            Text(
              '${RegExp(r'^(Điều|ĐIỀU) \d+', multiLine: true).allMatches(session!.draft.terms).length} điều',
              style: TextStyle(fontSize: 13, color: palette.muted),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Container(
          constraints: const BoxConstraints(maxHeight: 360),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: palette.fill,
            borderRadius: AppRadius.large,
          ),
          child: SingleChildScrollView(
            child: SelectableText(
              session!.draft.terms,
              style: TextStyle(fontSize: 14, height: 1.55, color: palette.body),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        IdentityVerifyCard(
          title:
              'Xác minh Bên B · ${PartyRole.partyB.businessLabel(session!.draft.templateId)}',
          identityService: identityService,
          isMock: identityService.isMock,
          consent: identityConsent,
          onConsentChanged: (value) => setState(() => identityConsent = value),
          busy: busy,
          enabled: payment != null,
          onVerify: identify,
          onCancel: identityService.cancel,
          actionLabel: 'Quét CCCD / Hộ chiếu → chip NFC Bên B',
        ),
      ],
    );
  }

  Widget _identityStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Xác nhận ký hợp đồng',
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const SizedBox(height: AppSpacing.sm),
      Text(
        'Bạn ký với vai trò ${PartyRole.partyB.businessLabel(session!.draft.templateId)}. Sau khi ký, nội dung bị khóa và bạn cần chuyển tiền cho Bên A.',
        style: TextStyle(
          fontSize: 14,
          height: 1.45,
          color: AppPalette.of(context).body,
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      InfoTable(
        rows: [
          info(
            'Cần chuyển sau khi ký',
            DisplayFormatters.vnd(session!.draft.amountVnd)
                .replaceAll(' VNĐ', '₫'),
            mono: true,
          ),
        ],
      ),
      const SizedBox(height: AppSpacing.md),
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
        contentPadding: EdgeInsets.zero,
        onChanged: (value) => setState(() => accepted = value ?? false),
        title: const Text(
          'Tôi xác nhận thông tin đúng, đã đọc và đồng ý toàn bộ hợp đồng.',
        ),
        subtitle: const Text(
          'Chữ ký điện tử gắn thông tin của Bên B với đúng nội dung và vai trò; thông tin là tự khai, chưa xác minh chip.',
        ),
        controlAffinity: ListTileControlAffinity.leading,
      ),
      const SizedBox(height: AppSpacing.sm),
      FilledButton.icon(
        onPressed: busy || !accepted ? null : sign,
        icon: const Icon(Icons.draw),
        label: const Text('Đồng ý và ký hợp đồng'),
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
        CircleAvatar(
          radius: 26,
          backgroundColor: AppTone.warning.bg(context),
          child: Icon(
            Icons.hourglass_top,
            color: AppTone.warning.fg(context),
            size: 26,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          session?.payment == null
              ? 'Đang chờ Bên A xác nhận'
              : 'Bên A đã xác nhận nhận tiền',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          session?.payment == null
              ? 'Bên A sẽ kiểm tra tiền thực tế, sau đó tạo PDF cuối và gói hồ sơ bằng chứng.'
              : 'Hãy nhận gói hồ sơ ZIP/.ctbundle trực tiếp từ Bên A.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: AppSpacing.md),
        OutlinedButton.icon(
          onPressed: busy ? null : refreshCompletion,
          icon: const Icon(Icons.refresh),
          label: const Text('Kiểm tra trạng thái Bên A'),
        ),
      ],
    ),
  );
}
