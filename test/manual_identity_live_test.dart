import 'package:civiltrust_app/core/config/app_config.dart';
import 'package:civiltrust_app/core/crypto/hash_service.dart';
import 'package:civiltrust_app/core/models/agreement.dart';
import 'package:civiltrust_app/core/models/identity_evidence.dart';
import 'package:civiltrust_app/features/artifacts/artifact_service.dart';
import 'package:civiltrust_app/features/identity/identity_context.dart';
import 'package:civiltrust_app/features/identity/identity_service.dart';
import 'package:civiltrust_app/features/payment/payment_details.dart';
import 'package:civiltrust_app/features/sessions/session_models.dart';
import 'package:civiltrust_app/features/signing/signing_context.dart';
import 'package:civiltrust_app/features/workspace/agreement_vault.dart';
import 'package:civiltrust_app/features/workspace/vault_storage.dart';
import 'package:civiltrust_app/features/workspace/workflow_rules.dart';
import 'package:civiltrust_app/features/workspace/workspace_artifacts.dart';
import 'package:civiltrust_app/features/workspace/workspace_repository.dart';
import 'package:civiltrust_app/features/workspace/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;

import 'helpers/self_declared_identity.dart';

/// End-to-end A/B workflow with self-declared identities over a real
/// coordinator (set LIVE_WORKSPACE_URL to a loopback server).
void main() {
  const endpoint = String.fromEnvironment('LIVE_WORKSPACE_URL');

  test(
    'self-declared A and B sign, pay and export over real HTTP',
    () async {
      final ownerVault = AgreementVault(MemoryVaultStorage());
      await ownerVault.unlock('synthetic owner password');
      final peerVault = AgreementVault(MemoryVaultStorage());
      await peerVault.unlock('synthetic peer password');
      final owner = WorkspaceService(ownerVault, WorkspaceRepository(endpoint));
      final peer = WorkspaceService(peerVault, WorkspaceRepository(endpoint));
      final manual = IdentityService.forMode(IdentityMode.manual);
      try {
        final profileA = syntheticProfile();
        final id = createIdentityNonce();
        final draft = AgreementDraft(
          id: id,
          title: 'Synthetic manual identity',
          terms: 'Synthetic terms',
          amountVnd: 100000,
          createdAt: DateTime.now().toUtc(),
          fields: {
            'workflowProfile': WorkflowRules.profile,
            'creatorRole': 'partyA',
            'payerRole': 'partyB',
            'payeeRole': 'partyA',
            'revision': '1',
            'creatorIdentityCommitment': profileA.commitment,
            'identityCeremonyId': createIdentityNonce(),
            'signingProtocol': SigningContext.protocol,
            'bankBin': '970436',
            'accountNumber': '000000000001',
            'accountName': 'SYNTHETIC',
            'paymentQrProfile': PaymentDetails.profile,
            'paymentPurpose': PaymentDetails.purposeFor(id),
          },
        );
        final local = await owner.create(draft, identityProfile: profileA);
        final ownerId = local['localId'] as String;
        expect(owner.identityProfileOf(local)?.commitment, profileA.commitment);
        final joined = await peer.join(
          SessionCapabilities.fromInviteFragment(owner.invite(local)),
        );
        final peerId = joined['localId'] as String;

        await owner.act(ownerId, WorkflowAction.approve);

        // Without a confirmed profile the signer has nothing to bind.
        await peer.sync(peerId);
        await owner.sync(ownerId);
        await expectLater(
          owner.act(
            ownerId,
            WorkflowAction.sign,
            identityService: manual,
            consent: false,
          ),
          throwsStateError,
        );
        await owner.act(
          ownerId,
          WorkflowAction.sign,
          identityService: manual,
          consent: true,
        );

        await peer.sync(peerId);
        await expectLater(
          peer.act(
            peerId,
            WorkflowAction.sign,
            identityService: manual,
            consent: true,
          ),
          throwsA(anything),
          reason: 'B has not confirmed any details yet',
        );
        await peer.sync(peerId);
        await peer.setIdentityProfile(
          peerId,
          syntheticProfile(syntheticPartyB),
        );
        await peer.act(
          peerId,
          WorkflowAction.sign,
          identityService: manual,
          consent: true,
        );
        await peer.act(peerId, WorkflowAction.reportTransfer);
        await owner.sync(ownerId);
        await owner.act(ownerId, WorkflowAction.confirmReceived);

        final session = owner.session(await owner.sync(ownerId));
        expect(session.state, AgreementState.paymentConfirmed);
        for (final signature in [session.partyA!, session.partyB!]) {
          final evidence = IdentityEvidence.fromJson(signature.identity);
          expect(evidence.isSelfDeclared, isTrue);
        }
        expect(
          IdentityEvidence.fromJson(session.partyA!.identity).displayName,
          'NGUYEN VAN AN',
        );

        final artifacts = WorkspaceArtifacts(
          owner,
          AppConfig(
            coordinatorBaseUrl: endpoint,
            notaryBaseUrl: '',
            rpcUrl: '',
            registryContract: '',
            chainId: 421614,
            notaryEnabled: false,
          ),
          artifacts: ArtifactService(
            const HashService(),
            regularFont: () async => pw.Font.helvetica(),
            boldFont: () async => pw.Font.helveticaBold(),
          ),
        );
        final bundle = await artifacts.finalize(ownerId);
        expect(bundle.pdf, isNotEmpty);
        expect(owner.record(ownerId)['finalized'], isTrue);
      } finally {
        manual.dispose();
      }
    },
    skip: endpoint.isEmpty
        ? 'Set LIVE_WORKSPACE_URL for the live HTTP test.'
        : false,
  );

  test(
    'creator cannot sign with details that differ from the proposal',
    () async {
      if (endpoint.isEmpty) return;
      final vault = AgreementVault(MemoryVaultStorage());
      await vault.unlock('synthetic owner password');
      final owner = WorkspaceService(vault, WorkspaceRepository(endpoint));
      final profileA = syntheticProfile();
      final id = createIdentityNonce();
      final local = await owner.create(
        AgreementDraft(
          id: id,
          title: 'Synthetic',
          terms: 'Synthetic terms',
          amountVnd: 100000,
          createdAt: DateTime.now().toUtc(),
          fields: {
            'workflowProfile': WorkflowRules.profile,
            'creatorRole': 'partyA',
            'payerRole': 'partyB',
            'payeeRole': 'partyA',
            'revision': '1',
            'creatorIdentityCommitment': profileA.commitment,
            'identityCeremonyId': createIdentityNonce(),
            'signingProtocol': SigningContext.protocol,
            'bankBin': '970436',
            'accountNumber': '000000000001',
            'accountName': 'SYNTHETIC',
            'paymentQrProfile': PaymentDetails.profile,
            'paymentPurpose': PaymentDetails.purposeFor(id),
          },
        ),
        identityProfile: profileA,
      );
      final ownerId = local['localId'] as String;
      await owner.act(ownerId, WorkflowAction.approve);
      // Same person, new salt: commitment differs from the frozen draft.
      await owner.setIdentityProfile(ownerId, profileA.renewed());
      await expectLater(
        owner.act(
          ownerId,
          WorkflowAction.sign,
          identityService: IdentityService.forMode(IdentityMode.manual),
          consent: true,
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Danh tính người tạo thay đổi'),
          ),
        ),
      );
    },
  );
}
