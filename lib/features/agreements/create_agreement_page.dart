import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../app/flow_widgets.dart';
import '../../ui/app_theme.dart';
import '../../ui/save_bytes.dart';
import '../../ui/notifier.dart';
import '../../ui/form_fields.dart';
import '../../core/formatting/vnd_words.dart';
import '../../core/config/app_config.dart';
import '../../core/config/environment_check.dart';
import '../../core/crypto/hash_service.dart';
import '../../core/encoding/encoding_utils.dart';
import '../../core/formatting/display_formatters.dart';
import '../../core/ids/agreement_id.dart';
import '../../core/models/agreement.dart';
import '../../core/models/identity_evidence.dart';
import '../../core/models/party_role.dart';
import '../workspace/workflow_rules.dart';
import '../workspace/agreement_vault.dart';
import '../artifacts/artifact_service.dart';
import '../artifacts/image_attachment_helper.dart';
import '../artifacts/protected_bundle.dart';
import '../identity/identity_service.dart';
import '../identity/identity_context.dart';
import '../identity/nfc_scan_page.dart';
import '../notary/notary_client.dart';
import '../notary/sct_verification_text.dart';
import '../notary/sct_verifier.dart';
import '../notary/signed_commitment_token.dart';
import '../payment/payment_details.dart';
import '../payment/payment_qr_card.dart';
import '../sessions/remote_session_repository.dart';
import '../sessions/invite_url.dart';
import '../sessions/session_models.dart';
import '../signing/mock_party_signer.dart';
import '../signing/session_validator.dart';
import '../signing/signing_context.dart';
import 'contract_template.dart';
import 'contract_template_service.dart';
import 'agreement_validator.dart';
import '../identity/identity_verify_card.dart';
import '../../core/models/identity_profile.dart';
import '../home/home_dashboard.dart';

class CreateAgreementPage extends StatefulWidget {
  const CreateAgreementPage({
    required this.config,
    this.identityService,
    this.onPrepared,
    this.onSaveForm,
    this.initialForm,
    this.vaultUnlocked = false,
    this.vault,
    this.onUnlockVault,
    this.backController,
    this.templateTrigger,
    this.onJoin,
    this.onRecords,
    this.onVerify,
    this.homeBuilder,
    this.flowActive,
    super.key,
  });
  final AppConfig config;
  final IdentityService? identityService;
  final Future<void> Function(
    AgreementDraft draft,
    String formId,
    IdentityProfile? profile,
    String? bacKey,
    IdentityEvidence? evidence,
  )?
  onPrepared;
  final Future<void> Function(Map<String, dynamic> form, bool explicit)?
  onSaveForm;
  final Map<String, dynamic>? initialForm;
  final bool vaultUnlocked;
  final AgreementVault? vault;
  final Future<bool> Function()? onUnlockVault;
  final TabBackController? backController;
  final ValueNotifier<String?>? templateTrigger;
  final VoidCallback? onJoin;
  final VoidCallback? onRecords;
  final VoidCallback? onVerify;

  /// Figma S03 dashboard shown at stage 0 when the user is not picking a
  /// template; receives a callback that starts the flow with a template.
  final Widget Function(
    BuildContext context,
    ValueChanged<ContractTemplate> start,
  )?
  homeBuilder;

  /// Set while the create flow is open so the shell can hide its nav bar.
  final ValueNotifier<bool>? flowActive;

  @override
  State<CreateAgreementPage> createState() => _CreateAgreementPageState();
}

class _CreateAgreementPageState extends State<CreateAgreementPage>
    with WidgetsBindingObserver {
  final templateService = ContractTemplateService();
  final hash = const HashService();
  final signer = MockPartySigner();
  late final identityService =
      widget.identityService ??
      IdentityService.forMode(widget.config.identityMode);
  String ceremonyId = createIdentityNonce();
  final validator = const AgreementValidator();
  final controllers = <String, TextEditingController>{};
  final formKey = GlobalKey<FormState>();
  ContractTemplate? selectedTemplate;
  AgreementDraft? reviewDraft;
  List<AgreementAttachment> attachments = [];
  IdentityEvidence? identityA;

  /// Self-declared details behind [identityA] (manual mode only).
  IdentityProfile? profileA;
  SigningSession? session;
  SessionCapabilities? owner;
  int? version;
  ArtifactBundle? bundle;
  var stage = 0;

  /// Stage 0 shows the S04 chooser (instead of the dashboard).
  var picking = false;
  var cameFromPicker = false;
  ContractTemplate? pickedTemplate;
  var confirmedReview = false;
  var identityConsent = false;
  var busy = false;
  SctVerificationResult? sctVerification;
  String? inviteUrl;
  String? notaryStatus;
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

  PartyRole creatorRole = PartyRole.partyA;
  String formId = 'draft:${createIdentityNonce()}';
  bool _saveQueued = false;
  bool _vaultWasOpened = false;
  bool get vaultReady => widget.vault?.unlocked ?? widget.vaultUnlocked;
  void _vaultChanged() {
    if (!mounted) return;
    if (vaultReady) {
      _vaultWasOpened = true;
    } else if (_vaultWasOpened) {
      identityService.cancel();
      identityA = null;
      profileA = null;
      identityConsent = false;
      confirmedReview = false;
      reviewDraft = null;
      if (selectedTemplate != null) stage = 1;
    }
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.backController?.onBack = _handleBack;
    widget.templateTrigger?.addListener(_onTemplateTrigger);
    _vaultWasOpened = vaultReady;
    widget.vault?.addListener(_vaultChanged);
    final saved = widget.initialForm;
    if (saved != null) {
      try {
        creatorRole = PartyRole.values.byName(saved['creatorRole'] as String);
        selectTemplate(templateService.byId(saved['templateId'] as String));
        formId = saved['localId'] as String;
        final values = Map<String, String>.from(saved['fields'] as Map);
        for (final entry in controllers.entries) {
          if (values.containsKey(entry.key)) {
            entry.value.text = _moneyKeys.contains(entry.key)
                ? VndInputFormatter.format(values[entry.key]!)
                : values[entry.key]!;
          }
        }
      } catch (_) {
        stage = 0;
        fail('Bản nháp không hợp lệ; chưa khôi phục dữ liệu.');
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) identityService.cancel();
  }

  void _onTemplateTrigger() {
    final id = widget.templateTrigger?.value;
    if (id == null || !mounted) return;
    widget.templateTrigger!.value = null;
    if (id == '*') {
      if (stage == 0) {
        setState(() {
          picking = true;
          pickedTemplate ??= orderedTemplates().first;
        });
      }
      return;
    }
    try {
      selectTemplate(templateService.byId(id));
    } catch (_) {}
  }

  bool _handleBack() {
    if (stage == 0 && picking && widget.homeBuilder != null) {
      setState(() => picking = false);
      return true;
    }
    if (stage > 0 && stage < 4) {
      setState(() {
        stage--;
        if (stage == 0) {
          picking = cameFromPicker;
          selectedTemplate = null;
          reviewDraft = null;
          identityA = null;
          profileA = null;
          message = '';
        }
      });
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    if (widget.backController?.onBack == _handleBack) {
      widget.backController?.onBack = null;
    }
    widget.templateTrigger?.removeListener(_onTemplateTrigger);
    WidgetsBinding.instance.removeObserver(this);
    widget.vault?.removeListener(_vaultChanged);
    identityService.dispose();
    for (final controller in controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  RemoteSessionRepository get repository =>
      RemoteSessionRepository(widget.config.coordinatorBaseUrl);

  void selectTemplate(ContractTemplate template) {
    for (final controller in controllers.values) {
      controller.dispose();
    }
    controllers.clear();
    for (final field in template.fields) {
      controllers[field.key] = TextEditingController(text: field.initialValue);
    }
    controllers.addAll({
      'bankBin': TextEditingController(text: '970436'),
      'accountNumber': TextEditingController(),
      'accountName': TextEditingController(),
    });
    for (final controller in controllers.values) {
      controller.addListener(_scheduleSave);
    }
    setState(() {
      formId = 'draft:${createIdentityNonce()}';
      selectedTemplate = template;
      pickedTemplate = template;
      reviewDraft = null;
      stage = 1;
      picking = false;
      identityConsent = false;
      identityA = null;
      profileA = null;
      ceremonyId = createIdentityNonce();
      message = '';
    });
  }

  Map<String, dynamic> _form() => {
    'localId': formId,
    'kind': 'form',
    'templateId': selectedTemplate!.id,
    'creatorRole': creatorRole.name,
    'fields': fields,
    'savedAt': DateTime.now().toUtc().toIso8601String(),
    'revision': widget.initialForm?['revision'] ?? 1,
    if (widget.initialForm?['supersedesAgreementId'] != null)
      'supersedesAgreementId': widget.initialForm!['supersedesAgreementId'],
  };

  void _scheduleSave() {
    if (_saveQueued || widget.onSaveForm == null || !vaultReady) {
      return;
    }
    _saveQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _saveQueued = false;
      if (!mounted || selectedTemplate == null || busy) return;
      try {
        await widget.onSaveForm!(_form(), false);
      } catch (_) {
        if (mounted) {
          setState(
            () => fail('Chưa lưu được bản nháp. Giữ tab và kiểm tra kho.'),
          );
        }
      }
    });
  }

  Future<void> saveForm() => _run(() async {
    await widget.onSaveForm!(_form(), true);
    message = 'Đã lưu bản nháp trong kho mã hóa. Thông tin cá nhân và lựa chọn đồng ý được xác nhận lại khi tiếp tục.';
  });

  Future<void> readIdentity([IdentityProfile? profile]) => _run(() async {
    final evidence = await NfcScanPage.show(
      context,
      identityService: identityService,
      identityContext: IdentityContext.create(
        ceremonyId: ceremonyId,
        role: creatorRole.name,
      ),
      consent: identityConsent,
      roleLabel: creatorRole.label,
      profile: profile,
    );
    if (evidence == null || !mounted) return;
    final ageError = validator.signerAgeError(
      evidence.attributes['dateOfBirth']?.toString(),
    );
    if (ageError != null) throw StateError(ageError);
    identityA = evidence;
    profileA = profile;
    if (creatorRole == PartyRole.partyA &&
        controllers['accountName']!.text.isEmpty) {
      controllers['accountName']!.text = identityA!.displayName;
    }
    stage = 2;
    message = identityService.isManual
        ? 'Đã xác nhận thông tin tự khai của ${creatorRole.label}.'
        : identityService.isMock
        ? 'Đã điền thông tin ${creatorRole.label} từ CCCD mock.'
        : 'Đã điền thông tin ${creatorRole.label} từ chip CCCD / Hộ chiếu.';
  });

  /// Money is displayed grouped ("50.000.000") but stored as plain digits so
  /// drafts keep the v1 canonical encoding used by the signed digest.
  Set<String> get _moneyKeys => {
    for (final field in selectedTemplate?.fields ?? const <ContractFieldSpec>[])
      if (field.kind == FieldKind.money) field.key,
  };

  Map<String, String> get fields {
    final money = _moneyKeys;
    return {
      for (final entry in controllers.entries)
        entry.key: money.contains(entry.key)
            ? VndInputFormatter.digitsOf(entry.value.text)
            : entry.value.text.trim(),
    };
  }

  bool validateDetails() {
    if (!(formKey.currentState?.validate() ?? false)) return false;
    final businessError = validator.validateBusinessRules(
      selectedTemplate!,
      fields,
    );
    if (businessError != null) {
      setState(() => fail(businessError));
      return false;
    }
    final amount = templateService.amountFor(selectedTemplate!, fields);
    if (amount <= 0) {
      setState(() => fail('Số tiền thanh toán phải lớn hơn 0.'));
      return false;
    }
    final draftId = createAgreementId();
    final paymentFields = {
      ...fields,
      'paymentQrProfile': PaymentDetails.profile,
      'paymentPurpose': PaymentDetails.purposeFor(draftId),
      'signingProtocol': SigningContext.protocol,
      'identityCeremonyId': ceremonyId,
      if (widget.onPrepared != null) ...{
        'workflowProfile': creatorRole == PartyRole.partyB
            ? WorkflowRules.payerProfile
            : WorkflowRules.profile,
        'creatorRole': creatorRole.name,
        'payerRole': 'partyB',
        'payeeRole': 'partyA',
        'revision': (widget.initialForm?['revision'] ?? 1).toString(),
        'creatorIdentityCommitment': identityA!.identityCommitment,
        if (widget.initialForm?['supersedesAgreementId'] != null)
          'supersedesAgreementId':
              widget.initialForm!['supersedesAgreementId'] as String,
      },
    };
    if (widget.onPrepared != null && creatorRole == PartyRole.partyB) {
      paymentFields.removeWhere(
        (key, value) =>
            {'bankBin', 'accountNumber', 'accountName'}.contains(key),
      );
    }
    final reviewed = AgreementDraft(
      id: draftId,
      title: selectedTemplate!.title,
      terms: reviewText,
      amountVnd: amount,
      createdAt: DateTime.now().toUtc(),
      templateId: selectedTemplate!.id,
      fields: Map.unmodifiable(paymentFields),
      attachments: List.unmodifiable(attachments),
    );
    // Validate everything before presenting the exact immutable snapshot A
    // will sign, including reference/version and beneficiary fields.
    if (creatorRole != PartyRole.partyB || widget.onPrepared == null) {
      PaymentDetails.fromDraft(reviewed);
    }
    setState(() {
      reviewDraft = reviewed;
      confirmedReview = false;
      stage = 3;
      message = '';
    });
    return true;
  }

  String get reviewText => templateService.renderReview(
    template: selectedTemplate!,
    fields: fields,
    partyA: identityA!,
    creatorRole: creatorRole,
  );

  Future<void> createSession() => _run(() async {
    if (!confirmedReview) {
      throw StateError('Bạn phải xác nhận đã đọc nội dung.');
    }
    final draft = reviewDraft;
    if (draft == null) throw StateError('Hãy xem lại thông tin trước khi ký.');
    if (widget.onPrepared != null) {
      await widget.onSaveForm?.call(_form(), true);
      await widget.onPrepared!(
        draft,
        formId,
        profileA,
        identityService.bacKey,
        identityA,
      );
      if (mounted) reset();
      return;
    }
    final digest = hash.canonicalObjectHash(draft.toJson());
    final signature = await signer.sign(
      role: 'partyA',
      digest: hexToBytes(digest),
      identity: identityA!,
      context: SigningContext.fromDraft(draft),
    );
    final initial = SigningSession(
      draft: draft,
      state: AgreementState.partyASigned,
      frozenDigest: digest,
      partyA: signature,
    );
    final created = await repository.create(initial);
    session = initial;
    owner = created.owner;
    version = created.version;
    expiresAt = created.expiresAt;
    final fragment = created.participant.toInviteFragment();
    // Native v1 intake uses an opaque paste code, not a bogus file:// invite.
    inviteUrl = {'http', 'https'}.contains(Uri.base.scheme)
        ? buildInviteUrl(Uri.base, fragment)
        : 'join=$fragment';
    stage = 4;
    message = 'Đã khóa nội dung. Gửi link cho Bên B để xác minh và ký.';
  });

  Future<void> confirmAndCreateSession() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          widget.onPrepared == null
              ? 'Khóa nội dung và ký?'
              : 'Tạo đề xuất và lưu vào kho?',
        ),
        content: Text(
          widget.onPrepared == null
              ? 'Sau bước này, Bên A và Bên B sẽ ký đúng nội dung đang hiển thị. Muốn sửa điều khoản, bạn phải tạo phiên và chữ ký mới.'
              : 'Đây chưa phải chữ ký. A cung cấp/kiểm tra thông tin nhận tiền, khóa bản cuối và ký trước. B kiểm tra rồi ký. Quyền phiên được lưu trong kho mã hóa.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Quay lại xem'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              widget.onPrepared == null ? 'Khóa và ký' : 'Tạo đề xuất',
            ),
          ),
        ],
      ),
    );
    if (confirmed == true) await createSession();
  }

  Future<void> copyInvite() async {
    await Clipboard.setData(ClipboardData(text: inviteUrl!));
    if (!mounted) return;
    showAppToast(
      context,
      'Đã sao chép link mời riêng tư. Chỉ gửi cho đúng bên kia.',
    );
  }

  Future<void> refresh() => _run(() async {
    final snapshot = await repository.read(owner!);
    await SessionValidator(hash, signer).validateInBackground(
      snapshot.value,
    );
    session = snapshot.value;
    version = snapshot.version;
    if (session!.state == AgreementState.awaitingReceipt) {
      message = 'Bên B báo đã chuyển khoản. Hãy kiểm tra app ngân hàng.';
    } else if (session!.partyB != null) {
      message = 'Bên B đã ký, đang chờ Bên B chuyển khoản.';
    } else {
      message = 'Bên B chưa hoàn tất ký.';
    }
  });

  Future<void> finalize() => _run(() async {
    if (session?.state != AgreementState.awaitingReceipt) {
      throw StateError('Bên B chưa đánh dấu đã chuyển khoản.');
    }
    await SessionValidator(
      hash,
      signer,
    ).validateInBackground(session!, requirePartyB: true);
    final paid = session!.copyWith(
      state: AgreementState.paymentConfirmed,
      payment: PaymentReceipt(
        confirmedByPartyA: true,
        confirmedAt: DateTime.now().toUtc(),
        reference:
            controllers['paymentReference']?.text.trim().isNotEmpty == true
            ? controllers['paymentReference']!.text.trim()
            : 'Xác nhận thủ công bởi Bên A',
      ),
    );
    version = await repository.update(owner!, paid, version!);
    var result = await ArtifactService(hash).buildInBackground(paid);
    sctVerification = null;
    SignedCommitmentToken? receivedSct;
    try {
      if (!widget.config.notaryEnabled) {
        message = 'Hoàn tất offline. Bản demo đã tắt Notary; ZIP không có SCT.';
      } else {
        _checkNotaryConfiguration();
        receivedSct = await NotaryClient(widget.config.notaryBaseUrl)
            .submit(result.evidence.documentHash);
      }
    } catch (error) {
      message = 'Hoàn tất offline. Notary chưa sẵn sàng: $error';
    }
    if (receivedSct != null) {
      result = ArtifactService(hash).attachNotary(result, receivedSct.toJson());
      sctVerification = const SctVerifier().verify(
        receivedSct,
        documentHash: result.evidence.documentHash,
        policy: widget.config.sctTrustPolicy,
      );
      message =
          'Đã tạo PDF. ${sctVerificationLabel(sctVerification!)}. '
          '${sctVerificationDetail(sctVerification!)}';
    }
    try {
      version = await repository.finalize(owner!);
    } catch (error) {
      message = '$message Không thể đóng phiên coordinator: $error';
    }
    bundle = result;
    session = paid;
    stage = 5;
    await saveBytes(
      fileName: 'civiltrust-${paid.draft.id}.zip',
      bytes: result.zip,
      mimeType: 'application/zip',
    );
  });

  Future<void> refreshNotaryStatus() => _run(() async {
    _checkNotaryConfiguration();
    final status = await NotaryClient(widget.config.notaryBaseUrl)
        .status(bundle!.evidence.documentHash);
    final value = status['status']?.toString();
    notaryStatus = value;
    message = switch (value) {
      'pending' => 'Notary báo đang chờ gom batch. Chưa có xác minh on-chain.',
      'batched' => 'Notary báo đã gom batch. App chưa tải proof hoặc tự kiểm tra on-chain.',
      _ => 'Notary trả trạng thái: ${value ?? 'không xác định'}.',
    };
  });

  void _checkNotaryConfiguration() {
    if (!widget.config.notaryEnabled ||
        checkEnvironment(widget.config, Uri.base, isWeb: kIsWeb).any(
          (issue) =>
              {'Notary', 'Trang Web', 'Môi trường'}.contains(issue.target),
        )) {
      throw const NotaryClientException(
        'Notary chưa được cấu hình phù hợp. Kiểm tra mục Thông tin.',
      );
    }
  }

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

  void reset() {
    setState(() {
      stage = 0;
      selectedTemplate = null;
      reviewDraft = null;
      identityA = null;
      profileA = null;
      ceremonyId = createIdentityNonce();
      session = null;
      owner = null;
      version = null;
      inviteUrl = null;
      bundle = null;
      confirmedReview = false;
      identityConsent = false;
      sctVerification = null;
      notaryStatus = null;
      expiresAt = null;
      message = '';
    });
  }

  bool get _showPicker => stage == 0 && (picking || widget.homeBuilder == null);

  String get _stepTitle => switch (stage) {
    0 => 'Bạn muốn lập hợp đồng gì?',
    1 => 'Xác minh danh tính',
    2 =>
      'Điều khoản ${selectedTemplate == null ? '' : templateShortTitle(selectedTemplate!).toLowerCase()}'
          .trim(),
    3 => 'Xem lại trước khi ký',
    4 => 'Gửi lời mời',
    _ => 'Hoàn tất',
  };

  void _syncFlowActive() {
    final notifier = widget.flowActive;
    if (notifier == null) return;
    final active = stage > 0 || picking;
    if (notifier.value != active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) notifier.value = stage > 0 || picking;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncFlowActive();
    if (_vaultWasOpened && !vaultReady) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const FlowHeader(
            title: 'Kho đã khóa',
            subtitle: 'Nội dung bản nháp được ẩn. Mở kho để tiếp tục; danh tính và consent sẽ đọc lại.',
          ),
          FilledButton(
            onPressed: widget.onUnlockVault,
            child: const Text('Mở khóa để tiếp tục bản nháp'),
          ),
        ],
      );
    }
    if (stage == 0 && !_showPicker) {
      return widget.homeBuilder!(context, (template) {
        cameFromPicker = false;
        selectTemplate(template);
      });
    }
    final palette = AppPalette.of(context);
    final list = ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        if (stage <= 3) ...[
          FlowProgress(
            current: stage.clamp(0, 3),
            labels: const [
              'Mẫu hợp đồng',
              'Thông tin của bạn',
              'Điều khoản',
              'Xem lại',
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
        ],
        Text(_stepTitle, style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: AppSpacing.md),
        if (busy) const LinearProgressIndicator(),
        if (message.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          flowMessage(message, messageTone),
        ],
        if (stage > 0 &&
            stage < 4 &&
            selectedTemplate != null &&
            widget.onSaveForm != null) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  vaultReady
                      ? 'Bản nháp tự lưu khi chỉnh sửa.'
                      : 'Kho chưa mở: bản nháp chỉ ở trong tab.',
                  style: TextStyle(fontSize: 12, color: palette.muted),
                ),
              ),
              TextButton.icon(
                onPressed: busy ? null : saveForm,
                icon: const Icon(Icons.save_outlined, size: 18),
                label: const Text('Lưu bản nháp'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        if (stage == 0) _templatePicker(),
        if (stage == 1) _identityStep(),
        if (stage == 2) _detailsStep(),
        if (stage == 3) _reviewStep(),
        if (stage == 4) _shareStep(),
        if (stage == 5) _completedStep(),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.homeBuilder != null && stage < 4)
          _FlowTopBar(
            title: 'Tạo hợp đồng',
            onBack: () {
              if (!_handleBack()) setState(() => picking = false);
            },
          ),
        Expanded(child: list),
        if (stage == 0)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: FilledButton(
                onPressed: pickedTemplate == null
                    ? null
                    : () {
                        cameFromPicker = widget.homeBuilder != null;
                        selectTemplate(pickedTemplate!);
                      },
                child: const Text('Tiếp tục'),
              ),
            ),
          ),
      ],
    );
  }

  Widget _templatePicker() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.onPrepared != null) ...[
        Text('Vai trò của bạn', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: AppSpacing.sm),
        _RoleSegmented(
          value: creatorRole,
          templateId: pickedTemplate?.id,
          onChanged: (role) => setState(() {
            creatorRole = role;
            identityA = null;
            profileA = null;
          }),
        ),
        const SizedBox(height: AppSpacing.lg),
      ],
      for (final template in orderedTemplates()) ...[
        _TemplateOption(
          template: template,
          selected: pickedTemplate?.id == template.id,
          onTap: () => setState(() => pickedTemplate = template),
        ),
        const SizedBox(height: AppSpacing.md),
      ],
    ],
  );

  Widget _identityStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      IdentityVerifyCard(
        title:
            'Xác minh ${creatorRole.label} · ${creatorRole.businessLabel(selectedTemplate!.id)}',
        identityService: identityService,
        isMock: identityService.isMock,
        consent: identityConsent,
        onConsentChanged: (value) => setState(() => identityConsent = value),
        busy: busy,
        onVerify: () => readIdentity(),
        onCancel: identityService.cancel,
        actionLabel: identityService.isMock
            ? 'Quét CCCD mô phỏng (${creatorRole.label})'
            : 'Quét CCCD / Hộ chiếu → chip NFC (${creatorRole.label})',
      ),
      const SizedBox(height: AppSpacing.xs),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: () => setState(() {
            stage = 0;
            selectedTemplate = null;
            reviewDraft = null;
            identityA = null;
            profileA = null;
            message = '';
          }),
          child: const Text('← Chọn lại mẫu'),
        ),
      ),
    ],
  );

  Widget _detailsStep() {
    controllers.putIfAbsent('paymentReference', TextEditingController.new);
    return Form(
      key: formKey,
      child: Column(
        children: [
          SectionCard(
            title:
                '${creatorRole.label} · ${creatorRole.businessLabel(selectedTemplate!.id)}',
            icon: Icons.badge_outlined,
            child: IdentitySummary(
              identity: identityA!.toJson(),
              role:
                  '${creatorRole.label} · ${creatorRole.businessLabel(selectedTemplate!.id)}',
            ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: selectedTemplate!.title,
            icon: switch (selectedTemplate!.kind) {
              ContractKind.loan => Icons.payments_outlined,
              ContractKind.lease => Icons.home_work_outlined,
              ContractKind.settlement => Icons.task_alt_outlined,
              ContractKind.deposit => Icons.handshake_outlined,
            },
            child: Column(
              children: [
                if (widget.onPrepared != null &&
                    creatorRole == PartyRole.partyB) ...[
                  const TrustNotice(
                    title: 'B chỉ soạn điều khoản của đề xuất',
                    message: 'Bạn không cần nhập danh tính hoặc tài khoản của A. Sau lời mời, A tự nhập thông tin, bổ sung tài khoản và ký trước; bạn kiểm tra bản cuối rồi ký.',
                  ),
                  // A floating label paints above the input border; without
                  // this gap it overlapped the notice.
                  const SizedBox(height: AppSpacing.lg),
                ],
                for (final field in selectedTemplate!.fields) ...[
                  _fieldInput(field),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (widget.onPrepared == null || creatorRole == PartyRole.partyA)
            SectionCard(
              title: 'Tài khoản nhận tiền và VietQR',
              icon: Icons.qr_code_2,
              child: Column(
                children: [
                  TrustNotice(
                    tone: AppTone.info,
                    title: 'Chiều chuyển tiền',
                    message: switch (selectedTemplate!.kind) {
                      ContractKind.loan => 'Bên A là bên cho vay, giải ngân khoản vay cho Bên B. Bên B thanh toán khoản vay vào tài khoản của Bên A.',
                      ContractKind.lease => 'Bên B là bên thuê, chuyển tiền kỳ đầu vào tài khoản của Bên A (bên cho thuê).',
                      ContractKind.settlement => 'Bên B là bên thanh toán tất toán/hoàn trả, chuyển tiền vào tài khoản của Bên A.',
                      ContractKind.deposit => 'Bên B là bên đặt cọc, chuyển tiền đặt cọc vào tài khoản của Bên A.',
                    },
                  ),
                  const SizedBox(height: 14),
                  BankPickerFormField(
                    controller: controllers['bankBin']!,
                    validator: validator.validateBankBin,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: controllers['accountNumber'],
                    decoration: const InputDecoration(
                      labelText: 'Số tài khoản nhận tiền',
                      helperText:
                          '4–19 ký tự chữ hoặc số, không có khoảng trắng.',
                    ),
                    keyboardType: TextInputType.visiblePassword,
                    textInputAction: TextInputAction.next,
                    autocorrect: false,
                    enableSuggestions: false,
                    maxLength: 19,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp('[0-9A-Za-z]')),
                    ],
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    validator: validator.validateAccountNumber,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: controllers['accountName'],
                    decoration: const InputDecoration(
                      labelText: 'Tên chủ tài khoản',
                      helperText: 'Ghi đúng như trong app ngân hàng, ví dụ NGUYEN VAN AN.',
                    ),
                    textCapitalization: TextCapitalization.characters,
                    textInputAction: TextInputAction.done,
                    maxLength: 70,
                    autovalidateMode: AutovalidateMode.onUserInteraction,
                    validator: validator.validateAccountName,
                  ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          AgreementPhotoPickerCard(
            attachments: attachments,
            enabled: !busy,
            onChanged: (next) => setState(() => attachments = next),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => setState(() => stage = 1),
                  child: const Text('Quay lại'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed: validateDetails,
                  child: const Text('Tiếp tục xem lại'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _fieldInput(ContractFieldSpec field) {
    final controller = controllers[field.key]!;
    String? check(String? value) =>
        validator.validateField(selectedTemplate!, field, value);
    // Optional fields say so in their helper; required is the default.
    final label = field.label;
    switch (field.kind) {
      case FieldKind.money:
        return MoneyFormField(
          controller: controller,
          label: label,
          helper: field.helper,
          validator: (value) {
            final own = check(value);
            if (own != null) return own;
            // Cross-field rule shown inline as soon as both amounts exist.
            if (field.key == 'depositAmount' &&
                validator.validateBusinessRules(selectedTemplate!, fields) !=
                    null) {
              return 'Không được lớn hơn tổng giá trị giao dịch';
            }
            return null;
          },
        );
      case FieldKind.date:
        final (first, last) = validator.dateBounds(field.key);
        return DateFormField(
          controller: controller,
          label: label,
          helper: field.helper,
          firstDate: first,
          lastDate: last,
          validator: (value) {
            final own = check(value);
            if (own != null ||
                (field.key != 'dueDate' && field.key != 'leaseEndDate')) {
              return own;
            }
            return validator.validateBusinessRules(selectedTemplate!, fields);
          },
        );
      case FieldKind.percent:
        return TextFormField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textInputAction: TextInputAction.next,
          inputFormatters: const [PercentInputFormatter()],
          autovalidateMode: AutovalidateMode.onUserInteraction,
          decoration: InputDecoration(
            labelText: label,
            helperText: field.helper,
            suffixText: '%/năm',
          ),
          validator: check,
        );
      case FieldKind.text:
        return TextFormField(
          controller: controller,
          minLines: field.multiline ? 2 : 1,
          maxLines: field.multiline ? 5 : 1,
          maxLength: field.maxLength,
          keyboardType: field.multiline
              ? TextInputType.multiline
              : TextInputType.text,
          textInputAction: field.multiline
              ? TextInputAction.newline
              : TextInputAction.next,
          textCapitalization: TextCapitalization.sentences,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          decoration: InputDecoration(
            labelText: label,
            hintText: field.hint,
            helperText: field.helper,
          ),
          validator: check,
        );
    }
  }

  void _openFullTerms() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (sheet) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.9,
      builder: (sheet, controller) => ListView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
        children: [
          Text(
            'Toàn văn hợp đồng',
            style: Theme.of(sheet).textTheme.headlineSmall,
          ),
          const SizedBox(height: AppSpacing.md),
          SelectableText(
            reviewDraft!.terms,
            style: const TextStyle(fontSize: 14, height: 1.6),
          ),
        ],
      ),
    ),
  );

  Widget _reviewStep() {
    final palette = AppPalette.of(context);
    final draft = reviewDraft!;
    Widget row(String label, Widget value) => Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.divider)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 4,
            child: Text(
              label,
              style: TextStyle(fontSize: 13, color: palette.muted),
            ),
          ),
          Expanded(flex: 6, child: value),
        ],
      ),
    );
    TextStyle strong([double size = 14]) => TextStyle(
      fontSize: size,
      fontWeight: FontWeight.w700,
      color: palette.ink,
    );
    final proposal = widget.onPrepared != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          decoration: BoxDecoration(
            borderRadius: AppRadius.card,
            border: Border.all(color: palette.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              row(
                'Mẫu hợp đồng',
                Text(draft.title, textAlign: TextAlign.end, style: strong()),
              ),
              row(
                'Vai trò của bạn',
                Text(
                  '${creatorRole.label} · ${creatorRole.businessLabel(draft.templateId)}',
                  textAlign: TextAlign.end,
                  style: strong(),
                ),
              ),
              if (identityA != null &&
                  identityA!.documentNumberMasked.isNotEmpty)
                row(
                  'Giấy tờ của bạn',
                  Text(
                    identityA!.documentNumberMasked,
                    textAlign: TextAlign.end,
                    style: strong().copyWith(fontFamily: AppFonts.mono),
                  ),
                ),
              row(
                'Số tiền',
                Text(
                  DisplayFormatters.vnd(draft.amountVnd)
                      .replaceAll(' VNĐ', '₫'),
                  textAlign: TextAlign.end,
                  style: strong(15).copyWith(fontFamily: AppFonts.mono),
                ),
              ),
              if (identityA != null) ...[
                const SizedBox(height: 10),
                const MaskedIdNote(),
              ],
              const SizedBox(height: 12),
              Text(
                'Thông tin chuyển khoản sẽ được khóa',
                style: TextStyle(fontSize: 13, color: palette.muted),
              ),
              const SizedBox(height: 4),
              SelectableText(
                creatorRole == PartyRole.partyB && proposal
                    ? 'A sẽ tự cung cấp danh tính và tài khoản nhận tiền sau khi được mời. A ký trước; bạn kiểm tra bản cuối rồi ký.'
                    : PaymentDetails.fromDraft(draft).copyText,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: palette.body,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        InkWell(
          borderRadius: AppRadius.large,
          onTap: _openFullTerms,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: palette.fill,
                    borderRadius: AppRadius.medium,
                  ),
                  child: Icon(Icons.description_outlined, color: palette.ink),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Đọc toàn văn hợp đồng', style: strong(15)),
                      Text(
                        '${draft.terms.split('\n').where((l) => l.trim().isNotEmpty).length} đoạn · đọc trước khi khóa',
                        style: TextStyle(fontSize: 13, color: palette.muted),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: palette.muted),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        CheckboxListTile(
          value: confirmedReview,
          onChanged: (value) =>
              setState(() => confirmedReview = value ?? false),
          contentPadding: EdgeInsets.zero,
          title: Text(
            proposal
                ? 'Tôi đã đọc và đồng ý gửi bản đề xuất; chữ ký là bước riêng sau khi A duyệt.'
                : 'Tôi đã đọc, thông tin đúng và đồng ý khóa nội dung này.',
            style: const TextStyle(fontSize: 14),
          ),
          controlAffinity: ListTileControlAffinity.leading,
        ),
        const SizedBox(height: AppSpacing.sm),
        TrustNotice(
          title: proposal
              ? 'Đây là đề xuất, chưa ký'
              : 'Sau bước này, mọi sửa đổi phải tạo hợp đồng mới.',
          message: proposal
              ? 'A kiểm tra và có thể sửa tài khoản nhận trước khi khóa. Hai bên xem lại bản đã khóa và đọc danh tính khi ký. B luôn chuyển cho A.'
              : 'Chữ ký demo ràng buộc nội dung, vai trò và danh tính mô phỏng; không xác thực CCCD thật.',
        ),
        const SizedBox(height: AppSpacing.xl),
        FilledButton(
          onPressed: busy || !confirmedReview ? null : confirmAndCreateSession,
          child: Text(proposal ? 'Tạo đề xuất và lưu hồ sơ' : 'Khóa và ký'),
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            TextButton(
              onPressed: () => setState(() => stage = 2),
              child: const Text('Chỉnh sửa'),
            ),
            TextButton(
              onPressed: busy
                  ? null
                  : () => setState(() {
                      identityA = null;
                      reviewDraft = null;
                      confirmedReview = false;
                      identityConsent = false;
                      ceremonyId = createIdentityNonce();
                      stage = 1;
                    }),
              child: Text(
                identityService.isManual
                    ? 'Sửa thông tin cá nhân'
                    : 'Đọc lại danh tính',
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _shareStep() {
    final draft = session!.draft;
    final bSigned = session!.partyB != null;
    final transferSent = session!.state == AgreementState.awaitingReceipt;
    return Column(
      children: [
        SectionCard(
          title: 'Gửi link ký cho Bên B',
          icon: Icons.link,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Link chứa capability và khóa giải mã. Chỉ gửi trực tiếp cho Bên B.',
              ),
              if (expiresAt != null) ...[
                const SizedBox(height: 6),
                Text(
                  'Phiên hết hạn: ${DisplayFormatters.dateTime(expiresAt!)}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
              const SizedBox(height: 8),
              TextFormField(
                key: ValueKey(inviteUrl),
                initialValue: inviteUrl,
                readOnly: true,
                maxLines: null,
                decoration: const InputDecoration(border: InputBorder.none),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: copyInvite,
                icon: const Icon(Icons.copy),
                label: const Text('Sao chép link mời'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        PaymentQrCard(draft: draft),
        const SizedBox(height: 16),
        SectionCard(
          title: 'Trạng thái Bên B',
          icon: bSigned ? Icons.check_circle : Icons.hourglass_top,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _StatusLine(
                done: bSigned,
                text: bSigned
                    ? 'Bên B đã dùng danh tính mock và ký digest'
                    : 'Chờ Bên B đọc, dùng danh tính mock và ký',
              ),
              _StatusLine(
                done: transferSent,
                text: transferSent
                    ? 'Bên B báo đã chuyển khoản'
                    : 'Chờ Bên B chuyển khoản',
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: busy ? null : refresh,
                icon: const Icon(Icons.refresh),
                label: const Text('Làm mới trạng thái'),
              ),
            ],
          ),
        ),
        if (transferSent) ...[
          const SizedBox(height: 16),
          SectionCard(
            title: 'A xác nhận tiền thực tế',
            icon: Icons.account_balance,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Mở app ngân hàng và kiểm tra đã nhận đủ '
                  '${DisplayFormatters.vnd(draft.amountVnd)}, đúng nội dung và người gửi. '
                  'CivilTrust không kết nối ngân hàng.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controllers['paymentReference'],
                  decoration: const InputDecoration(
                    labelText: 'Mã giao dịch hoặc ghi chú xác nhận',
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: busy ? null : finalize,
                  icon: const Icon(Icons.verified),
                  label: Text(
                    'Tôi xác nhận đã nhận đủ ${DisplayFormatters.vnd(draft.amountVnd)}',
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _completedStep() => SectionCard(
    child: Column(
      children: [
        CircleAvatar(
          radius: 26,
          backgroundColor: AppTone.success.bg(context),
          child: Icon(
            Icons.check,
            size: 28,
            color: AppTone.success.fg(context),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          'Hồ sơ đã được tạo',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        Text(
          sctVerification == null
              ? 'PDF cuối đã được đóng băng. ZIP hiện chưa có SCT.'
              : 'PDF cuối đã được đóng băng. '
                    '${sctVerificationDetail(sctVerification!)}',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        SelectableText(
          'Hash PDF: ${bundle!.evidence.documentHash}',
          textAlign: TextAlign.center,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
        ),
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            const Chip(
              avatar: Icon(Icons.check_circle_outline, size: 18),
              label: Text('PDF hash đã tính'),
            ),
            Chip(
              avatar: Icon(
                sctVerification == null
                    ? Icons.cloud_off
                    : sctVerification!.isValid
                    ? Icons.verified
                    : Icons.receipt_long,
                size: 18,
              ),
              label: Text(
                sctVerification == null
                    ? 'Chưa có SCT'
                    : sctVerificationLabel(sctVerification!),
              ),
            ),
            Chip(
              avatar: const Icon(Icons.schedule, size: 18),
              label: Text(
                notaryStatus == null
                    ? 'On-chain chưa kiểm tra'
                    : 'Service: $notaryStatus · chưa tự kiểm',
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: busy || !widget.config.notaryEnabled
              ? null
              : refreshNotaryStatus,
          icon: const Icon(Icons.sync),
          label: const Text('Kiểm tra trạng thái Notary'),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: () => exportBundleWithOptionalPassword(
            context,
            baseName: 'civiltrust-${session!.draft.id}',
            zipBytes: bundle!.zip,
          ),
          icon: const Icon(Icons.download),
          label: const Text('Xuất hồ sơ (ZIP / có mật khẩu)'),
        ),
        TextButton(onPressed: reset, child: const Text('Tạo hợp đồng khác')),
      ],
    ),
  );
}

/// Back arrow + title, as the Figma flow app bar ("← Tạo hợp đồng").
class _FlowTopBar extends StatelessWidget {
  const _FlowTopBar({required this.title, required this.onBack});
  final String title;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 56,
    child: Row(
      children: [
        const SizedBox(width: 4),
        IconButton(
          tooltip: 'Quay lại',
          onPressed: onBack,
          icon: const Icon(Icons.arrow_back),
        ),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: AppPalette.of(context).ink,
            ),
          ),
        ),
      ],
    ),
  );
}

/// Figma segmented control: ink pill on a fill track.
class _RoleSegmented extends StatelessWidget {
  const _RoleSegmented({
    required this.value,
    required this.onChanged,
    this.templateId,
  });
  final PartyRole value;
  final ValueChanged<PartyRole> onChanged;
  final String? templateId;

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
          for (final role in PartyRole.values)
            Expanded(
              child: Semantics(
                button: true,
                selected: role == value,
                child: Material(
                  color: role == value ? palette.ink : Colors.transparent,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    onTap: () => onChanged(role),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                            vertical: 6,
                          ),
                          child: Text(
                            '${templateId != null ? role.businessLabel(templateId!) : (role == PartyRole.partyA ? 'Nhận tiền' : 'Chuyển tiền')} · ${role.label}',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: role == value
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
            ),
        ],
      ),
    );
  }
}

/// Figma "Option" card: icon tile, title + description, radio on the right.
class _TemplateOption extends StatelessWidget {
  const _TemplateOption({
    required this.template,
    required this.selected,
    required this.onTap,
  });
  final ContractTemplate template;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: template.title,
      child: Material(
        color: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.card,
          side: BorderSide(
            color: selected ? palette.ink : palette.line,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: InkWell(
          customBorder: RoundedRectangleBorder(borderRadius: AppRadius.card),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: selected ? AppColors.signal : palette.fill,
                    borderRadius: AppRadius.medium,
                  ),
                  child: Icon(
                    templateIcon(template),
                    size: 22,
                    color: selected ? AppColors.ink : palette.ink,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        template.kind == ContractKind.settlement
                            ? 'Tất toán / hoàn trả'
                            : templateShortTitle(template),
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: palette.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        template.subtitle,
                        style: TextStyle(fontSize: 13, color: palette.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                _Radio(selected: selected),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Radio extends StatelessWidget {
  const _Radio({required this.selected});
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? palette.ink : Colors.transparent,
        border: Border.all(
          color: selected ? palette.ink : palette.muted,
          width: 1.5,
        ),
      ),
      child: selected
          ? Center(
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: palette.surface,
                ),
              ),
            )
          : null,
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.done, required this.text});
  final bool done;
  final String text;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(
      done ? Icons.check_circle : Icons.radio_button_unchecked,
      color: done
          ? AppPalette.of(context).signalText
          : AppPalette.of(context).muted,
    ),
    title: Text(text),
  );
}
