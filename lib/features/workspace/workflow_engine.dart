import '../../core/crypto/hash_service.dart';
import '../../core/models/agreement.dart';
import '../../core/models/party_role.dart';
import '../../core/models/party_signature.dart';
import 'workflow_event.dart';
import 'workflow_rules.dart';

class WorkflowEngine {
  static const hash = HashService();
  static Future<SigningSession> apply(
    SigningSession current,
    PartyRole role,
    WorkflowKey key,
    WorkflowAction action, {
    PartySignature? signature,
    String? paymentReference,
    Map<String, dynamic>? transfer,
    Map<String, dynamic>? response,
  }) async {
    final hasPendingIssue = current.response?['action'] == 'reportIssue';
    final cancelBy = WorkflowRules.cancelRequester(current);
    final previousState = current.state == AgreementState.cancelRequested
        ? WorkflowRules.stateBeforeCancel(current)
        : null;
    final state = WorkflowRules.next(
      current.state,
      role,
      WorkflowRules.creator(current.draft),
      action,
      payerProposal: WorkflowRules.isPayerProposal(current.draft),
      hasPendingIssue: hasPendingIssue,
      previousState: previousState,
      cancelRequestedBy: cancelBy,
    );
    final payment = action == WorkflowAction.confirmReceived
        ? PaymentReceipt(
            confirmedByPartyA: true,
            confirmedAt: DateTime.now().toUtc(),
            reference: paymentReference?.trim().isNotEmpty == true
                ? paymentReference!.trim()
                : 'A tự xác nhận; chưa được ngân hàng kiểm chứng',
          )
        : current.payment;
    final nextResponse = action == WorkflowAction.reportTransfer
        ? (current.response?['action'] == 'reportIssue'
              ? {'action': 'transferResubmitted', 'by': role.name, 'note': paymentReference?.trim() ?? 'Đã gửi lại thông tin chuyển khoản'}
              : current.response)
        : response ?? current.response;
    final pastTransfers = [
      ...current.pastTransfers,
      if (transfer != null && current.transfer != null) current.transfer!,
    ];
    final recordedResponse = action == WorkflowAction.reportTransfer &&
            current.response?['action'] == 'reportIssue'
        ? nextResponse
        : response;
    final pastResponses = [
      ...current.pastResponses,
      if (recordedResponse != null && current.response != null)
        current.response!,
    ];
    final digest = hash.canonicalObjectHash(current.draft.toJson());
    final body = <String, dynamic>{
      'domain': 'civiltrust-workflow-event/1',
      'agreementId': current.draft.id,
      'draftDigest': digest,
      'role': role.name,
      'action': action.name,
      'previous': current.events.isEmpty
          ? ''
          : workflowEventHash(current.events.last),
      'detailsHash': action == WorkflowAction.sign
          ? hash.canonicalObjectHash(signature!.toJson())
          : action == WorkflowAction.confirmReceived
          ? hash.canonicalObjectHash(payment!.toJson())
          : action == WorkflowAction.reportTransfer && transfer != null
          ? hash.canonicalObjectHash(transfer)
          : action == WorkflowAction.escalateUnconfirmed && transfer != null
          ? hash.canonicalObjectHash({
              'response': recordedResponse,
              'transfer': transfer,
            })
          : recordedResponse != null
          ? hash.canonicalObjectHash(recordedResponse)
          : '',
    };
    final event = <String, dynamic>{
      'body': body,
      'publicKey': await key.publicKey,
      'signature': await key.sign(body),
    };
    return current.copyWith(
      state: state,
      frozenDigest: action == WorkflowAction.approve
          ? digest
          : current.frozenDigest,
      partyA: role == PartyRole.partyA ? signature : null,
      partyB: role == PartyRole.partyB ? signature : null,
      payment: payment,
      transfer: transfer,
      response: nextResponse,
      pastTransfers: pastTransfers,
      pastResponses: pastResponses,
      events: [...current.events, event],
    );
  }
}
