import 'package:civiltrust_app/core/crypto/hash_service.dart';
import 'package:civiltrust_app/core/encoding/encoding_utils.dart';
import 'package:civiltrust_app/core/models/agreement.dart';
import 'package:civiltrust_app/core/models/identity_profile.dart';
import 'package:civiltrust_app/core/models/party_signature.dart';
import 'package:civiltrust_app/features/artifacts/bundle_verifier.dart';
import 'package:civiltrust_app/features/identity/identity_context.dart';
import 'package:civiltrust_app/features/identity/identity_service.dart';
import 'package:civiltrust_app/features/identity/ios_identity_reader.dart';
import 'package:civiltrust_app/features/signing/mock_party_signer.dart';
import 'package:civiltrust_app/features/signing/signing_context.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<PartySignature> makeSignedParty() async {
    const hash = HashService();
    final draft = AgreementDraft(
      id: 'ag-id-check',
      title: 'Test',
      terms: 'Terms',
      amountVnd: 1000000,
      createdAt: DateTime.utc(2026, 12, 10),
    );
    final digest = hash.canonicalObjectHash(draft.toJson());
    final ceremonyId = createIdentityNonce();
    final idService = IdentityService(
      mode: IdentityMode.manual,
      reader: IosIdentityReader(),
    );
    final profile = IdentityProfile.create(
      fullName: 'NGUYEN VAN AN',
      dateOfBirth: '01/01/1990',
      documentType: 'cccd',
      documentNumber: '001090012345',
      issuedDate: '15/05/2021',
      issuedBy: 'Cục Cảnh sát QLHC về TTXH',
      permanentAddress: 'So 1 Trang Tien, Hoan Kiem, Ha Noi',
      currentAddress: 'So 1 Trang Tien, Hoan Kiem, Ha Noi',
    );
    final evidence = await idService.identify(
      context: IdentityContext.create(ceremonyId: ceremonyId, role: 'partyA'),
      consent: true,
      profile: profile,
    );
    return MockPartySigner().sign(
      role: 'partyA',
      digest: hexToBytes(digest),
      identity: evidence,
      context: SigningContext(agreementId: draft.id, ceremonyId: ceremonyId),
    );
  }

  test('verifyPartyDocumentId matches raw CCCD number and QR string', () async {
    final sig = await makeSignedParty();

    final rawOk = verifyPartyDocumentId(
      partySignature: sig,
      partyLabel: 'Bên A',
      rawInput: '001090012345',
    );
    expect(rawOk.level, VerificationLevel.valid);
    expect(rawOk.detail, contains('identityCommitment'));

    final qrOk = verifyPartyDocumentId(
      partySignature: sig,
      partyLabel: 'Bên A',
      rawInput:
          '001090012345||NGUYEN VAN AN|01011990|Nam|So 1 Trang Tien, Hoan Kiem, Ha Noi|15052021',
    );
    expect(qrOk.level, VerificationLevel.valid);

    final wrongNum = verifyPartyDocumentId(
      partySignature: sig,
      partyLabel: 'Bên A',
      rawInput: '001090099999',
    );
    expect(wrongNum.level, VerificationLevel.invalid);

    final wrongNameQr = verifyPartyDocumentId(
      partySignature: sig,
      partyLabel: 'Bên A',
      rawInput:
          '001090012345||TRAN VAN BINH|01011990|Nam|Ha Noi|15052021',
    );
    expect(wrongNameQr.level, VerificationLevel.invalid);
  });

  test('verifyPartyDocumentId rejects tampered identity attributes', () async {
    final sig = await makeSignedParty();
    final tamperedIdentity = Map<String, dynamic>.from(sig.identity);
    final tamperedAttrs = Map<String, String>.from(
      tamperedIdentity['attributes'] as Map,
    )..['documentNumber'] = '001090099999';
    tamperedIdentity['attributes'] = tamperedAttrs;

    final tamperedSig = PartySignature.fromJson({
      ...sig.toJson(),
      'identity': tamperedIdentity,
    });

    final res = verifyPartyDocumentId(
      partySignature: tamperedSig,
      partyLabel: 'Bên A',
      rawInput: '001090099999',
    );
    expect(res.level, VerificationLevel.invalid);
    expect(res.detail, contains('identityCommitment'));
  });
}
