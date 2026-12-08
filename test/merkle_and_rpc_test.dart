import 'dart:convert';
import 'dart:typed_data';

import 'package:civiltrust_app/core/config/app_config.dart';
import 'package:civiltrust_app/core/crypto/hash_service.dart';
import 'package:civiltrust_app/core/encoding/encoding_utils.dart';
import 'package:civiltrust_app/core/models/agreement.dart';
import 'package:civiltrust_app/features/artifacts/artifact_service.dart';
import 'package:civiltrust_app/features/artifacts/bundle_verifier.dart';
import 'package:civiltrust_app/features/identity/identity_context.dart';
import 'package:civiltrust_app/features/identity/identity_service.dart';
import 'package:civiltrust_app/features/notary/merkle_verifier.dart';
import 'package:civiltrust_app/features/notary/notary_client.dart';
import 'package:civiltrust_app/features/notary/registry_rpc_client.dart';
import 'package:civiltrust_app/features/notary/signed_commitment_token.dart';
import 'package:civiltrust_app/features/signing/mock_party_signer.dart';
import 'package:civiltrust_app/features/signing/signing_context.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pdf/widgets.dart' as pw;

import 'fixtures/sct_viem_v1_3_0.dart';
import 'helpers/self_declared_identity.dart';

String _abiWordBool(bool v) => (v ? '1' : '0').padLeft(64, '0');
String _abiWordInt(int v) => v.toRadixString(16).padLeft(64, '0');

void main() {
  const hash = HashService();
  const merkle = MerkleVerifier();

  test('MerkleVerifier matches OZ v5 double-hash 3-leaf tree vector', () {
    final r0 = hash.keccakHex(utf8.encode('a0'));
    final r1 = hash.keccakHex(utf8.encode('a1'));
    final r2 = hash.keccakHex(utf8.encode('a2'));

    final l0 = merkle.hashAgreementLeaf(r0);
    final l1 = merkle.hashAgreementLeaf(r1);
    final l2 = merkle.hashAgreementLeaf(r2);

    final h01 = merkle.hashPair(l0, l1);
    final root = merkle.hashPair(h01, l2);

    expect(merkle.verifyProof(agreementHash: r0, proof: [l1, l2], root: root), isTrue);
    expect(merkle.verifyProof(agreementHash: r1, proof: [l0, l2], root: root), isTrue);
    expect(merkle.verifyProof(agreementHash: r2, proof: [h01], root: root), isTrue);

    final foreign = hash.keccakHex(utf8.encode('foreign'));
    expect(
      merkle.verifyProof(agreementHash: foreign, proof: [l1, l2], root: root),
      isFalse,
    );
    expect(
      merkle.verifyProof(
        agreementHash: r0,
        proof: [l1, l2],
        root: '0x${'0' * 64}',
      ),
      isFalse,
    );
  });

  test('NotaryClient.proof parses valid proof and rejects mismatches', () async {
    final docHash = hash.keccakHex(utf8.encode('doc'));
    final root = merkle.hashAgreementLeaf(docHash);
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/api/v1/agreements/20261208/$docHash/proof');
      return http.Response(
        jsonEncode({
          'success': true,
          'data': {
            'dateKey': 20261208,
            'agreementHash': docHash,
            'merkleRoot': root,
            'merkleProof': <String>[],
            'txHash': '0x${'ab' * 32}',
            'anchoredAt': 1796700000,
          },
        }),
        200,
      );
    });
    final proof = await NotaryClient('http://notary.test', client: client)
        .proof(20261208, docHash);
    expect(proof.dateKey, 20261208);
    expect(proof.merkleRoot, root);
    expect(proof.merkleProof, isEmpty);
    expect(proof.txHash, '0x${'ab' * 32}');
  });

  test('RegistryRpcClient checks chainId and decodes verifyAgreement & verifyReceipt', () async {
    final sctMap = Map<String, dynamic>.from(
      sctViemFixture['sct']! as Map<String, Object>,
    );
    final domain = Map<String, dynamic>.from(sctMap['domain'] as Map);
    final msg = Map<String, dynamic>.from(sctMap['message'] as Map);
    final registry = domain['verifyingContract'] as String;
    final chainId = domain['chainId'] as int;

    final verifyAgreementSel = bytesToHex(
      hash.keccakBytes(utf8.encode('verifyAgreement(uint256,bytes32,bytes32[])')).sublist(0, 4),
    );
    final verifyReceiptSel = bytesToHex(
      hash.keccakBytes(utf8.encode('verifyReceipt(bytes32,uint256,uint64,bytes32,bytes)')).sublist(0, 4),
    );

    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final method = body['method'] as String;
      if (method == 'eth_chainId') {
        return http.Response(
          jsonEncode({'jsonrpc': '2.0', 'id': 1, 'result': '0x${chainId.toRadixString(16)}'}),
          200,
        );
      }
      if (method == 'eth_call') {
        final params = body['params'] as List;
        final call = params[0] as Map<String, dynamic>;
        final data = (call['data'] as String).toLowerCase();
        if (data.startsWith(verifyAgreementSel)) {
          return http.Response(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': 1,
              'result': '0x${_abiWordBool(true)}${_abiWordInt(1796700000)}${_abiWordInt(3)}',
            }),
            200,
          );
        }
        if (data.startsWith(verifyReceiptSel)) {
          return http.Response(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': 1,
              'result': '0x${_abiWordBool(true)}',
            }),
            200,
          );
        }
      }
      return http.Response('Bad request', 400);
    });

    final rpc = RegistryRpcClient(
      rpcUrl: 'http://rpc.test',
      registryContract: registry,
      expectedChainId: chainId,
      client: client,
    );
    final verified = await rpc.verifyAgreement(
      dateKey: msg['dateKey'] as int,
      agreementHash: msg['agreementHash'] as String,
      merkleProof: const [],
    );
    expect(verified.isValid, isTrue);
    expect(verified.anchoredAt, 1796700000);
    expect(verified.batchSize, 3);
    expect(await rpc.verifyReceipt(SignedCommitmentToken.fromJson(sctMap)), isTrue);

    final mismatch = RegistryRpcClient(
      rpcUrl: 'http://rpc.test',
      registryContract: registry,
      expectedChainId: 1,
      client: client,
    );
    await expectLater(
      mismatch.verifyAgreement(
        dateKey: msg['dateKey'] as int,
        agreementHash: msg['agreementHash'] as String,
        merkleProof: const [],
      ),
      throwsA(isA<RegistryRpcException>()),
    );
  });

  test('verifyManifestOnline fetches Notary proof and checks RPC while preserving PDF bytes', () async {
    final signer = MockPartySigner();
    final id = '0123456789abcdef0123456789abcdef';
    final ceremonyId = createIdentityNonce();
    final profileA = syntheticProfile(syntheticPartyA);
    final profileB = syntheticProfile(syntheticPartyB);
    final draft = AgreementDraft(
      id: id,
      title: 'Hợp đồng đặt cọc',
      terms: 'Terms',
      amountVnd: 100000,
      createdAt: DateTime.utc(2026, 12, 8),
      templateId: 'deposit-v1',
      fields: {
        'signingProtocol': SigningContext.protocol,
        'identityCeremonyId': ceremonyId,
        'bankBin': '970436',
        'accountNumber': '0123456789',
        'accountName': 'NGUYEN VAN AN',
        'paymentQrProfile': 'civiltrust-vietqr-account/1',
        'paymentPurpose': 'CIVILTRUST $id',
      },
    );
    final digest = hash.canonicalObjectHash(draft.toJson());
    final ctx = SigningContext.fromDraft(draft);
    final manual = IdentityService.forMode(IdentityMode.manual);
    final evA = await manual.identify(
      context: IdentityContext.create(ceremonyId: ceremonyId, role: 'partyA'),
      consent: true,
      profile: profileA,
    );
    final evB = await manual.identify(
      context: IdentityContext.create(ceremonyId: ceremonyId, role: 'partyB'),
      consent: true,
      profile: profileB,
    );
    final sigA = await signer.sign(
      role: 'partyA',
      digest: hexToBytes(digest),
      identity: evA,
      context: ctx,
    );
    final sigB = await signer.sign(
      role: 'partyB',
      digest: hexToBytes(digest),
      identity: evB,
      context: ctx,
    );
    final session = SigningSession(
      draft: draft,
      state: AgreementState.paymentConfirmed,
      frozenDigest: digest,
      partyA: sigA,
      partyB: sigB,
      payment: PaymentReceipt(
        confirmedByPartyA: true,
        confirmedAt: DateTime.utc(2026, 12, 8),
        reference: 'OK',
      ),
    );
    final artifacts = ArtifactService(
      hash,
      regularFont: () async => pw.Font.helvetica(),
      boldFont: () async => pw.Font.helveticaBold(),
    );
    final bundle = await artifacts.build(session);
    final docHash = bundle.evidence.documentHash;
    final root = merkle.hashAgreementLeaf(docHash);

    final notaryMock = MockClient((request) async {
      if (request.url.path == '/api/v1/agreements/status/$docHash') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'agreementHash': docHash,
              'status': 'batched',
              'dateKey': 20261208,
            },
          }),
          200,
        );
      }
      if (request.url.path == '/api/v1/agreements/20261208/$docHash/proof') {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'dateKey': 20261208,
              'agreementHash': docHash,
              'merkleRoot': root,
              'merkleProof': <String>[],
              'txHash': '0x${'cd' * 32}',
              'anchoredAt': 1796700100,
            },
          }),
          200,
        );
      }
      return http.Response('Not found', 404);
    });

    final rpcMock = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      if (body['method'] == 'eth_chainId') {
        return http.Response(
          jsonEncode({'jsonrpc': '2.0', 'id': 1, 'result': '0x66eee'}),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          'result':
              '0x${_abiWordBool(true)}${_abiWordInt(1796700100)}${_abiWordInt(1)}',
        }),
        200,
      );
    });

    final config = const AppConfig(
      coordinatorBaseUrl: '',
      notaryBaseUrl: 'http://notary.test',
      rpcUrl: 'http://rpc.test',
      registryContract: '0x1234567890123456789012345678901234567890',
      chainId: 421614,
    );
    final outcome = await verifyManifestOnline(
      bundle.evidence,
      config,
      notaryClient: NotaryClient(config.notaryBaseUrl, client: notaryMock),
      rpcClient: RegistryRpcClient(
        rpcUrl: config.rpcUrl,
        registryContract: config.registryContract,
        expectedChainId: config.chainId,
        client: rpcMock,
      ),
    );
    expect(outcome.merkleResult.level, VerificationLevel.valid);
    expect(outcome.blockchainResult.level, VerificationLevel.valid);

    final withProof = artifacts.attachProof(
      bundle,
      merkleProof: outcome.merkleProof!,
      anchorProof: outcome.anchorProof,
    );
    expect(Uint8List.fromList(withProof.pdf), equals(bundle.pdf));
    expect(withProof.evidence.documentHash, bundle.evidence.documentHash);

    final restored = artifacts.importZip(withProof.zip);
    expect(merkleVerificationResultFor(restored).level, VerificationLevel.valid);
  });
}
