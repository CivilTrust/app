import '../../core/crypto/hash_service.dart';
import '../../core/encoding/encoding_utils.dart';
import '../../core/models/agreement.dart';
import '../../core/models/identity_profile.dart';
import '../../core/models/party_role.dart';
import '../payment/payment_details.dart';
import '../signing/party_signer.dart';
import '../signing/signing_context.dart';
import 'workflow_event.dart';
import 'workflow_rules.dart';
import 'payer_proposal.dart';

Future<void> validateWorkflow(
  SigningSession session,
  HashService hash,
  PartySigner signer, {
  bool requireBoth = false,
}) async {
  final creator = WorkflowRules.creator(session.draft);
  final fields = session.draft.fields;
  if (fields['payerRole'] != 'partyB' ||
      fields['payeeRole'] != 'partyA' ||
      fields['signingProtocol'] != SigningContext.protocol ||
      int.tryParse(fields['revision'] ?? '') == null) {
    throw const FormatException('Workflow metadata không hợp lệ.');
  }
  final payer = WorkflowRules.isPayerProposal(session.draft);
  if (payer && creator != PartyRole.partyB) {
    throw const FormatException('Profile đề xuất B chỉ dành cho B tạo.');
  }
  if (!payer ||
      session.events.any((e) => (e['body'] as Map)['action'] == 'approve')) {
    PaymentDetails.fromDraft(session.draft);
  }
  if (payer &&
      session.events.any((e) => (e['body'] as Map)['action'] == 'approve') &&
      (fields['partyAIdentityCommitment']?.isNotEmpty != true ||
          fields['partyAIdentitySummary']?.isNotEmpty != true ||
          fields['proposalDigest'] != proposalTermsDigest(session.draft))) {
    throw const FormatException(
      'Thiếu danh tính A hoặc điều khoản đề xuất đã bị sửa.',
    );
  }
  final digest = hash.canonicalObjectHash(session.draft.toJson());
  var state = AgreementState.draft;
  var previous = '';
  final signatures = {'partyA': session.partyA, 'partyB': session.partyB};
  final signedRoles = <String>{};
  final allTransfers = [
    ...session.pastTransfers,
    if (session.transfer != null) session.transfer!,
  ];
  final allResponses = [
    ...session.pastResponses,
    if (session.response != null) session.response!,
  ];
  var transferIndex = 0;
  var responseIndex = 0;
  var hasPendingIssue = false;
  AgreementState? preCancelState;
  PartyRole? cancelBy;

  if (session.events.length > 16) {
    throw const FormatException('Quá nhiều workflow event.');
  }
  for (final event in session.events) {
    final body = Map<String, dynamic>.from(event['body'] as Map);
    final action = WorkflowAction.values.byName(body['action'] as String);
    final role = PartyRole.values.byName(body['role'] as String);
    final key = event['publicKey'] as String;
    var detailsHash = '';
    if (action == WorkflowAction.sign) {
      final signature = signatures[role.name];
      if (signature == null) {
        throw const FormatException('Chữ ký workflow không hợp lệ (missing).');
      }
      String? failReason;
      if (signature.schemaVersion != 2) {
        failReason = 'schemaVersion=${signature.schemaVersion}';
      } else if (signature.role != role.name) {
        failReason = 'role=${signature.role}!=${role.name}';
      } else if (signature.signedDigest != digest) {
        failReason = 'signedDigest';
      } else if (signature.envelope?['agreementId'] != session.draft.id) {
        failReason = 'agreementId';
      } else if (signature.envelope?['ceremonyId'] !=
          fields['identityCeremonyId']) {
        failReason = 'ceremonyId';
      } else if (!await signer.verify(signature)) {
        failReason = 'verify(${signature.algorithm})';
      }
      if (failReason != null) {
        throw FormatException('Chữ ký workflow không hợp lệ ($failReason).');
      }
      detailsHash = hash.canonicalObjectHash(signature.toJson());
      signedRoles.add(role.name);
    } else if (action == WorkflowAction.confirmReceived) {
      if (session.payment?.confirmedByPartyA != true) {
        throw const FormatException('Thiếu xác nhận của A.');
      }
      detailsHash = hash.canonicalObjectHash(session.payment!.toJson());
    } else if (payer && action == WorkflowAction.reportTransfer) {
      if (transferIndex >= allTransfers.length) {
        throw const FormatException('Thiếu thông báo chuyển khoản của B.');
      }
      final transfer = allTransfers[transferIndex++];
      TransferEvidence.validate(transfer, session.draft.id);
      detailsHash = hash.canonicalObjectHash(transfer);
      if (hasPendingIssue) {
        if (responseIndex >= allResponses.length) {
          throw const FormatException('Thiếu ghi nhận gửi lại của B.');
        }
        allResponses[responseIndex++];
      }
    } else if ({
      WorkflowAction.requestChanges,
      WorkflowAction.decline,
      WorkflowAction.reportIssue,
      WorkflowAction.escalateUnconfirmed,
      WorkflowAction.requestCancel,
      WorkflowAction.acceptCancel,
      WorkflowAction.rejectCancel,
      WorkflowAction.abandon,
    }.contains(action)) {
      if (action == WorkflowAction.requestChanges ||
          action == WorkflowAction.decline ||
          action == WorkflowAction.reportIssue) {
        if (!payer) {
          throw const FormatException('Hành động chỉ dành cho đề xuất B.');
        }
      }
      if (responseIndex < allResponses.length &&
          allResponses[responseIndex]['action'] == action.name) {
        final item = allResponses[responseIndex++];
        final note = item['note'];
        if (note is! String || note.length > 500) {
          throw const FormatException('Ghi chú phản hồi không hợp lệ.');
        }
        if ({
              WorkflowAction.requestChanges,
              WorkflowAction.decline,
              WorkflowAction.reportIssue,
              WorkflowAction.escalateUnconfirmed,
              WorkflowAction.requestCancel,
              WorkflowAction.abandon,
            }.contains(action) &&
            note.trim().isEmpty) {
          throw const FormatException('Thiếu nội dung phản hồi/lý do.');
        }
        if (action == WorkflowAction.escalateUnconfirmed) {
          if (transferIndex < allTransfers.length) {
            final t = allTransfers[transferIndex++];
            TransferEvidence.validate(t, session.draft.id);
            if (t['attachment'] == null) {
              throw const FormatException(
                'Tranh chấp bắt buộc phải kèm ảnh/PDF chứng từ chuyển khoản.',
              );
            }
            detailsHash = hash.canonicalObjectHash({
              'response': item,
              'transfer': t,
            });
          } else {
            final hasPriorProof = allTransfers
                .take(transferIndex)
                .any((t) => t['attachment'] != null);
            if (!hasPriorProof) {
              throw const FormatException(
                'Tranh chấp bắt buộc phải kèm ảnh/PDF chứng từ chuyển khoản.',
              );
            }
            detailsHash = hash.canonicalObjectHash(item);
          }
        } else {
          detailsHash = hash.canonicalObjectHash(item);
        }
      } else if ({
        WorkflowAction.requestChanges,
        WorkflowAction.decline,
        WorkflowAction.reportIssue,
        WorkflowAction.escalateUnconfirmed,
        WorkflowAction.requestCancel,
        WorkflowAction.abandon,
      }.contains(action)) {
        throw const FormatException('Thiếu phản hồi của các bên.');
      }
    }
    final expected = <String, dynamic>{
      'domain': 'civiltrust-workflow-event/1',
      'agreementId': session.draft.id,
      'draftDigest': digest,
      'role': role.name,
      'action': action.name,
      'previous': previous,
      'detailsHash': detailsHash,
    };
    if (canonicalJson(body) != canonicalJson(expected) ||
        event.keys.toSet().difference({
          'body',
          'publicKey',
          'signature',
        }).isNotEmpty ||
        !await WorkflowKey.verify(body, key, event['signature'] as String)) {
      throw const FormatException('Workflow event đã bị thay đổi.');
    }
    final identityKey =
        (signatures[role.name]?.identity['attributes']
            as Map?)?['workspaceActionKey'];
    if (signatures[role.name] != null && identityKey != key) {
      throw const FormatException('Khóa hành động không khớp người ký.');
    }
    final nextState = WorkflowRules.next(
      state,
      role,
      creator,
      action,
      payerProposal: payer,
      hasPendingIssue: hasPendingIssue,
      previousState: preCancelState,
      cancelRequestedBy: cancelBy,
    );
    if (action == WorkflowAction.requestCancel) {
      preCancelState = state;
      cancelBy = role;
    } else if (action == WorkflowAction.acceptCancel ||
        action == WorkflowAction.rejectCancel) {
      preCancelState = null;
      cancelBy = null;
    } else if (action == WorkflowAction.reportIssue) {
      hasPendingIssue = true;
    } else if (action == WorkflowAction.reportTransfer && hasPendingIssue) {
      hasPendingIssue = false;
    }
    state = nextState;
    previous = workflowEventHash(event);
  }
  if (transferIndex != allTransfers.length) {
    throw const FormatException('Thông báo chuyển khoản không khớp event.');
  }
  if (responseIndex != allResponses.length) {
    throw const FormatException('Phản hồi không khớp event.');
  }
  if (payer &&
      session.partyA != null &&
      session.partyA!.identity['identityCommitment'] !=
          fields['partyAIdentityCommitment']) {
    throw const FormatException('Danh tính A thay đổi sau khi khóa.');
  }
  for (final entry in signatures.entries) {
    if ((entry.value != null) != signedRoles.contains(entry.key)) {
      throw const FormatException('Chữ ký thiếu event tương ứng.');
    }
  }
  if (requireBoth && signedRoles.length != 2) {
    throw const FormatException('Chưa đủ hai chữ ký.');
  }
  if (session.partyA != null &&
      session.partyB != null &&
      hasSamePartyCardTag(
        session.partyA!.identity,
        session.partyB!.identity,
      )) {
    throw const FormatException(
      'Bên A và Bên B không thể sử dụng cùng một CCCD / Hộ chiếu.',
    );
  }
  final paid = state == AgreementState.paymentConfirmed;
  if ((session.payment != null) != paid) {
    throw const FormatException('Xác nhận thanh toán không đúng trạng thái.');
  }
  final actual = session.state == AgreementState.committedPendingAnchor && paid
      ? AgreementState.paymentConfirmed
      : session.state;
  if (actual != state ||
      (!{
            AgreementState.draft,
            AgreementState.changesRequested,
            AgreementState.declined,
          }.contains(state) &&
          session.frozenDigest != digest) ||
      (state == AgreementState.draft && session.frozenDigest != null)) {
    throw const FormatException('Trạng thái không khớp chuỗi bằng chứng.');
  }
}
