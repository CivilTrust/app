import '../../core/models/agreement.dart';
import '../../core/models/party_role.dart';

enum WorkflowAction {
  approve,
  sign,
  reportTransfer,
  escalateUnconfirmed,
  confirmReceived,
  requestChanges,
  decline,
  reportIssue,
  requestCancel,
  acceptCancel,
  rejectCancel,
  abandon,
}

class WorkflowRules {
  static const profile = 'creator-independent/1';
  static const payerProfile = 'payer-proposal/1';
  static const disputeCooldown = Duration(minutes: 10);
  static const abandonGrace = Duration(minutes: 10);

  /// Returns how long Party B must still wait before escalating an unconfirmed
  /// transfer (`escalateUnconfirmed`), or [Duration.zero] once 10 minutes have
  /// passed since [reportTransfer].
  static Duration remainingDisputeCooldown(
    SigningSession session, {
    DateTime? transferReportedAt,
    DateTime? now,
  }) {
    final reported =
        transferReportedAt ??
        DateTime.tryParse(session.transfer?['reportedAt']?.toString() ?? '');
    if (reported == null) return disputeCooldown;
    final elapsed = (now ?? DateTime.now()).toUtc().difference(
      reported.toUtc(),
    );
    if (elapsed >= disputeCooldown) return Duration.zero;
    return disputeCooldown - elapsed;
  }

  /// Returns how long [actor] must wait before unilaterally abandoning an
  /// agreement before transfer. Immediate (`Duration.zero`) in `draft`,
  /// partial-signature states, or for Payer `partyB` in `bothSigned`;
  /// Recipient `partyA` waits [abandonGrace] (10 minutes) after `bothSigned`
  /// so `partyB` has time to transfer and report.
  static Duration remainingAbandonCooldown(
    SigningSession session, {
    required PartyRole actor,
    DateTime? bothSignedAt,
    DateTime? now,
  }) {
    final effective = session.state == AgreementState.cancelRequested
        ? stateBeforeCancel(session)
        : session.state;
    if (effective != AgreementState.bothSigned || actor == PartyRole.partyB) {
      return Duration.zero;
    }
    final signedA = session.partyA?.signedAt;
    final signedB = session.partyB?.signedAt;
    final fallbackSigned = signedA != null && signedB != null
        ? (signedA.isAfter(signedB) ? signedA : signedB)
        : (signedA ?? signedB);
    final lockedAt = bothSignedAt ?? fallbackSigned;
    if (lockedAt == null) return abandonGrace;
    final elapsed = (now ?? DateTime.now()).toUtc().difference(
      lockedAt.toUtc(),
    );
    if (elapsed >= abandonGrace) return Duration.zero;
    return abandonGrace - elapsed;
  }
  static bool isPayerProposal(AgreementDraft draft) =>
      draft.fields['workflowProfile'] == payerProfile;
  static bool supports(AgreementDraft draft) =>
      {profile, payerProfile}.contains(draft.fields['workflowProfile']);
  static PartyRole firstSigner(AgreementDraft draft) =>
      isPayerProposal(draft) ? PartyRole.partyA : creator(draft);
  static PartyRole creator(AgreementDraft draft) {
    if (!supports(draft)) {
      throw const FormatException('Unknown workflow profile');
    }
    return PartyRole.values.byName(draft.fields['creatorRole']!);
  }

  /// Derives the pre-cancellation signing state deterministically from signatures.
  static AgreementState stateBeforeCancel(SigningSession session) {
    if (session.partyA != null && session.partyB != null) {
      return AgreementState.bothSigned;
    }
    if (session.partyA != null) return AgreementState.partyASigned;
    if (session.partyB != null) return AgreementState.partyBSigned;
    return AgreementState.contentFrozen;
  }

  static PartyRole? cancelRequester(SigningSession session) {
    if (session.state != AgreementState.cancelRequested) return null;
    final by = session.response?['by']?.toString();
    if (by == PartyRole.partyA.name) return PartyRole.partyA;
    if (by == PartyRole.partyB.name) return PartyRole.partyB;
    return null;
  }

  /// Business roles never follow the transport owner flag. Money is B -> A.
  static AgreementState next(
    AgreementState state,
    PartyRole actor,
    PartyRole creatorRole,
    WorkflowAction action, {
    bool payerProposal = false,
    bool hasPendingIssue = false,
    AgreementState? previousState,
    PartyRole? cancelRequestedBy,
  }) {
    final first = payerProposal ? PartyRole.partyA : creatorRole;
    switch (action) {
      case WorkflowAction.approve:
        if (state == AgreementState.draft && actor == PartyRole.partyA) {
          return AgreementState.contentFrozen;
        }
      case WorkflowAction.sign:
        if (state == AgreementState.contentFrozen && actor == first) {
          return actor == PartyRole.partyA
              ? AgreementState.partyASigned
              : AgreementState.partyBSigned;
        }
        if ((state == AgreementState.partyASigned &&
                first == PartyRole.partyA &&
                actor == PartyRole.partyB) ||
            (state == AgreementState.partyBSigned &&
                first == PartyRole.partyB &&
                actor == PartyRole.partyA)) {
          return AgreementState.bothSigned;
        }
      case WorkflowAction.reportTransfer:
        if (actor == PartyRole.partyB &&
            (state == AgreementState.bothSigned ||
                (payerProposal &&
                    state == AgreementState.awaitingReceipt &&
                    hasPendingIssue))) {
          return AgreementState.awaitingReceipt;
        }
      case WorkflowAction.escalateUnconfirmed:
        if (state == AgreementState.awaitingReceipt &&
            actor == PartyRole.partyB) {
          return AgreementState.paymentDisputed;
        }
      case WorkflowAction.confirmReceived:
        if ((state == AgreementState.awaitingReceipt ||
                state == AgreementState.paymentDisputed) &&
            actor == PartyRole.partyA) {
          return AgreementState.paymentConfirmed;
        }
      case WorkflowAction.requestChanges:
      case WorkflowAction.decline:
        if (payerProposal &&
            state == AgreementState.draft &&
            actor == PartyRole.partyA) {
          return action == WorkflowAction.decline
              ? AgreementState.declined
              : AgreementState.changesRequested;
        }
      case WorkflowAction.reportIssue:
        if (payerProposal &&
            state == AgreementState.awaitingReceipt &&
            !hasPendingIssue &&
            actor == PartyRole.partyA) {
          return state;
        }
      case WorkflowAction.requestCancel:
        if (const {
          AgreementState.contentFrozen,
          AgreementState.partyASigned,
          AgreementState.partyBSigned,
          AgreementState.bothSigned,
        }.contains(state)) {
          return AgreementState.cancelRequested;
        }
      case WorkflowAction.acceptCancel:
        if (state == AgreementState.cancelRequested &&
            (cancelRequestedBy == null || cancelRequestedBy != actor)) {
          return AgreementState.cancelled;
        }
      case WorkflowAction.rejectCancel:
        if (state == AgreementState.cancelRequested &&
            (cancelRequestedBy == null || cancelRequestedBy != actor)) {
          return previousState ?? AgreementState.contentFrozen;
        }
      case WorkflowAction.abandon:
        final preState = state == AgreementState.cancelRequested
            ? (previousState ?? AgreementState.contentFrozen)
            : state;
        if (preState == AgreementState.draft && actor == creatorRole) {
          return AgreementState.abandoned;
        }
        if (const {
          AgreementState.contentFrozen,
          AgreementState.partyASigned,
          AgreementState.partyBSigned,
          AgreementState.bothSigned,
        }.contains(preState)) {
          return AgreementState.abandoned;
        }
    }
    throw const FormatException(
      'Hành động không đúng vai trò hoặc trạng thái.',
    );
  }

  static String status(SigningSession session) => switch (session.state) {
    AgreementState.draft =>
      isPayerProposal(session.draft)
          ? 'Đề xuất của B — chờ A nhập thông tin và bổ sung tài khoản'
          : 'Đề xuất — chờ A xác nhận thông tin nhận tiền',
    AgreementState.contentFrozen =>
      'Đã khóa — chờ ${firstSigner(session.draft).label} ký trước',
    AgreementState.partyASigned => 'A đã ký — chờ B ký',
    AgreementState.partyBSigned =>
      supports(session.draft) && creator(session.draft) == PartyRole.partyB
          ? 'B đã ký — chờ A ký'
          : 'Đã đủ chữ ký',
    AgreementState.bothSigned => 'Đủ hai chữ ký — chờ B báo chuyển',
    AgreementState.awaitingReceipt =>
      session.response?['action'] == 'reportIssue'
          ? 'A báo chưa thấy tiền/có sai lệch — B có thể gửi lại thông tin chuyển khoản'
          : 'B đã báo chuyển — chờ A xác nhận',
    AgreementState.paymentDisputed =>
      'B đã chuyển nhưng A chưa xác nhận (đã khóa bằng chứng đối soát)',
    AgreementState.paymentConfirmed => 'A tự xác nhận nhận tiền',
    AgreementState.changesRequested =>
      'A đề nghị chỉnh sửa — cần đề xuất thay thế',
    AgreementState.declined => 'A đã từ chối đề xuất',
    AgreementState.cancelRequested =>
      '${cancelRequester(session)?.label ?? 'Một bên'} đề nghị hủy thỏa thuận — chờ bên kia xác nhận',
    AgreementState.cancelled => 'Hai bên đã đồng thuận hủy thỏa thuận',
    AgreementState.abandoned => 'Đã hủy / rút thỏa thuận trước khi chuyển tiền',
    _ => 'Hồ sơ bằng chứng',
  };
}
