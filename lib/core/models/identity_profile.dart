import 'dart:math';

import '../crypto/hash_service.dart';
import '../encoding/encoding_utils.dart';

/// Personal details typed by the signer ("tự khai"). Not verified against a
/// chip or any registry; every surface must label it as self-declared.
///
/// Attribute keys match what contract templates and PDFs already read
/// (`fullName`, `documentNumber`, `dateOfBirth`, …) so templates are unchanged.
class IdentityProfile {
  const IdentityProfile({
    required this.fullName,
    required this.dateOfBirth,
    required this.documentType,
    required this.documentNumber,
    required this.issuedDate,
    required this.issuedBy,
    required this.permanentAddress,
    required this.currentAddress,
    required this.salt,
    required this.declaredAt,
  });

  /// Keys covered by [selfDeclaredCommitment]. Extra attributes added later
  /// (e.g. `workspaceActionKey`) are deliberately outside the commitment.
  static const committedKeys = [
    'fullName',
    'dateOfBirth',
    'documentType',
    'documentNumber',
    'issuedDate',
    'issuedBy',
    'permanentAddress',
    'currentAddress',
    'declaredAt',
  ];
  static const commitmentDomain = 'civiltrust-identity/self-declared/1';
  static const documentTypes = {
    'can-cuoc': 'Căn cước',
    'cccd': 'Căn cước công dân gắn chip',
    'ho-chieu': 'Hộ chiếu (Passport)',
  };

  static String shortDocumentLabel(String? type) => switch (type) {
    'ho-chieu' => 'Hộ chiếu',
    'cccd' => 'CCCD',
    'can-cuoc' => 'Căn cước',
    _ => 'Giấy tờ tùy thân',
  };

  final String fullName;
  final String dateOfBirth;
  final String documentType;
  final String documentNumber;
  final String issuedDate;
  final String issuedBy;
  final String permanentAddress;
  final String currentAddress;

  /// 32 random bytes so the commitment cannot be brute-forced from the
  /// low-entropy ID number. A new salt is used for every agreement.
  final String salt;
  final DateTime declaredAt;

  static String newSalt() => base64UrlNoPadding(
    List<int>.generate(32, (_) => Random.secure().nextInt(256)),
  );

  /// Collapses whitespace; names are upper-cased like on ID cards.
  static String clean(String value) =>
      value.trim().replaceAll(RegExp(r'\s+'), ' ');

  factory IdentityProfile.create({
    required String fullName,
    required String dateOfBirth,
    required String documentType,
    required String documentNumber,
    required String issuedDate,
    required String issuedBy,
    required String permanentAddress,
    required String currentAddress,
    DateTime? now,
  }) => IdentityProfile(
    fullName: clean(fullName).toUpperCase(),
    dateOfBirth: clean(dateOfBirth),
    documentType: documentType,
    documentNumber: documentType == 'ho-chieu'
        ? documentNumber.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase()
        : documentNumber.replaceAll(RegExp(r'\D'), ''),
    issuedDate: clean(issuedDate),
    issuedBy: clean(issuedBy),
    permanentAddress: clean(permanentAddress),
    currentAddress: clean(currentAddress),
    salt: newSalt(),
    declaredAt: (now ?? DateTime.now()).toUtc(),
  );

  /// Same person/details with a fresh salt and declaration time, for reuse in
  /// a new agreement without linking commitments across agreements.
  IdentityProfile renewed({DateTime? now}) => IdentityProfile(
    fullName: fullName,
    dateOfBirth: dateOfBirth,
    documentType: documentType,
    documentNumber: documentNumber,
    issuedDate: issuedDate,
    issuedBy: issuedBy,
    permanentAddress: permanentAddress,
    currentAddress: currentAddress,
    salt: newSalt(),
    declaredAt: (now ?? DateTime.now()).toUtc(),
  );

  factory IdentityProfile.fromJson(Map<String, dynamic> json) =>
      IdentityProfile(
        fullName: json['fullName'] as String,
        dateOfBirth: json['dateOfBirth'] as String,
        documentType: json['documentType'] as String,
        documentNumber: json['documentNumber'] as String,
        issuedDate: json['issuedDate'] as String,
        issuedBy: json['issuedBy'] as String,
        permanentAddress: json['permanentAddress'] as String,
        currentAddress: json['currentAddress'] as String,
        salt: json['commitmentSalt'] as String,
        declaredAt: DateTime.parse(json['declaredAt'] as String),
      );

  /// Attribute map stored in identity evidence and in the encrypted vault.
  Map<String, String> toJson() => {
    'fullName': fullName,
    'dateOfBirth': dateOfBirth,
    'documentType': documentType,
    'documentNumber': documentNumber,
    'issuedDate': issuedDate,
    'issuedBy': issuedBy,
    'permanentAddress': permanentAddress,
    'currentAddress': currentAddress,
    'declaredAt': declaredAt.toUtc().toIso8601String(),
    'commitmentSalt': salt,
  };

  String get commitment => selfDeclaredCommitment(toJson())!;

  String get documentIdCommitment =>
      documentIdCommitmentFor(salt, documentNumber);

  String get maskedNumber => maskDocumentNumber(documentNumber);

  /// Privacy-preserving attribute map shared with counterparty, PDF, and
  /// `.ctbundle`: censors the middle digits of `documentNumber` and includes
  /// `documentIdCommitment` so verifiers can still match the real ID later.
  Map<String, String> toRedactedJson() => {
    ...toJson(),
    'documentNumber': maskedNumber,
    'documentIdCommitment': documentIdCommitment,
  };

  /// Censors the middle characters of an ID/Passport number while keeping the
  /// prefix and suffix (e.g. `001095000001` -> `001******001`).
  static String maskDocumentNumber(String value) {
    final cleaned = value.trim();
    if (cleaned.length < 5) return '****';
    if (cleaned.length <= 6) {
      return '${cleaned.substring(0, 2)}'
          '${'*' * (cleaned.length - 4)}'
          '${cleaned.substring(cleaned.length - 2)}';
    }
    return '${cleaned.substring(0, 3)}'
        '${'*' * (cleaned.length - 6)}'
        '${cleaned.substring(cleaned.length - 3)}';
  }

  String get documentLabel => documentTypes[documentType] ?? 'Giấy tờ tùy thân';
}

/// Salted commitment over only the normalized document number, allowing
/// `verifyPartyDocumentId` to prove an ID matches without storing it plaintext.
String documentIdCommitmentFor(String salt, String documentNumber) {
  final normalized = documentNumber
      .replaceAll(RegExp(r'[^A-Za-z0-9]'), '')
      .toUpperCase();
  return const HashService().canonicalObjectHash({
    'domain': 'civiltrust-doc-id/v1',
    'documentNumber': normalized,
    'salt': salt,
  });
}

/// Agreement-scoped blinded card tag so we can detect if Party A and Party B
/// scanned the exact same CCCD/Passport within the same agreement without
/// exposing the plaintext ID number or linking across agreements.
String ceremonyPartyCardTag(String ceremonyId, String documentNumber) {
  final normalized = documentNumber
      .replaceAll(RegExp(r'[^A-Za-z0-9]'), '')
      .toUpperCase();
  return const HashService().canonicalObjectHash({
    'domain': 'civiltrust-same-card-guard/v1',
    'ceremonyId': ceremonyId,
    'documentNumber': normalized,
  });
}

/// Returns true if both party identity maps carry the same non-empty
/// agreement-scoped `partyCardTag`.
bool hasSamePartyCardTag(
  Map<String, dynamic> identityA,
  Map<String, dynamic> identityB,
) {
  final attrsA = identityA['attributes'];
  final attrsB = identityB['attributes'];
  if (attrsA is! Map || attrsB is! Map) return false;
  final tagA = attrsA['partyCardTag']?.toString() ?? '';
  final tagB = attrsB['partyCardTag']?.toString() ?? '';
  return tagA.isNotEmpty && tagA == tagB;
}

/// Recomputes the salted commitment from evidence attributes, or null when
/// required attributes are missing. Anyone holding the agreement (both
/// parties, a verifier with the ZIP) can check it; outsiders cannot invert it.
String? selfDeclaredCommitment(Map<String, dynamic> attributes) {
  final salt = attributes['commitmentSalt'];
  if (salt is! String || salt.length < 40) return null;
  final committed = <String, Object?>{};
  for (final key in IdentityProfile.committedKeys) {
    final value = attributes[key];
    if (value is! String) return null;
    committed[key] = value;
  }
  return const HashService().canonicalObjectHash({
    'domain': IdentityProfile.commitmentDomain,
    'attributes': committed,
    'salt': salt,
  });
}
