import 'dart:convert';

import 'package:civiltrust_app/core/crypto/hash_service.dart';
import 'package:civiltrust_app/core/encoding/encoding_utils.dart';
import 'package:civiltrust_app/core/models/agreement.dart';
import 'package:civiltrust_app/core/models/identity_evidence.dart';
import 'package:civiltrust_app/core/models/identity_profile.dart';
import 'package:civiltrust_app/core/models/party_signature.dart';
import 'package:civiltrust_app/features/agreements/agreement_validator.dart';
import 'package:civiltrust_app/features/identity/identity_context.dart';
import 'package:civiltrust_app/features/identity/identity_reader.dart';
import 'package:civiltrust_app/features/identity/identity_service.dart';
import 'package:civiltrust_app/features/signing/mock_party_signer.dart';
import 'package:civiltrust_app/features/signing/signing_context.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/self_declared_identity.dart';

Map<String, dynamic> clone(Map<String, Object?> json) =>
    jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

void main() {
  final now = DateTime.utc(2026, 12, 7, 8);
  final ceremony = createIdentityNonce();
  IdentityService service() => IdentityService(
    mode: IdentityMode.manual,
    reader: _NoReader(),
    clock: () => now,
  );
  IdentityContext context([String role = 'partyA']) =>
      IdentityContext.create(ceremonyId: ceremony, role: role, now: now);

  group('IdentityProfile', () {
    test('normalizes input and commits with a per-agreement salt', () {
      final profile = IdentityProfile.create(
        fullName: '  nguyễn   văn an ',
        dateOfBirth: '15/08/1995',
        documentType: 'can-cuoc',
        documentNumber: '001 095 000 001',
        issuedDate: '01/07/2021',
        issuedBy: 'Bộ Công an',
        permanentAddress: 'Số 1   phố Thử Nghiệm, Hà Nội',
        currentAddress: 'Số 1 phố Thử Nghiệm, Hà Nội',
        now: now,
      );
      expect(profile.fullName, 'NGUYỄN VĂN AN');
      expect(profile.documentNumber, '001095000001');
      expect(profile.permanentAddress, 'Số 1 phố Thử Nghiệm, Hà Nội');
      expect(profile.maskedNumber, '********0001');
      expect(profile.commitment, selfDeclaredCommitment(profile.toJson()));
      final restored = IdentityProfile.fromJson(profile.toJson());
      expect(restored.commitment, profile.commitment);
      final renewed = profile.renewed(now: now);
      expect(renewed.documentNumber, profile.documentNumber);
      expect(renewed.commitment, isNot(profile.commitment));
    });

    test('commitment changes when any committed field changes', () {
      final attributes = syntheticProfile().toJson();
      final original = selfDeclaredCommitment(attributes);
      for (final key in IdentityProfile.committedKeys) {
        final changed = {...attributes, key: '${attributes[key]}x'};
        expect(selfDeclaredCommitment(changed), isNot(original), reason: key);
      }
      expect(
        selfDeclaredCommitment({...attributes}..remove('commitmentSalt')),
        isNull,
      );
      // Attributes outside the commitment (e.g. action key) do not affect it.
      expect(
        selfDeclaredCommitment({...attributes, 'workspaceActionKey': 'k'}),
        original,
      );
    });
  });

  group('manual identity service', () {
    test('requires consent and a profile; never falls back to mock', () async {
      await expectLater(
        service().identify(
          context: context(),
          consent: false,
          profile: syntheticProfile(),
        ),
        throwsA(isA<IdentityReaderException>()),
      );
      await expectLater(
        service().identify(context: context(), consent: true),
        throwsA(isA<IdentityReaderException>()),
      );
    });

    test('produces self-declared evidence accepted for signing', () async {
      final evidence = await service().identify(
        context: context(),
        consent: true,
        profile: syntheticProfile(),
      );
      expect(evidence.source, 'self-declared');
      expect(evidence.assurance, IdentityAssurance.selfDeclared);
      expect(evidence.chipAuthentication, 'not-performed');
      expect(evidence.isSelfDeclared, isTrue);
      expect(evidence.acceptedForSigning, isTrue);
      expect(evidence.assuranceLabel, contains('Tự khai'));
      final roundTrip = IdentityEvidence.fromJson(clone(evidence.toJson()));
      expect(roundTrip.isSelfDeclared, isTrue);
    });

    test('edited attributes break the self-declared binding', () async {
      final evidence = await service().identify(
        context: context(),
        consent: true,
        profile: syntheticProfile(),
      );
      final json = clone(evidence.toJson());
      (json['attributes'] as Map)['documentNumber'] = '001095999999';
      final forged = IdentityEvidence.fromJson(json);
      expect(forged.isSelfDeclared, isFalse);
      expect(forged.acceptedForSigning, isFalse);
    });
  });

  group('signing with self-declared identity', () {
    const hash = HashService();
    final draft = AgreementDraft(
      id: 'manual-agreement',
      title: 'Synthetic',
      terms: 'Synthetic terms',
      amountVnd: 1,
      createdAt: now,
      fields: {
        'signingProtocol': SigningContext.protocol,
        'identityCeremonyId': ceremony,
      },
    );
    final digest = hash.keccakBytes(utf8.encode(canonicalJson(draft.toJson())));

    Future<PartySignature> sign() async {
      final evidence = await service().identify(
        context: context(),
        consent: true,
        profile: syntheticProfile(),
      );
      return MockPartySigner(clock: () => now).sign(
        role: 'partyA',
        digest: digest,
        identity: evidence,
        context: SigningContext.fromDraft(draft),
      );
    }

    test('signs and verifies a self-declared identity', () async {
      final signature = await sign();
      expect(
        await MockPartySigner().verify(
          PartySignature.fromJson(clone(signature.toJson())),
        ),
        isTrue,
      );
    });

    test(
      'changing the declared details after signing fails verification',
      () async {
        final json = clone((await sign()).toJson());
        (json['identity'] as Map)['attributes']['fullName'] = 'NGUOI KHAC';
        expect(
          await MockPartySigner().verify(PartySignature.fromJson(json)),
          isFalse,
        );
      },
    );

    test('chip-level assurance is still refused (fail closed)', () async {
      final evidence = await service().identify(
        context: context(),
        consent: true,
        profile: syntheticProfile(),
      );
      final json = clone(evidence.toJson())
        ..['assurance'] = 'chipAuthenticated';
      await expectLater(
        MockPartySigner(clock: () => now).sign(
          role: 'partyA',
          digest: digest,
          identity: IdentityEvidence.fromJson(json),
          context: SigningContext.fromDraft(draft),
        ),
        throwsA(isA<IdentityReaderException>()),
      );
    });
  });

  group('identity validators', () {
    final validator = AgreementValidator(clock: () => DateTime(2026, 12, 7));

    test('document number: 12 digits, province code, birth year', () {
      expect(
        validator.validateDocumentNumber(
          '001095000001',
          dateOfBirth: '15/08/1995',
        ),
        isNull,
      );
      // Century digit 2/3 means born in the 2000s.
      expect(
        validator.validateDocumentNumber(
          '001205000001',
          dateOfBirth: '01/01/2005',
        ),
        isNull,
      );
      expect(validator.validateDocumentNumber('12345'), contains('12 chữ số'));
      expect(
        validator.validateDocumentNumber('000095000001'),
        contains('Mã tỉnh'),
      );
      expect(
        validator.validateDocumentNumber('097095000001'),
        contains('Mã tỉnh'),
      );
      expect(
        validator.validateDocumentNumber(
          '001096000001',
          dateOfBirth: '15/08/1995',
        ),
        contains('năm sinh'),
      );
    });

    test('names, dates and addresses', () {
      expect(validator.validateFullName('Nguyễn Văn An'), isNull);
      expect(validator.validateFullName('An'), isNotNull);
      expect(validator.validateFullName('Nguyen 123'), isNotNull);
      expect(validator.validateDateOfBirth('07/12/2008'), isNull);
      expect(validator.validateDateOfBirth('08/12/2008'), contains('18 tuổi'));
      expect(validator.validateDateOfBirth('01/01/2027'), isNotNull);
      expect(
        validator.validateIssuedDate('01/07/2021', dateOfBirth: '15/08/1995'),
        isNull,
      );
      expect(validator.validateIssuedDate('01/01/2027'), isNotNull);
      expect(validator.validateIssuedDate('01/01/2015'), isNotNull);
      expect(validator.validateAddress('Hà Nội'), isNotNull);
      expect(validator.validateAddress('Số 1 phố Huế, Hà Nội'), isNull);
    });
  });
}

class _NoReader implements IdentityReader {
  @override
  Future<void> cancel() async {}
  @override
  Future<bool> isSupported() async => false;
  @override
  Future<IdentityEvidence> read({required String role}) =>
      throw StateError('manual mode must not use a reader');
}
