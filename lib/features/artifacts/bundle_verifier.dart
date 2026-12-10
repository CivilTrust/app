import 'dart:convert';
import 'dart:typed_data';

import '../../core/config/app_config.dart';
import '../../core/crypto/hash_service.dart';
import '../../core/encoding/encoding_utils.dart';
import '../notary/merkle_verifier.dart';
import '../notary/notary_client.dart';
import '../notary/registry_rpc_client.dart';
import '../notary/sct_verification_text.dart';
import '../notary/sct_verifier.dart';
import '../notary/signed_commitment_token.dart';
import '../../core/models/identity_evidence.dart';
import '../../core/models/identity_profile.dart';
import '../../core/models/party_signature.dart';
import '../identity/document_reader_parser.dart';
import '../identity/icao_pkd_parser.dart';
import 'evidence_manifest.dart';

enum VerificationLevel {
  valid,
  invalid,
  present,
  unavailable,
  notChecked,
  notConfigured,
  unsupported,
}

class VerificationResult {
  const VerificationResult(this.label, this.detail, this.level);
  final String label;
  final String detail;
  final VerificationLevel level;
}

class OnlineVerificationOutcome {
  const OnlineVerificationOutcome({
    required this.merkleResult,
    required this.blockchainResult,
    required this.summary,
    this.merkleProof,
    this.anchorProof,
  });

  final VerificationResult merkleResult;
  final VerificationResult blockchainResult;
  final String summary;
  final List<String>? merkleProof;
  final Map<String, dynamic>? anchorProof;
}

List<VerificationResult> verificationResultsFor(
  EvidenceManifest manifest,
  AppConfig config,
) => [
  const VerificationResult(
    'Hash PDF',
    'Khớp agreement.pdf trong ZIP.',
    VerificationLevel.valid,
  ),
  VerificationResult(
    'Evidence ${manifest.schema}',
    'Canonical evidence hash khớp dữ liệu phiên.',
    VerificationLevel.valid,
  ),
  VerificationResult(
    'Chữ ký Bên A',
    _signatureText(manifest.session.partyA),
    VerificationLevel.valid,
  ),
  VerificationResult(
    'Chữ ký Bên B',
    _signatureText(manifest.session.partyB),
    VerificationLevel.valid,
  ),
  chipVerificationResultFor(manifest),
  VerificationResult(
    'Xác nhận nhận tiền',
    manifest.session.payment == null
        ? 'Không có trong evidence.'
        : 'Có xác nhận thủ công của Bên A; chưa được ngân hàng kiểm chứng.',
    manifest.session.payment == null
        ? VerificationLevel.unavailable
        : VerificationLevel.present,
  ),
  if (manifest.session.transfer != null)
    VerificationResult(
      'Chứng từ chuyển khoản',
      manifest.session.transfer!['attachment'] == null
          ? 'B tự báo chuyển, không có tệp đính kèm; chưa được ngân hàng kiểm chứng.'
          : 'Có chứng từ do B cung cấp; hash được kiểm cùng evidence, không chứng minh tiền đã đến.',
      VerificationLevel.present,
    ),
  sctVerificationResultFor(
    manifest.signedCommitment,
    documentHash: manifest.documentHash,
    config: config,
  ),
  merkleVerificationResultFor(manifest),
  VerificationResult(
    'Blockchain',
    config.hasRegistry
        ? 'Đã có địa chỉ registry; bấm "Kiểm tra online" để đối chiếu qua RPC.'
        : 'Chưa cấu hình địa chỉ registry.',
    config.hasRegistry
        ? VerificationLevel.notChecked
        : VerificationLevel.notConfigured,
  ),
];

VerificationResult merkleVerificationResultFor(EvidenceManifest manifest) {
  final proof = manifest.merkleProof;
  if (proof == null) {
    return const VerificationResult(
      'Merkle proof',
      'Chưa có proof trong evidence.',
      VerificationLevel.unavailable,
    );
  }
  final root = manifest.anchorProof?['merkleRoot']?.toString();
  if (root == null || root.isEmpty) {
    return const VerificationResult(
      'Merkle proof',
      'Có proof trong ZIP nhưng chưa có merkleRoot để tự kiểm tra offline.',
      VerificationLevel.notChecked,
    );
  }
  final ok = const MerkleVerifier().verifyProof(
    agreementHash: manifest.documentHash,
    proof: proof,
    root: root,
  );
  return ok
      ? VerificationResult(
          'Merkle proof',
          'Proof hợp lệ cục bộ đối với root $root (chưa kiểm on-chain trừ khi chạy RPC).',
          VerificationLevel.valid,
        )
      : const VerificationResult(
          'Merkle proof',
          'Proof không khớp với hash PDF hoặc merkleRoot đã lưu.',
          VerificationLevel.invalid,
        );
}

VerificationResult sctVerificationResultFor(
  Object? sct, {
  required String documentHash,
  required AppConfig config,
}) {
  if (sct == null) {
    return const VerificationResult(
      'SCT Notary',
      'ZIP không có SCT.',
      VerificationLevel.unavailable,
    );
  }
  final result = const SctVerifier().verifyJson(
    sct,
    documentHash: documentHash,
    policy: config.sctTrustPolicy,
  );
  final level = switch (result.status) {
    SctVerificationStatus.valid => VerificationLevel.valid,
    SctVerificationStatus.invalid => VerificationLevel.invalid,
    SctVerificationStatus.unsupported => VerificationLevel.unsupported,
    SctVerificationStatus.notConfigured => VerificationLevel.notConfigured,
  };
  return VerificationResult(
    'SCT Notary · ${sctVerificationLabel(result)}',
    sctVerificationDetail(result),
    level,
  );
}

/// Performs read-only online verification using only documentHash / dateKey /
/// SCT / Merkle proof (zero PII sent).
Future<OnlineVerificationOutcome> verifyManifestOnline(
  EvidenceManifest manifest,
  AppConfig config, {
  NotaryClient? notaryClient,
  RegistryRpcClient? rpcClient,
  MerkleVerifier merkle = const MerkleVerifier(),
}) async {
  var proof = manifest.merkleProof;
  var anchorProof = manifest.anchorProof;
  var dateKey = anchorProof?['dateKey'] is int
      ? anchorProof!['dateKey'] as int
      : null;

  SignedCommitmentToken? sct;
  if (manifest.signedCommitment != null) {
    try {
      sct = SignedCommitmentToken.fromJson(manifest.signedCommitment);
      dateKey ??= sct.message.dateKey;
    } catch (_) {
      sct = null;
    }
  }

  var merkleResult = merkleVerificationResultFor(manifest);
  final notes = <String>[];

  if (config.notaryEnabled && config.notaryBaseUrl.isNotEmpty) {
    final client = notaryClient ?? NotaryClient(config.notaryBaseUrl);
    try {
      final status = await client.status(manifest.documentHash);
      final state = status['status']?.toString() ?? 'unknown';
      final statusDateKey = status['dateKey'];
      if (statusDateKey is int && statusDateKey > 0) {
        dateKey ??= statusDateKey;
      }
      if (state == 'batched' && dateKey != null) {
        final fetched = await client.proof(dateKey, manifest.documentHash);
        final valid = merkle.verifyProof(
          agreementHash: manifest.documentHash,
          proof: fetched.merkleProof,
          root: fetched.merkleRoot,
        );
        proof = fetched.merkleProof;
        anchorProof = fetched.toAnchorMetadata();
        merkleResult = valid
            ? VerificationResult(
                'Merkle proof',
                'Đã tải proof ngày ${fetched.dateKey} từ Notary và kiểm hợp lệ cục bộ (root ${fetched.merkleRoot}).',
                VerificationLevel.valid,
              )
            : const VerificationResult(
                'Merkle proof',
                'Notary trả proof nhưng không khớp hash PDF / merkleRoot.',
                VerificationLevel.invalid,
              );
        notes.add(valid ? 'Notary đã anchor (Merkle hợp lệ).' : 'Notary proof không khớp.');
      } else if (state == 'pending') {
        merkleResult = const VerificationResult(
          'Merkle proof',
          'Notary báo đang chờ gom batch cuối ngày; chưa có Merkle proof.',
          VerificationLevel.unavailable,
        );
        notes.add('Notary đang chờ gom batch.');
      } else {
        notes.add('Trạng thái Notary: $state.');
      }
    } catch (e) {
      notes.add('Không hỏi được Notary: $e');
    }
  } else {
    notes.add('Notary đang tắt trong cấu hình.');
  }

  late final VerificationResult blockchainResult;
  if (!config.hasRegistry) {
    blockchainResult = const VerificationResult(
      'Blockchain',
      'Chưa cấu hình địa chỉ registry.',
      VerificationLevel.notConfigured,
    );
  } else {
    final rpc =
        rpcClient ??
        RegistryRpcClient(
          rpcUrl: config.rpcUrl,
          registryContract: config.registryContract,
          expectedChainId: config.chainId,
        );
    try {
      if (proof != null && dateKey != null) {
        final onChain = await rpc.verifyAgreement(
          dateKey: dateKey,
          agreementHash: manifest.documentHash,
          merkleProof: proof,
        );
        if (onChain.isValid) {
          blockchainResult = VerificationResult(
            'Blockchain',
            'Contract ${config.registryContract} (chain ${config.chainId}) xác nhận Merkle proof hợp lệ (batch ${onChain.batchSize} hồ sơ).',
            VerificationLevel.valid,
          );
          notes.add('On-chain verifyAgreement: hợp lệ.');
        } else {
          blockchainResult = VerificationResult(
            'Blockchain',
            onChain.anchoredAt == 0
                ? 'Ngày $dateKey chưa được anchor lên contract ${config.registryContract}.'
                : 'Contract từ chối proof cho hash PDF này.',
            onChain.anchoredAt == 0
                ? VerificationLevel.unavailable
                : VerificationLevel.invalid,
          );
          notes.add(
            onChain.anchoredAt == 0
                ? 'Ngày $dateKey chưa anchor on-chain.'
                : 'On-chain verifyAgreement: không hợp lệ.',
          );
        }
      } else if (sct != null) {
        final receiptValid = await rpc.verifyReceipt(sct);
        blockchainResult = receiptValid
            ? VerificationResult(
                'Blockchain',
                'Contract xác nhận chữ ký SCT hợp lệ via verifyReceipt (chưa có Merkle proof ngày ${sct.message.dateKey}).',
                VerificationLevel.present,
              )
            : const VerificationResult(
                'Blockchain',
                'Contract báo chữ ký SCT không khớp batchSigner/receiptSigner.',
                VerificationLevel.invalid,
              );
        notes.add(
          receiptValid
              ? 'On-chain verifyReceipt: hợp lệ.'
              : 'On-chain verifyReceipt: không hợp lệ.',
        );
      } else {
        await rpc.ensureChainId();
        blockchainResult = VerificationResult(
          'Blockchain',
          'Đã kết nối chain ${config.chainId}, nhưng ZIP chưa có SCT hoặc Merkle proof để đối chiếu.',
          VerificationLevel.notChecked,
        );
      }
    } catch (e) {
      blockchainResult = VerificationResult(
        'Blockchain',
        'Không gọi được RPC: $e',
        VerificationLevel.notChecked,
      );
      notes.add('Lỗi RPC: $e');
    }
  }

  return OnlineVerificationOutcome(
    merkleResult: merkleResult,
    blockchainResult: blockchainResult,
    summary: notes.join(' '),
    merkleProof: proof,
    anchorProof: anchorProof,
  );
}

String _assurance(PartySignature? signature) {
  if (signature == null) return 'chưa có';
  try {
    return IdentityEvidence.fromJson(signature.identity).assuranceLabel;
  } catch (_) {
    return 'không đọc được';
  }
}

String _signatureText(PartySignature? signature) {
  if (signature?.schemaVersion != 2) {
    return 'Chữ ký demo v1 trên draft; identity đính kèm chưa được ràng buộc mật mã.';
  }
  return 'Chữ ký điện tử v2 ràng buộc draft, vai trò và thông tin danh tính (${_assurance(signature).toLowerCase()}); không xác thực CCCD thật và không phải chữ ký số được chứng thực.';
}

/// Verifies a presented CCCD/Passport ID number (or scanned QR / MRZ / chip
/// payload) against the signed party's [IdentityEvidence] and salted
/// `identityCommitment` stored in the bundle.
VerificationResult verifyPartyDocumentId({
  required PartySignature? partySignature,
  required String partyLabel,
  required String rawInput,
}) {
  if (partySignature == null) {
    return VerificationResult(
      'Đối chiếu $partyLabel',
      'Hồ sơ chưa có chữ ký của $partyLabel.',
      VerificationLevel.unavailable,
    );
  }
  final trimmed = rawInput.trim();
  if (trimmed.isEmpty) {
    return VerificationResult(
      'Đối chiếu $partyLabel',
      'Vui lòng nhập số CCCD/Hộ chiếu hoặc dán mã QR/MRZ để đối chiếu.',
      VerificationLevel.invalid,
    );
  }

  final IdentityEvidence evidence;
  try {
    evidence = IdentityEvidence.fromJson(partySignature.identity);
  } catch (_) {
    return VerificationResult(
      'Đối chiếu $partyLabel',
      'Không đọc được thông tin danh tính của $partyLabel trong hồ sơ.',
      VerificationLevel.invalid,
    );
  }

  final salt = evidence.attributes['commitmentSalt']?.toString() ?? '';
  final storedIdCommitment =
      evidence.attributes['documentIdCommitment']?.toString() ?? '';
  final rawStoredDocNum = (evidence.attributes['documentNumber'] ?? '').toString();
  final storedDocNum = rawStoredDocNum.contains('*')
      ? ''
      : rawStoredDocNum.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
  final hasCommitmentCheck = salt.isNotEmpty && storedIdCommitment.isNotEmpty;

  if (!hasCommitmentCheck && storedDocNum.isEmpty) {
    return VerificationResult(
      'Đối chiếu $partyLabel',
      'Hồ sơ không lưu số giấy tờ đầy đủ hoặc mã cam kết của $partyLabel (chỉ có số che: ${evidence.documentNumberMasked}).',
      VerificationLevel.unavailable,
    );
  }

  if (evidence.source == IdentityEvidence.selfDeclaredSource &&
      !hasCommitmentCheck) {
    final recomputed = selfDeclaredCommitment(evidence.attributes);
    if (recomputed == null || recomputed != evidence.identityCommitment) {
      return VerificationResult(
        'Đối chiếu $partyLabel',
        'Mã cam kết identityCommitment trong hồ sơ KHÔNG khớp thuộc tính đã lưu.',
        VerificationLevel.invalid,
      );
    }
  }

  String inputNumber;
  DocumentAutofillResult? parsedDoc;
  if (trimmed.contains('|') ||
      trimmed.contains('\n') ||
      trimmed.startsWith('{') ||
      trimmed.length > 20) {
    try {
      parsedDoc = DocumentReaderParser.parseAuto(trimmed);
      inputNumber = parsedDoc.documentNumber;
    } on FormatException catch (e) {
      return VerificationResult(
        'Đối chiếu $partyLabel',
        'Không đọc được mã QR/MRZ/Chip: ${e.message}',
        VerificationLevel.invalid,
      );
    }
  } else {
    inputNumber = trimmed
        .replaceAll(RegExp(r'[^A-Za-z0-9]'), '')
        .toUpperCase();
  }

  final matched = hasCommitmentCheck
      ? documentIdCommitmentFor(salt, inputNumber) == storedIdCommitment
      : inputNumber == storedDocNum;
  if (!matched) {
    return VerificationResult(
      'Đối chiếu $partyLabel',
      'Số giấy tờ "$inputNumber" KHÔNG khớp với $partyLabel trong hồ sơ (${evidence.displayName} · ${evidence.documentNumberMasked}).',
      VerificationLevel.invalid,
    );
  }

  final extraChecks = <String>[];
  if (parsedDoc != null) {
    final storedName = (evidence.attributes['fullName'] ?? evidence.displayName)
        .trim()
        .toUpperCase();
    if (parsedDoc.fullName.toUpperCase() != storedName) {
      return VerificationResult(
        'Đối chiếu $partyLabel',
        'Số giấy tờ khớp ($inputNumber) nhưng họ tên "${parsedDoc.fullName}" KHÔNG khớp "$storedName" trong hồ sơ.',
        VerificationLevel.invalid,
      );
    }
    final storedDob = (evidence.attributes['dateOfBirth'] ?? '').trim();
    if (parsedDoc.dateOfBirth != null &&
        storedDob.isNotEmpty &&
        parsedDoc.dateOfBirth != storedDob) {
      return VerificationResult(
        'Đối chiếu $partyLabel',
        'Số giấy tờ và tên khớp nhưng ngày sinh "${parsedDoc.dateOfBirth}" KHÔNG khớp "$storedDob" trong hồ sơ.',
        VerificationLevel.invalid,
      );
    }
    extraChecks.add('họ tên & ngày sinh từ ${parsedDoc.sourceLabel}');
  }

  final commitmentNote = evidence.isSelfDeclared
      ? 'Khớp cả mã cam kết identityCommitment (${evidence.identityCommitment.substring(0, 12)}…).'
      : 'Khớp số giấy tờ trong hồ sơ.';

  return VerificationResult(
    'Đối chiếu $partyLabel',
    'Khớp số giấy tờ $inputNumber của ${evidence.displayName}${extraChecks.isEmpty ? '' : ' (${extraChecks.join(', ')})'}. $commitmentNote',
    VerificationLevel.valid,
  );
}

/// Offline cryptographic verification of ICAO 9303 chip proofs (`EF.DG1`,
/// `EF.SOD` against [trustStore], and `EF.DG15` Active Authentication) stored
/// inside [manifest].
VerificationResult chipVerificationResultFor(
  EvidenceManifest manifest, {
  CscaTrustStore? trustStore,
}) {
  final a = _verifySinglePartyChip(
    manifest.session.partyA,
    'Bên A',
    trustStore: trustStore,
  );
  final b = _verifySinglePartyChip(
    manifest.session.partyB,
    'Bên B',
    trustStore: trustStore,
  );

  if (a.level == VerificationLevel.invalid ||
      b.level == VerificationLevel.invalid) {
    return VerificationResult(
      'Xác thực CCCD / chủ thẻ',
      'Bên A: ${a.detail} Bên B: ${b.detail}',
      VerificationLevel.invalid,
    );
  }
  if (a.level == VerificationLevel.valid &&
      b.level == VerificationLevel.valid) {
    return VerificationResult(
      'Xác thực CCCD / chủ thẻ',
      'Bên A: ${a.detail} Bên B: ${b.detail}',
      VerificationLevel.valid,
    );
  }
  if (a.level == VerificationLevel.valid ||
      b.level == VerificationLevel.valid) {
    return VerificationResult(
      'Xác thực CCCD / chủ thẻ',
      'Bên A: ${a.detail} Bên B: ${b.detail}',
      VerificationLevel.present,
    );
  }
  return VerificationResult(
    'Xác thực CCCD / chủ thẻ',
    'Bên A: ${_assurance(manifest.session.partyA)}. Bên B: ${_assurance(manifest.session.partyB)}. '
        'Ứng dụng không xác thực CCCD thật bằng chip hay với cơ quan cấp; chữ ký không chứng minh người ký là chủ giấy tờ. Offline không kiểm được challenge đã dùng trên toàn hệ thống.',
    VerificationLevel.notConfigured,
  );
}

VerificationResult _verifySinglePartyChip(
  PartySignature? sig,
  String label, {
  CscaTrustStore? trustStore,
}) {
  if (sig == null) {
    return VerificationResult(label, 'chưa có chữ ký.', VerificationLevel.unavailable);
  }
  final IdentityEvidence evidence;
  try {
    evidence = IdentityEvidence.fromJson(sig.identity);
  } catch (_) {
    return VerificationResult(label, 'dữ liệu danh tính lỗi.', VerificationLevel.invalid);
  }
  if (!evidence.isChipVerified) {
    return VerificationResult(
      label,
      evidence.assuranceLabel,
      VerificationLevel.notConfigured,
    );
  }

  try {
    final proof = evidence.proof!;
    final sodBytes = base64Decode(proof['sod'] as String);
    final dg1B64 = proof['dg1'] as String?;
    final dg1HashB64 = proof['dg1Hash'] as String?;

    late final PassiveAuthResult pa;
    if (dg1B64 != null) {
      final dg1Bytes = base64Decode(dg1B64);
      final mrz = DocumentReaderParser.extractMrzFromDg1(dg1Bytes);
      final parsed = DocumentReaderParser.parseMrz(mrz);
      final rawStored = (evidence.attributes['documentNumber'] ?? '').toString();
      if (rawStored.isNotEmpty &&
          !rawStored.contains('*') &&
          parsed.documentNumber != rawStored.toUpperCase()) {
        return VerificationResult(
          label,
          'EF.DG1 không khớp số giấy tờ trong hồ sơ.',
          VerificationLevel.invalid,
        );
      }
      pa = Icao9303SodVerifier.verify(
        sodBytes: sodBytes,
        dg1Bytes: dg1Bytes,
        trustStore: trustStore,
      );
    } else if (dg1HashB64 != null) {
      pa = Icao9303SodVerifier.verify(
        sodBytes: sodBytes,
        dg1DigestBytes: base64Decode(dg1HashB64),
        trustStore: trustStore,
      );
    } else {
      return VerificationResult(
        label,
        'Thiếu EF.DG1 hoặc mã băm EF.DG1 trong bằng chứng chip.',
        VerificationLevel.invalid,
      );
    }
    if (!pa.dg1HashValid || !pa.sodSignatureValid) {
      return VerificationResult(
        label,
        'EF.SOD không khớp EF.DG1 (${pa.details}).',
        VerificationLevel.invalid,
      );
    }

    final dg15B64 = proof['dg15'] as String?;
    final aaChallengeHex = proof['aaChallengeHex'] as String?;
    final aaSigB64 = proof['aaSignature'] as String?;
    if (dg15B64 != null && aaChallengeHex != null && aaSigB64 != null) {
      final ctx = evidence.context;
      if (ctx != null) {
        final expectedFull = hexToBytes(
          const HashService().keccakHex(
            utf8.encode('${ctx.ceremonyId}:${ctx.challengeId}:${sig.role}'),
          ),
        );
        final expectedHex = bytesToHex(
          Uint8List.sublistView(expectedFull, 0, 8),
        ).replaceFirst('0x', '');
        if (aaChallengeHex.toLowerCase() != expectedHex.toLowerCase()) {
          return VerificationResult(
            label,
            'Challenge Active Auth không khớp ceremonyId/challengeId của hợp đồng.',
            VerificationLevel.invalid,
          );
        }
      }
      final aa = Icao9303ActiveAuthVerifier.verify(
        dg15Bytes: base64Decode(dg15B64),
        challenge8: hexToBytes('0x$aaChallengeHex'),
        signature: base64Decode(aaSigB64),
      );
      if (!aa.verified) {
        return VerificationResult(label, aa.details, VerificationLevel.invalid);
      }
      return VerificationResult(
        label,
        'EF.SOD + Active Auth (DG15) hợp lệ${pa.cscaTrusted ? ' · ${pa.details}' : ''}.',
        VerificationLevel.valid,
      );
    }

    return VerificationResult(
      label,
      'EF.SOD hợp lệ (${pa.details}).',
      pa.cscaTrusted ? VerificationLevel.valid : VerificationLevel.present,
    );
  } catch (e) {
    return VerificationResult(
      label,
      'Lỗi kiểm tra bằng chứng chip: $e',
      VerificationLevel.invalid,
    );
  }
}
