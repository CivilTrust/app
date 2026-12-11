import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../../core/crypto/hash_service.dart';
import '../../core/encoding/encoding_utils.dart';
import '../../core/models/identity_evidence.dart';
import '../../core/models/identity_profile.dart';
import 'cccd_dg13_parser.dart';
import 'csca_trust_store_loader.dart';
import 'document_reader_parser.dart';
import 'icao_pkd_parser.dart';
import 'identity_context.dart';
import 'identity_reader.dart';

/// Native Android `IsoDep` ICAO 9303 reader communicating over
/// `MethodChannel('civiltrust/nfc')`.
class AndroidNfcIdentityReader implements IdentityReader {
  AndroidNfcIdentityReader({
    MethodChannel? channel,
    this.mrzBacKey,
    this.trustStore,
  }) : _channel = channel ?? const MethodChannel('civiltrust/nfc');

  static const chipSource = 'icao9303-nfc';

  final MethodChannel _channel;
  String? mrzBacKey;
  final CscaTrustStore? trustStore;
  bool _reading = false;

  @override
  Future<bool> isSupported() async {
    try {
      final supported = await _channel.invokeMethod<bool>('isSupported');
      return supported ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<IdentityEvidence> read({
    required String role,
    IdentityContext? context,
  }) async {
    final key = mrzBacKey?.trim() ?? '';
    if (key.isEmpty) {
      throw const IdentityReaderException(
        'Cần quét mặt sau CCCD hoặc trang ảnh Hộ chiếu để làm khóa mở chip NFC.',
        code: IdentityErrorCode.misconfigured,
      );
    }

    final challengeSeed = context == null
        ? '$role:${DateTime.now().toUtc().toIso8601String()}'
        : '${context.ceremonyId}:${context.challengeId}:$role';
    final fullHash = hexToBytes(
      const HashService().keccakHex(utf8.encode(challengeSeed)),
    );
    final aaChallenge = Uint8List.sublistView(fullHash, 0, 8);
    final aaChallengeHex = bytesToHex(aaChallenge).replaceFirst('0x', '');

    final Map<Object?, Object?>? raw;
    _reading = true;
    try {
      raw = await _channel.invokeMethod<Map<Object?, Object?>>('readChip', {
        'mrzKey': key,
        'aaChallengeHex': aaChallengeHex,
      });
    } on PlatformException catch (e) {
      throw IdentityReaderException(
        e.message ?? 'Không đọc được chip NFC.',
        code: _mapErrorCode(e.code),
      );
    } finally {
      _reading = false;
    }

    if (raw == null) {
      throw const IdentityReaderException(
        'Chip NFC không trả dữ liệu.',
        code: IdentityErrorCode.authenticationFailed,
      );
    }

    final dg1B64 = raw['dg1Base64'] as String?;
    final sodB64 = raw['sodBase64'] as String?;
    if (dg1B64 == null || sodB64 == null) {
      throw const IdentityReaderException(
        'Thiếu EF.DG1 hoặc EF.SOD từ chip NFC.',
        code: IdentityErrorCode.authenticationFailed,
      );
    }

    final dg1Bytes = base64Decode(dg1B64);
    final sodBytes = base64Decode(sodB64);
    final dg13B64 = raw['dg13Base64'] as String?;
    final dg13Bytes = dg13B64 == null ? null : base64Decode(dg13B64);
    final mrz = DocumentReaderParser.extractMrzFromDg1(dg1Bytes);
    final parsed = DocumentReaderParser.parseMrz(mrz);

    final store = trustStore ?? await _tryLoadStore();
    final pa = Icao9303SodVerifier.verify(
      sodBytes: sodBytes,
      dg1Bytes: dg1Bytes,
      dg13Bytes: dg13Bytes,
      trustStore: store,
    );
    if (!pa.dg1HashValid || !pa.sodSignatureValid) {
      throw IdentityReaderException(
        'Dữ liệu EF.DG1/EF.SOD trên chip không hợp lệ: ${pa.details}',
        code: IdentityErrorCode.authenticationFailed,
      );
    }

    final dg15B64 = raw['dg15Base64'] as String?;
    final aaSigB64 = raw['aaSignatureBase64'] as String?;
    ActiveAuthResult? aa;
    if (dg15B64 != null && aaSigB64 != null) {
      aa = Icao9303ActiveAuthVerifier.verify(
        dg15Bytes: base64Decode(dg15B64),
        challenge8: aaChallenge,
        signature: base64Decode(aaSigB64),
      );
      if (!aa.verified) {
        throw IdentityReaderException(
          aa.details,
          code: IdentityErrorCode.authenticationFailed,
        );
      }
    }

    // Only trust DG13 fields after their hash matched EF.SOD. Otherwise the
    // address is ignored rather than presented as verified.
    final dg13Verified = dg13Bytes != null && pa.dg13HashValid == true;
    final residence = dg13Verified
        ? CccdDg13Parser.placeOfResidence(dg13Bytes) ?? ''
        : '';
    final issueDate = dg13Verified
        ? CccdDg13Parser.issuedDate(dg13Bytes) ?? parsed.issuedDate ?? ''
        : parsed.issuedDate ?? '';

    final profile = IdentityProfile.create(
      fullName: parsed.fullName,
      dateOfBirth: parsed.dateOfBirth ?? '',
      documentType: parsed.documentType,
      documentNumber: parsed.documentNumber,
      issuedDate: issueDate,
      issuedBy: parsed.issuedBy ?? (parsed.issuingCountry ?? 'ICAO 9303'),
      permanentAddress: residence.isNotEmpty
          ? residence
          : parsed.permanentAddress ?? '',
      currentAddress: residence.isNotEmpty
          ? residence
          : parsed.permanentAddress ?? '',
    );

    final assurance = (aa?.verified ?? false)
        ? IdentityAssurance.chipAuthenticated
        : (pa.cscaTrusted
              ? IdentityAssurance.dataAuthenticated
              : IdentityAssurance.read);

    return IdentityEvidence(
      source: chipSource,
      displayName: profile.fullName,
      documentNumberMasked: profile.maskedNumber,
      readAt: DateTime.now().toUtc(),
      chipAuthentication: (aa?.verified ?? false)
          ? 'active-auth-verified'
          : (pa.cscaTrusted ? 'passive-auth-verified' : 'sod-hash-only'),
      identityCommitment: profile.commitment,
      attributes: Map.unmodifiable({
        ...profile.toRedactedJson(),
        if (context != null)
          'partyCardTag': ceremonyPartyCardTag(
            context.ceremonyId,
            parsed.documentNumber,
          ),
      }),
      schemaVersion: 2,
      assurance: assurance,
      context: context,
      verifierId: pa.cscaSubjectDn ?? 'icao-9303-local',
      policyVersion: 'icao9303/v1',
      proof: {
        if (pa.dg1DigestBase64 != null) 'dg1Hash': pa.dg1DigestBase64,
        'sod': sodB64,
        if (dg15B64 != null) 'dg15': dg15B64,
        'aaChallengeHex': aaChallengeHex,
        if (aaSigB64 != null) 'aaSignature': aaSigB64,
        'cscaTrusted': pa.cscaTrusted,
        'activeAuthVerified': aa?.verified ?? false,
      },
    );
  }

  @override
  Future<void> cancel() async {
    if (!_reading) return;
    try {
      await _channel.invokeMethod<void>('cancel');
    } catch (_) {}
  }

  static Future<CscaTrustStore?> _tryLoadStore() async {
    try {
      return await CscaTrustStoreLoader.load();
    } catch (_) {
      return null;
    }
  }

  static IdentityErrorCode _mapErrorCode(String code) => switch (code) {
    'unsupported' => IdentityErrorCode.unsupported,
    'misconfigured' => IdentityErrorCode.misconfigured,
    'cancelled' => IdentityErrorCode.cancelled,
    'busy' => IdentityErrorCode.busy,
    'unsupportedCard' => IdentityErrorCode.unsupportedCard,
    'accessDenied' => IdentityErrorCode.accessDenied,
    _ => IdentityErrorCode.authenticationFailed,
  };
}
