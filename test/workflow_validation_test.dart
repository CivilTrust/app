import 'package:civiltrust_app/core/crypto/hash_service.dart';
import 'package:civiltrust_app/core/encoding/encoding_utils.dart';
import 'package:civiltrust_app/core/models/agreement.dart';
import 'package:civiltrust_app/core/models/identity_evidence.dart';
import 'package:civiltrust_app/core/models/identity_profile.dart';
import 'package:civiltrust_app/core/models/party_role.dart';
import 'package:civiltrust_app/features/identity/identity_context.dart';
import 'package:civiltrust_app/features/identity/mock_identity_reader.dart';
import 'package:civiltrust_app/features/payment/payment_details.dart';
import 'package:civiltrust_app/features/signing/mock_party_signer.dart';
import 'package:civiltrust_app/features/signing/session_validator.dart';
import 'package:civiltrust_app/features/signing/signing_context.dart';
import 'package:civiltrust_app/features/workspace/workflow_engine.dart';
import 'package:civiltrust_app/features/workspace/workflow_event.dart';
import 'package:civiltrust_app/features/workspace/workflow_rules.dart';
import 'package:flutter_test/flutter_test.dart';

Future<SigningSession> workflowFixture(
  PartyRole creator, {
  bool paid = true,
}) async {
  final ceremony = createIdentityNonce();
  const id = 'synthetic-workflow';
  final draft = AgreementDraft(
    id: id,
    title: 'Synthetic',
    terms: 'Synthetic terms',
    amountVnd: 100000,
    createdAt: DateTime.now().toUtc(),
    fields: {
      'workflowProfile': WorkflowRules.profile,
      'creatorRole': creator.name,
      'payerRole': 'partyB',
      'payeeRole': 'partyA',
      'revision': '1',
      'identityCeremonyId': ceremony,
      'signingProtocol': SigningContext.protocol,
      'bankBin': '970436',
      'accountNumber': '000000000001',
      'accountName': 'SYNTHETIC',
      'paymentQrProfile': PaymentDetails.profile,
      'paymentPurpose': PaymentDetails.purposeFor(id),
    },
  );
  final keys = {
    for (final role in PartyRole.values) role: await WorkflowKey.create(),
  };
  var session = SigningSession(draft: draft, state: AgreementState.draft);
  session = await WorkflowEngine.apply(
    session,
    PartyRole.partyA,
    keys[PartyRole.partyA]!,
    WorkflowAction.approve,
  );
  for (final role in [creator, creator.other]) {
    final raw = await MockIdentityReader().read(role: role.name);
    final identity = IdentityEvidence(
      source: 'mock',
      displayName: raw.displayName,
      documentNumberMasked: raw.documentNumberMasked,
      readAt: DateTime.now().toUtc(),
      chipAuthentication: 'mock',
      identityCommitment: raw.identityCommitment,
      attributes: {
        ...raw.attributes,
        'workspaceActionKey': await keys[role]!.publicKey,
      },
      schemaVersion: 2,
      context: IdentityContext.create(
        ceremonyId: ceremony,
        role: role.name,
        now: DateTime.now().toUtc().subtract(const Duration(seconds: 1)),
      ),
    );
    final signature = await MockPartySigner().sign(
      role: role.name,
      digest: hexToBytes(
        const HashService().canonicalObjectHash(draft.toJson()),
      ),
      identity: identity,
      context: SigningContext.fromDraft(draft),
    );
    session = await WorkflowEngine.apply(
      session,
      role,
      keys[role]!,
      WorkflowAction.sign,
      signature: signature,
    );
  }
  if (paid) {
    session = await WorkflowEngine.apply(
      session,
      PartyRole.partyB,
      keys[PartyRole.partyB]!,
      WorkflowAction.reportTransfer,
    );
    session = await WorkflowEngine.apply(
      session,
      PartyRole.partyA,
      keys[PartyRole.partyA]!,
      WorkflowAction.confirmReceived,
    );
  }
  return session;
}

void main() {
  final validator = SessionValidator(const HashService(), MockPartySigner());
  for (final creator in PartyRole.values) {
    test(
      '${creator.name} full workflow verifies including receipt and archived state',
      () async {
        final session = await workflowFixture(creator);
        await validator.validate(session, requirePartyB: true);
        await validator.validate(
          session.copyWith(state: AgreementState.committedPendingAnchor),
          requirePartyB: true,
        );
        final changed = session.toJson();
        (changed['payment'] as Map)['reference'] = 'ATTACK';
        await expectLater(
          validator.validate(SigningSession.fromJson(changed)),
          throwsFormatException,
        );
      },
    );
  }
  test(
    'cannot forge A confirmation or rewrite events with another action key',
    () async {
      final session = await workflowFixture(PartyRole.partyB);
      final changed = session.toJson();
      final events = (changed['events'] as List);
      events.last = <String, dynamic>{
        ...Map<String, dynamic>.from(events.last as Map),
        'publicKey': await (await WorkflowKey.create()).publicKey,
      };
      await expectLater(
        validator.validate(SigningSession.fromJson(changed)),
        throwsFormatException,
      );
      await expectLater(
        validator.validate(
          session.copyWith(events: session.events.reversed.toList()),
        ),
        throwsA(anything),
      );
    },
  );

  test(
    'B can escalate unconfirmed transfer to paymentDisputed and A cannot cancel',
    () {
      expect(
        WorkflowRules.next(
          AgreementState.awaitingReceipt,
          PartyRole.partyB,
          PartyRole.partyA,
          WorkflowAction.escalateUnconfirmed,
        ),
        AgreementState.paymentDisputed,
      );
      expect(
        () => WorkflowRules.next(
          AgreementState.paymentDisputed,
          PartyRole.partyA,
          PartyRole.partyA,
          WorkflowAction.requestCancel,
        ),
        throwsFormatException,
      );
      expect(
        WorkflowRules.next(
          AgreementState.paymentDisputed,
          PartyRole.partyA,
          PartyRole.partyA,
          WorkflowAction.confirmReceived,
        ),
        AgreementState.paymentConfirmed,
      );
    },
  );

  test(
    'rejects self-contracting when Party A and Party B share the same card tag',
    () {
      final tag1 = ceremonyPartyCardTag('ceremony-1', '001095000001');
      final tag2 = ceremonyPartyCardTag('ceremony-1', '001095000001');
      final otherAgreementTag = ceremonyPartyCardTag('ceremony-2', '001095000001');
      expect(tag1, tag2);
      expect(tag1, isNot(otherAgreementTag));
      expect(
        hasSamePartyCardTag(
          {'attributes': {'partyCardTag': tag1}},
          {'attributes': {'partyCardTag': tag2}},
        ),
        isTrue,
      );
      expect(
        hasSamePartyCardTag(
          {'attributes': {'partyCardTag': tag1}},
          {'attributes': {'partyCardTag': otherAgreementTag}},
        ),
        isFalse,
      );
    },
  );

  test('enforces 10-minute cooldown before B can escalate unconfirmed transfer', () async {
    final session = await workflowFixture(PartyRole.partyA);
    final t0 = DateTime.utc(2026, 12, 11, 1, 0);

    // Unknown transfer timestamp stays locked for full 10-minute cooldown.
    expect(
      WorkflowRules.remainingDisputeCooldown(session, now: t0),
      const Duration(minutes: 10),
    );

    // 4 minutes after transfer -> 6 minutes remaining.
    expect(
      WorkflowRules.remainingDisputeCooldown(
        session,
        transferReportedAt: t0,
        now: t0.add(const Duration(minutes: 4)),
      ),
      const Duration(minutes: 6),
    );

    // At 10 minutes -> unlocked (Duration.zero).
    expect(
      WorkflowRules.remainingDisputeCooldown(
        session,
        transferReportedAt: t0,
        now: t0.add(const Duration(minutes: 10)),
      ),
      Duration.zero,
    );
  });

  test('smart pre-transfer abandon: immediate when incomplete, 10-min grace for A in bothSigned, blocked after transfer', () async {
    final session = await workflowFixture(PartyRole.partyA);
    final t0 = session.partyB!.signedAt;

    // Draft / incomplete signatures -> allowed immediately.
    expect(
      WorkflowRules.next(
        AgreementState.draft,
        PartyRole.partyB,
        PartyRole.partyB,
        WorkflowAction.abandon,
        payerProposal: true,
      ),
      AgreementState.abandoned,
    );
    expect(
      WorkflowRules.next(
        AgreementState.partyASigned,
        PartyRole.partyA,
        PartyRole.partyA,
        WorkflowAction.abandon,
      ),
      AgreementState.abandoned,
    );

    // In bothSigned: B can abandon immediately; A waits 10-minute grace.
    expect(
      WorkflowRules.remainingAbandonCooldown(
        session.copyWith(state: AgreementState.bothSigned),
        actor: PartyRole.partyB,
        now: t0,
      ),
      Duration.zero,
    );
    expect(
      WorkflowRules.remainingAbandonCooldown(
        session.copyWith(state: AgreementState.bothSigned),
        actor: PartyRole.partyA,
        bothSignedAt: t0,
        now: t0.add(const Duration(minutes: 3)),
      ),
      const Duration(minutes: 7),
    );
    expect(
      WorkflowRules.remainingAbandonCooldown(
        session.copyWith(state: AgreementState.bothSigned),
        actor: PartyRole.partyA,
        bothSignedAt: t0,
        now: t0.add(const Duration(minutes: 10)),
      ),
      Duration.zero,
    );

    // Blocked after transfer is reported.
    expect(
      () => WorkflowRules.next(
        AgreementState.awaitingReceipt,
        PartyRole.partyA,
        PartyRole.partyA,
        WorkflowAction.abandon,
      ),
      throwsFormatException,
    );
    expect(
      () => WorkflowRules.next(
        AgreementState.paymentDisputed,
        PartyRole.partyB,
        PartyRole.partyA,
        WorkflowAction.abandon,
      ),
      throwsFormatException,
    );
  });
}
