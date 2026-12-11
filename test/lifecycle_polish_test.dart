import 'package:civiltrust_app/app/civiltrust_app.dart';
import 'package:civiltrust_app/core/crypto/hash_service.dart';
import 'package:civiltrust_app/core/encoding/encoding_utils.dart';
import 'package:civiltrust_app/core/models/agreement.dart';
import 'package:civiltrust_app/core/models/identity_evidence.dart';
import 'package:civiltrust_app/core/models/party_role.dart';
import 'package:civiltrust_app/core/models/party_signature.dart';
import 'package:civiltrust_app/features/agreements/agreement_validator.dart';
import 'package:civiltrust_app/features/agreements/contract_template_service.dart';
import 'package:civiltrust_app/features/identity/identity_context.dart';
import 'package:civiltrust_app/features/identity/identity_service.dart';
import 'package:civiltrust_app/features/payment/payment_details.dart';
import 'package:civiltrust_app/features/signing/mock_party_signer.dart';
import 'package:civiltrust_app/features/signing/signing_context.dart';
import 'package:civiltrust_app/features/workspace/payer_proposal.dart';
import 'package:civiltrust_app/features/workspace/workflow_engine.dart';
import 'package:civiltrust_app/features/workspace/workflow_event.dart';
import 'package:civiltrust_app/features/workspace/workflow_rules.dart';
import 'package:civiltrust_app/features/workspace/workflow_validation.dart';
import 'package:civiltrust_app/ui/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/self_declared_identity.dart';

void main() {
  const hash = HashService();
  final signer = MockPartySigner();
  final manual = IdentityService.forMode(IdentityMode.manual);

  Future<PartySignature> signParty(
    SigningSession session,
    PartyRole role,
    WorkflowKey key,
    dynamic profile,
  ) async {
    final evidence = await manual.identify(
      context: IdentityContext.create(
        ceremonyId: session.draft.fields['identityCeremonyId']!,
        role: role.name,
      ),
      consent: true,
      profile: profile,
    );
    final json = Map<String, dynamic>.from(evidence.toJson());
    json['attributes'] = {
      ...evidence.attributes,
      'workspaceActionKey': await key.publicKey,
    };
    return signer.sign(
      role: role.name,
      digest: hexToBytes(hash.canonicalObjectHash(session.draft.toJson())),
      identity: IdentityEvidence.fromJson(json),
      context: SigningContext.fromDraft(session.draft),
    );
  }

  test('mutual cancel: reject restores pre-cancel state, accept closes', () async {
    final keyA = await WorkflowKey.create();
    final keyB = await WorkflowKey.create();
    final profileA = syntheticProfile(syntheticPartyA);
    final id = '0123456789abcdef0123456789abcdef';
    final ceremonyId = createIdentityNonce();
    final draft = AgreementDraft(
      id: id,
      title: 'Hợp đồng thuê nhà',
      terms: 'Synthetic lease terms',
      amountVnd: 5000000,
      createdAt: DateTime.utc(2026, 12, 8),
      templateId: 'lease-v1',
      fields: {
        'workflowProfile': WorkflowRules.profile,
        'creatorRole': 'partyA',
        'payerRole': 'partyB',
        'payeeRole': 'partyA',
        'revision': '1',
        'identityCeremonyId': ceremonyId,
        'signingProtocol': SigningContext.protocol,
        'bankBin': '970436',
        'accountNumber': '000000000001',
        'accountName': 'NGUYEN VAN AN',
        'paymentQrProfile': PaymentDetails.profile,
        'paymentPurpose': PaymentDetails.purposeFor(id),
      },
    );

    var session = SigningSession(draft: draft, state: AgreementState.draft);
    session = await WorkflowEngine.apply(
      session,
      PartyRole.partyA,
      keyA,
      WorkflowAction.approve,
    );
    final sigA = await signParty(session, PartyRole.partyA, keyA, profileA);
    session = await WorkflowEngine.apply(
      session,
      PartyRole.partyA,
      keyA,
      WorkflowAction.sign,
      signature: sigA,
    );
    expect(session.state, AgreementState.partyASigned);

    // Party A requests cancel -> partyASigned -> cancelRequested
    session = await WorkflowEngine.apply(
      session,
      PartyRole.partyA,
      keyA,
      WorkflowAction.requestCancel,
      response: {'action': 'requestCancel', 'by': 'partyA', 'note': 'Đổi kế hoạch'},
    );
    expect(session.state, AgreementState.cancelRequested);
    await validateWorkflow(session, hash, signer);

    // Self-accept or self-reject is blocked
    await expectLater(
      WorkflowEngine.apply(
        session,
        PartyRole.partyA,
        keyA,
        WorkflowAction.acceptCancel,
        response: {'action': 'acceptCancel', 'by': 'partyA', 'note': ''},
      ),
      throwsFormatException,
    );

    // Party B rejects cancel -> restores exact partyASigned state
    session = await WorkflowEngine.apply(
      session,
      PartyRole.partyB,
      keyB,
      WorkflowAction.rejectCancel,
      response: {'action': 'rejectCancel', 'by': 'partyB', 'note': ''},
    );
    expect(session.state, AgreementState.partyASigned);
    await validateWorkflow(session, hash, signer);

    // Party B later requests cancel -> Party A accepts -> cancelled
    session = await WorkflowEngine.apply(
      session,
      PartyRole.partyB,
      keyB,
      WorkflowAction.requestCancel,
      response: {'action': 'requestCancel', 'by': 'partyB', 'note': 'Không thuê nữa'},
    );
    expect(session.state, AgreementState.cancelRequested);
    session = await WorkflowEngine.apply(
      session,
      PartyRole.partyA,
      keyA,
      WorkflowAction.acceptCancel,
      response: {'action': 'acceptCancel', 'by': 'partyA', 'note': ''},
    );
    expect(session.state, AgreementState.cancelled);
    await validateWorkflow(session, hash, signer);
  });

  test('payer-proposal: payment issue allows B transfer resubmit and A confirm', () async {
    final keyA = await WorkflowKey.create();
    final keyB = await WorkflowKey.create();
    final profileA = syntheticProfile(syntheticPartyA);
    final profileB = syntheticProfile(syntheticPartyB);
    final id = 'fedcba9876543210fedcba9876543210';
    final ceremonyId = createIdentityNonce();
    final baseDraft = AgreementDraft(
      id: id,
      title: 'Biên bản tất toán / hoàn trả',
      terms: 'Settlement terms',
      amountVnd: 2000000,
      createdAt: DateTime.utc(2026, 12, 8),
      templateId: 'settlement-v1',
      fields: {
        'workflowProfile': WorkflowRules.payerProfile,
        'creatorRole': 'partyB',
        'payerRole': 'partyB',
        'payeeRole': 'partyA',
        'revision': '1',
        'identityCeremonyId': ceremonyId,
        'signingProtocol': SigningContext.protocol,
        'paymentQrProfile': PaymentDetails.profile,
        'paymentPurpose': PaymentDetails.purposeFor(id),
      },
    );
    final evidenceA = await manual.identify(
      context: IdentityContext.create(
        ceremonyId: ceremonyId,
        role: 'partyA',
      ),
      consent: true,
      profile: profileA,
    );
    final approvedDraft = AgreementDraft(
      id: id,
      title: baseDraft.title,
      terms: baseDraft.terms,
      amountVnd: baseDraft.amountVnd,
      createdAt: baseDraft.createdAt,
      templateId: baseDraft.templateId,
      fields: {
        ...baseDraft.fields,
        ...recipientIdentity(evidenceA),
        'proposalDigest': proposalTermsDigest(baseDraft),
        'bankBin': '970436',
        'accountNumber': '000000000001',
        'accountName': 'NGUYEN VAN AN',
      },
    );
    var session = SigningSession(draft: approvedDraft, state: AgreementState.draft);
    session = await WorkflowEngine.apply(session, PartyRole.partyA, keyA, WorkflowAction.approve);
    final sigA = await signParty(session, PartyRole.partyA, keyA, profileA);
    session = await WorkflowEngine.apply(session, PartyRole.partyA, keyA, WorkflowAction.sign, signature: sigA);
    final sigB = await signParty(session, PartyRole.partyB, keyB, profileB);
    session = await WorkflowEngine.apply(session, PartyRole.partyB, keyB, WorkflowAction.sign, signature: sigB);

    session = await WorkflowEngine.apply(
      session,
      PartyRole.partyB,
      keyB,
      WorkflowAction.reportTransfer,
      transfer: TransferEvidence.create(agreementId: id, reference: 'REF-WRONG'),
    );
    session = await WorkflowEngine.apply(
      session,
      PartyRole.partyA,
      keyA,
      WorkflowAction.reportIssue,
      response: {'action': 'reportIssue', 'by': 'partyA', 'note': 'Sai mã giao dịch'},
    );
    expect(session.state, AgreementState.awaitingReceipt);

    // B resubmits with corrected reference
    session = await WorkflowEngine.apply(
      session,
      PartyRole.partyB,
      keyB,
      WorkflowAction.reportTransfer,
      paymentReference: 'REF-CORRECT',
      transfer: TransferEvidence.create(agreementId: id, reference: 'REF-CORRECT'),
    );
    expect(session.pastTransfers, hasLength(1));
    expect(session.transfer!['reference'], 'REF-CORRECT');

    session = await WorkflowEngine.apply(
      session,
      PartyRole.partyA,
      keyA,
      WorkflowAction.confirmReceived,
      paymentReference: 'Đã nhận REF-CORRECT',
    );
    expect(session.state, AgreementState.paymentConfirmed);
    await validateWorkflow(session, hash, signer, requireBoth: true);
  });

  test('lease-v1 and settlement-v1 templates validate and render', () async {
    final validator = AgreementValidator(clock: () => DateTime(2026, 12, 8));
    final templates = ContractTemplateService();
    final identity = await manual.identify(
      context: IdentityContext.create(
        ceremonyId: createIdentityNonce(),
        role: 'partyA',
      ),
      consent: true,
      profile: syntheticProfile(syntheticPartyA),
    );

    expect(
      validator.validateBusinessRules(ContractTemplateService.lease, {
        'leaseStartDate': '10/12/2026',
        'leaseEndDate': '10/12/2026',
      }),
      contains('sau ngày bắt đầu'),
    );
    expect(
      validator.validateBusinessRules(ContractTemplateService.lease, {
        'leaseStartDate': '10/12/2026',
        'leaseEndDate': '10/12/2027',
      }),
      isNull,
    );

    final leaseReview = templates.renderReview(
      template: ContractTemplateService.lease,
      partyA: identity,
      fields: const {
        'propertyAddress': 'Số 5 ngõ 10, Cầu Giấy, Hà Nội',
        'propertyDescription': 'Phòng 302 khép kín có điều hòa',
        'monthlyRent': '4500000',
        'initialPaymentAmount': '9000000',
        'leaseStartDate': '10/12/2026',
        'leaseEndDate': '10/12/2027',
        'paymentDueDay': 'Ngày 01-05 hàng tháng',
        'utilitiesTerms': 'Thanh toán theo chỉ số thực tế hàng tháng.',
        'terminationTerms': 'Báo trước ít nhất 30 ngày bằng văn bản.',
      },
    );
    expect(leaseReview, contains('BÊN A (BÊN CHO THUÊ)'));
    expect(leaseReview, contains('9.000.000 VNĐ'));

    final settlementReview = templates.renderReview(
      template: ContractTemplateService.settlement,
      partyA: identity,
      fields: const {
        'referenceCode': 'CT-1234ABCD',
        'settlementReason': 'Hoàn trả toàn bộ khoản vay',
        'settlementAmount': '5000000',
        'settlementDate': '15/12/2026',
        'releaseTerms': 'Hai bên xác nhận hoàn thành nghĩa vụ.',
      },
    );
    expect(settlementReview, contains('CT-1234ABCD'));
    expect(settlementReview, contains('5.000.000 VNĐ'));
  });

  testWidgets('dark theme builds and theme toggle switches cleanly', (tester) async {
    await tester.pumpWidget(const CivilTrustApp());
    await tester.pumpAndSettle();
    expect(buildDarkAppTheme().brightness, Brightness.dark);

    // Theme lives in the "Thêm" sheet (Figma M1), opened from Hồ sơ.
    await tester.tap(find.text('Hồ sơ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Thêm'));
    await tester.pumpAndSettle();
    final toggle = find.byIcon(Icons.brightness_auto_outlined);
    expect(toggle, findsOneWidget);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.dark_mode_outlined), findsOneWidget);
  });
}
