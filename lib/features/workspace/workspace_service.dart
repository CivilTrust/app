import '../agreements/agreement_validator.dart';
import '../../core/crypto/hash_service.dart';
import '../../core/encoding/encoding_utils.dart';
import '../../core/models/agreement.dart';
import '../../core/models/identity_evidence.dart';
import '../../core/models/identity_profile.dart';
import '../../core/models/party_role.dart';
import '../../core/models/party_signature.dart';
import '../../core/config/environment_check.dart';
import '../identity/identity_context.dart';
import '../identity/identity_service.dart';
import '../sessions/session_models.dart';
import '../signing/mock_party_signer.dart';
import '../signing/session_validator.dart';
import '../signing/signing_context.dart';
import 'agreement_vault.dart';
import 'workflow_engine.dart';
import 'workflow_event.dart';
import 'workflow_rules.dart';
import 'payer_proposal.dart';
import 'workspace_repository.dart';

class WorkspaceService {
  WorkspaceService(this.vault, this.repository);
  final AgreementVault vault;
  final WorkspaceRepository repository;
  final validator = SessionValidator(const HashService(), MockPartySigner());

  Map<String, dynamic> record(String localId) {
    // Copy only the requested record; reading the whole vault per call is O(size).
    final direct = vault.recordById(localId);
    if (direct != null) return direct;
    return vault.records.firstWhere(
      (r) => r['localId'] == localId,
      orElse: () => throw StateError('Không có hồ sơ trong kho đã mở.'),
    );
  }

  SigningSession session(Map<String, dynamic> record) =>
      SigningSession.fromJson(
        Map<String, dynamic>.from(record['session'] as Map),
      );

  /// Self-declared details this device's user confirmed for one agreement.
  /// Stored only inside the encrypted vault record; reused at signing so the
  /// salted commitment matches the one frozen into the draft.
  IdentityProfile? identityProfileOf(Map<String, dynamic> record) {
    final raw = record['identityProfile'];
    if (raw is! Map) return null;
    try {
      return IdentityProfile.fromJson(Map<String, dynamic>.from(raw));
    } catch (_) {
      return null;
    }
  }

  Future<void> setIdentityProfile(String id, IdentityProfile profile) async {
    final local = record(id);
    await vault.put(id, {...local, 'identityProfile': profile.toJson()});
  }

  Future<Map<String, dynamic>> create(
    AgreementDraft draft, {
    String? formId,
    IdentityProfile? identityProfile,
  }) async {
    if (!vault.unlocked) throw StateError('Mở kho trước khi tạo phiên.');
    if (formId != null) {
      final existing = vault.records
          .where((r) => r['sourceFormId'] == formId)
          .firstOrNull;
      if (existing != null) {
        final id = existing['localId'] as String;
        return existing['version'] == 0 ? resumeCreation(id) : sync(id);
      }
    }
    final role = WorkflowRules.creator(draft);
    final state = SigningSession(draft: draft, state: AgreementState.draft);
    await validator.validate(state);
    final id = createIdentityNonce(), actionKey = await WorkflowKey.create();
    final saved = <String, dynamic>{
      'localId': '$id:${role.name}',
      'sessionId': id,
      'role': role.name,
      'isOwner': true,
      'token': createIdentityNonce(),
      'participantToken': createIdentityNonce(),
      'key': createIdentityNonce(),
      'actionSeed': base64UrlNoPadding(actionKey.seed),
      'version': 0,
      'session': state.toJson(),
      'finalized': false,
      'endpoint': repository.baseUrl,
      'sourceFormId': ?formId,
      if (identityProfile != null) 'identityProfile': identityProfile.toJson(),
      if (WorkflowRules.isPayerProposal(draft))
        'proposalTermsHash': proposalTermsDigest(draft),
    };
    await vault.put(saved['localId'] as String, saved);
    await repository.create(saved);
    return sync(saved['localId'] as String);
  }

  Future<Map<String, dynamic>> resumeCreation(String id) async {
    final saved = record(id);
    _checkEndpoint(saved);
    if (saved['version'] != 0 || saved['isOwner'] != true) {
      throw StateError('Không phải yêu cầu tạo đang chờ.');
    }
    await repository.create(saved);
    return sync(id);
  }

  Future<Map<String, dynamic>> join(SessionCapabilities invitation) async {
    if (!vault.unlocked) throw StateError('Mở kho trước khi tham gia.');
    if (invitation.isOwner ||
        !{
          WorkflowRules.profile,
          WorkflowRules.payerProfile,
        }.contains(invitation.workflowProfile)) {
      throw const FormatException('Không phải lời mời workflow mới.');
    }
    final key = await WorkflowKey.create();
    final candidate = <String, dynamic>{
      'sessionId': invitation.sessionId,
      'token': invitation.token,
      'key': base64UrlNoPadding(invitation.encryptionKey),
      'isOwner': false,
      'actionSeed': base64UrlNoPadding(key.seed),
    };
    final snapshot = await repository.read(candidate);
    await validator.validate(snapshot.session);
    final id = '${invitation.sessionId}:${snapshot.role.name}';
    final existing = vault.records.where((r) => r['localId'] == id).firstOrNull;
    if (existing != null) return sync(id);
    final saved = {
      ...candidate,
      'localId': id,
      'role': snapshot.role.name,
      'endpoint': repository.baseUrl,
    };
    await _saveSnapshot(saved, snapshot);
    return record(id);
  }

  Future<void> _saveSnapshot(
    Map<String, dynamic> local,
    WorkspaceSnapshot snapshot,
  ) async {
    if (local['session'] is Map) {
      final cached = session(local);
      if (cached.draft.id != snapshot.session.draft.id ||
          (cached.frozenDigest != null &&
              cached.frozenDigest != snapshot.session.frozenDigest) ||
          cached.events.length > snapshot.session.events.length ||
          canonicalJson(cached.events) !=
              canonicalJson(
                snapshot.session.events.take(cached.events.length).toList(),
              )) {
        throw const FormatException(
          'Snapshot không nối tiếp lịch sử hợp đồng; giữ nguyên bản đã lưu.',
        );
      }
    }
    if (WorkflowRules.isPayerProposal(snapshot.session.draft) &&
        local['proposalTermsHash'] != null &&
        local['proposalTermsHash'] !=
            proposalTermsDigest(snapshot.session.draft)) {
      throw const FormatException(
        'Điều khoản B đề xuất đã thay đổi; không nhận snapshot này.',
      );
    }
    final key = WorkflowKey(
      base64UrlDecodeNoPadding(local['actionSeed'] as String),
    );
    final registered = snapshot.keys[snapshot.role.name];
    await vault.put(local['localId'] as String, {
      ...local,
      'role': snapshot.role.name,
      'session': snapshot.session.toJson(),
      'version': snapshot.version,
      'expiresAt': snapshot.expiresAt.toIso8601String(),
      'lastSyncedAt': DateTime.now().toUtc().toIso8601String(),
      'finalized': snapshot.finalized,
      'pending': null,
      'registeredKeys': snapshot.keys,
      'readOnly': registered != null && registered != await key.publicKey,
      if (WorkflowRules.isPayerProposal(snapshot.session.draft))
        'proposalTermsHash':
            local['proposalTermsHash'] ??
            proposalTermsDigest(snapshot.session.draft),
      'signedArtifactReady': snapshot.signedArtifactReady,
      if (snapshot.transferReportedAt != null ||
          local['transferReportedAt'] != null)
        'transferReportedAt':
            snapshot.transferReportedAt?.toUtc().toIso8601String() ??
            local['transferReportedAt'],
    });
  }

  Future<Map<String, dynamic>> sync(String id) async {
    final local = record(id);
    _checkEndpoint(local);
    final snapshot = await repository.read(local);
    await validator.validate(snapshot.session);
    if (snapshot.version < (local['version'] as int) ||
        snapshot.role.name != local['role']) {
      throw const FormatException(
        'Server trả snapshot cũ hoặc sai vai trò; giữ nguyên bản cục bộ.',
      );
    }
    await _saveSnapshot(local, snapshot);
    return record(id);
  }

  void _checkEndpoint(Map<String, dynamic> record) {
    if (record['endpoint'] != repository.baseUrl) {
      throw StateError(
        'Hồ sơ thuộc coordinator khác. Không gửi capability tới URL khác; cần xác nhận cấu hình/migration với nhóm.',
      );
    }
  }

  void ensureEndpoint(Map<String, dynamic> record) => _checkEndpoint(record);

  Future<void> migrateToConfiguredEndpoint(
    String id, {
    required bool confirmed,
  }) async {
    if (!confirmed) {
      throw StateError(
        'Cần xác nhận rõ coordinator mới trước khi gửi capability.',
      );
    }
    final uri = Uri.tryParse(repository.baseUrl);
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.scheme != 'https' && !isLoopback(uri.host))) {
      throw StateError('Coordinator mới phải HTTPS hoặc localhost phát triển.');
    }
    final local = record(id);
    final snapshot = await repository.read(local);
    await validator.validate(snapshot.session);
    final cached = session(local);
    if (snapshot.version < (local['version'] as int) ||
        snapshot.role.name != local['role'] ||
        snapshot.session.draft.id != cached.draft.id ||
        (cached.frozenDigest != null &&
            snapshot.session.frozenDigest != cached.frozenDigest)) {
      throw const FormatException(
        'Coordinator mới không có đúng hồ sơ hoặc trả bản cũ. Chưa đổi endpoint.',
      );
    }
    await _saveSnapshot({...local, 'endpoint': repository.baseUrl}, snapshot);
  }

  String invite(Map<String, dynamic> local) {
    if (local['isOwner'] != true) {
      throw StateError('Chỉ người tạo có lời mời đối tác.');
    }
    return SessionCapabilities(
      sessionId: local['sessionId'] as String,
      token: local['participantToken'] as String,
      encryptionKey: base64UrlDecodeNoPadding(local['key'] as String),
      isOwner: false,
      workflowProfile: session(local).draft.fields['workflowProfile'],
    ).toInviteFragment();
  }

  Future<Map<String, dynamic>> act(
    String id,
    WorkflowAction action, {
    IdentityService? identityService,
    bool consent = false,
    Map<String, String>? bankFields,
    String? paymentReference,
    List<int>? attachment,
    String? responseNote,
    IdentityEvidence? recipientEvidence,
  }) async {
    final local = record(id);
    _checkEndpoint(local);
    if (local['readOnly'] == true) {
      throw StateError(
        'Thiếu khóa hành động gốc. Nhập gói khôi phục từ thiết bị đã thao tác; vẫn có thể xem hồ sơ.',
      );
    }
    if (local['pending'] != null) {
      throw StateError(
        'Có thao tác chưa xác nhận. Hãy làm mới để kiểm trạng thái trước.',
      );
    }
    if (local['version'] == 0 || local['finalized'] == true) {
      throw StateError('Phiên chưa được tạo hoặc đã đóng.');
    }
    var current = session(local);
    final role = PartyRole.values.byName(local['role'] as String);
    final hasPendingIssue = current.response?['action'] == 'reportIssue';
    WorkflowRules.next(
      current.state,
      role,
      WorkflowRules.creator(current.draft),
      action,
      payerProposal: WorkflowRules.isPayerProposal(current.draft),
      hasPendingIssue: hasPendingIssue,
      previousState: current.state == AgreementState.cancelRequested
          ? WorkflowRules.stateBeforeCancel(current)
          : null,
      cancelRequestedBy: WorkflowRules.cancelRequester(current),
    );
    final key = WorkflowKey(
      base64UrlDecodeNoPadding(local['actionSeed'] as String),
    );
    final payerProposal = WorkflowRules.isPayerProposal(current.draft);
    if (payerProposal &&
        action == WorkflowAction.reportTransfer &&
        local['signedArtifactReady'] != true) {
      throw StateError(
        'Lưu/công bố bản hợp đồng đã ký trước khi báo chuyển tiền.',
      );
    }
    if (action == WorkflowAction.escalateUnconfirmed) {
      final remaining = WorkflowRules.remainingDisputeCooldown(
        current,
        transferReportedAt: DateTime.tryParse(
          local['transferReportedAt']?.toString() ?? '',
        ),
      );
      if (remaining > Duration.zero) {
        final mins = remaining.inMinutes + 1;
        throw StateError(
          'Vui lòng chờ thêm $mins phút (đủ 10 phút sau khi báo chuyển) để mở đối soát.',
        );
      }
      if (attachment == null && current.transfer?['attachment'] == null) {
        throw StateError(
          'Cần tải lên ảnh/PDF chứng từ chuyển khoản để mở đối soát.',
        );
      }
    }
    if (action == WorkflowAction.abandon) {
      final remaining = WorkflowRules.remainingAbandonCooldown(
        current,
        actor: role,
        bothSignedAt: DateTime.tryParse(
          local['bothSignedAt']?.toString() ?? '',
        ),
      );
      if (remaining > Duration.zero) {
        final mins = remaining.inMinutes + 1;
        throw StateError(
          'Vui lòng chờ thêm $mins phút để Bên B có thời gian chuyển khoản trước khi hủy.',
        );
      }
    }
    Map<String, String> identityFields = {};
    if (payerProposal && action == WorkflowAction.approve) {
      if (!consent || identityService == null) {
        throw StateError(
          'A cần xác nhận thông tin cá nhân trước khi khóa bản cuối.',
        );
      }
      final identity =
          recipientEvidence ??
          await identityService.identify(
            context: IdentityContext.create(
              ceremonyId: current.draft.fields['identityCeremonyId']!,
              role: role.name,
            ),
            consent: consent,
            profile: identityProfileOf(local),
          );
      if (!identity.acceptedForSigning ||
          identity.context?.role != 'partyA' ||
          identity.context?.ceremonyId !=
              current.draft.fields['identityCeremonyId'] ||
          identity.context?.isValidAt(DateTime.now().toUtc()) != true) {
        throw const FormatException(
          'Thông tin của A chưa sẵn sàng hoặc đã hết hạn; hãy xác nhận lại.',
        );
      }
      identityFields = recipientIdentity(identity);
    }
    if (action == WorkflowAction.approve &&
        (bankFields != null || payerProposal)) {
      final draft = current.draft;
      current = SigningSession(
        state: AgreementState.draft,
        draft: AgreementDraft(
          id: draft.id,
          title: draft.title,
          terms: draft.terms,
          amountVnd: draft.amountVnd,
          createdAt: draft.createdAt,
          templateId: draft.templateId,
          fields: {
            ...draft.fields,
            ...identityFields,
            if (payerProposal) 'proposalDigest': proposalTermsDigest(draft),
            for (final name in ['bankBin', 'accountNumber', 'accountName'])
              name: bankFields?[name]?.trim() ?? draft.fields[name] ?? '',
          },
        ),
      );
    }
    await validator.validate(current);
    PartySignature? signature;
    if (action == WorkflowAction.sign) {
      if (!consent || identityService == null) {
        throw StateError(
          'Cần xác nhận thông tin cá nhân và đồng ý ký đúng nội dung đang hiển thị.',
        );
      }
      final identity = await identityService.identify(
        context: IdentityContext.create(
          ceremonyId: current.draft.fields['identityCeremonyId']!,
          role: role.name,
        ),
        consent: consent,
        profile: identityProfileOf(local),
      );
      final ageError = const AgreementValidator().signerAgeError(
        identity.attributes['dateOfBirth']?.toString(),
      );
      if (ageError != null) throw StateError(ageError);
      final json = Map<String, dynamic>.from(identity.toJson());
      json['attributes'] = {
        ...identity.attributes,
        'workspaceActionKey': await key.publicKey,
      };
      final counterparty = role == PartyRole.partyA
          ? current.partyB
          : current.partyA;
      if (counterparty != null &&
          hasSamePartyCardTag(counterparty.identity, json)) {
        throw const FormatException(
          'Bên A và Bên B không thể sử dụng cùng một CCCD / Hộ chiếu.',
        );
      }
      if (role == WorkflowRules.creator(current.draft) &&
          current.draft.fields['creatorIdentityCommitment'] !=
              identity.identityCommitment) {
        throw const FormatException(
          'Danh tính người tạo thay đổi. Cần tạo đề xuất mới, không ký lên thông tin cũ.',
        );
      }
      if (payerProposal &&
          role == PartyRole.partyA &&
          current.draft.fields['partyAIdentityCommitment'] !=
              identity.identityCommitment) {
        throw const FormatException(
          'Danh tính A khác bản đã khóa. Cần đề xuất mới.',
        );
      }
      signature = await MockPartySigner().sign(
        role: role.name,
        digest: hexToBytes(
          const HashService().canonicalObjectHash(current.draft.toJson()),
        ),
        identity: IdentityEvidence.fromJson(json),
        context: SigningContext.fromDraft(current.draft),
      );
    }
    final next = await WorkflowEngine.apply(
      current,
      role,
      key,
      action,
      signature: signature,
      paymentReference: paymentReference,
      transfer:
          ((payerProposal && action == WorkflowAction.reportTransfer) ||
              (action == WorkflowAction.escalateUnconfirmed &&
                  attachment != null))
          ? TransferEvidence.create(
              agreementId: current.draft.id,
              reference: paymentReference?.trim().isNotEmpty == true
                  ? paymentReference!
                  : (responseNote?.trim() ?? ''),
              bytes: attachment,
            )
          : null,
      response:
          {
            WorkflowAction.requestChanges,
            WorkflowAction.decline,
            WorkflowAction.reportIssue,
            WorkflowAction.escalateUnconfirmed,
            WorkflowAction.requestCancel,
            WorkflowAction.acceptCancel,
            WorkflowAction.rejectCancel,
            WorkflowAction.abandon,
          }.contains(action)
          ? {
              'action': action.name,
              'by': role.name,
              'note': responseNote?.trim() ?? '',
            }
          : null,
    );
    await validator.validate(next);
    await _mutate(local, next, action.name);
    if (action == WorkflowAction.reportTransfer &&
        record(id)['transferReportedAt'] == null) {
      await vault.put(id, {
        ...record(id),
        'transferReportedAt': DateTime.now().toUtc().toIso8601String(),
      });
    }
    return record(id);
  }

  Future<void> publishSigned(String id, Map<String, Object?> archive) async {
    final local = record(id);
    _checkEndpoint(local);
    final current = session(local);
    if (!WorkflowRules.isPayerProposal(current.draft) ||
        local['role'] != 'partyB' ||
        current.state != AgreementState.bothSigned ||
        local['pending'] != null) {
      throw StateError(
        'B công bố bản nguyên gốc sau khi đủ hai chữ ký; hãy làm mới nếu có thao tác chờ.',
      );
    }
    final box = await repository.cipher.encrypt(
      archive,
      base64UrlDecodeNoPadding(local['key'] as String),
    );
    await _mutate(
      local,
      current,
      'publishSignedArtifact',
      artifact: box.toJson(),
    );
  }

  Future<void> _mutate(
    Map<String, dynamic> local,
    SigningSession next,
    String action, {
    Map<String, Object?>? artifact,
  }) async {
    final id = local['localId'] as String;
    // Persist the exact signed intent before network I/O. On ambiguous failure
    // require explicit refresh/review, never automatically re-sign.
    await vault.put(id, {
      ...local,
      'pending': {'action': action, 'session': next.toJson()},
    });
    await repository.apply(local, next, action, encryptedArtifact: artifact);
    await sync(id);
  }

  Future<void> publish(String id, Map<String, Object?> archive) async {
    final local = record(id);
    _checkEndpoint(local);
    final current = session(local);
    if (local['role'] != 'partyA' ||
        current.state != AgreementState.paymentConfirmed ||
        local['readOnly'] == true) {
      throw StateError('Chỉ A được xuất hồ sơ sau khi xác nhận nhận tiền.');
    }
    await validator.validate(current, requirePartyB: true);
    final box = await repository.cipher.encrypt(
      archive,
      base64UrlDecodeNoPadding(local['key'] as String),
    );
    await _mutate(local, current, 'publishArtifact', artifact: box.toJson());
  }
}
