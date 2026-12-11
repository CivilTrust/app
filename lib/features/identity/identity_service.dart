import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/models/identity_evidence.dart';
import '../../core/models/identity_profile.dart';
import 'android_nfc_identity_reader.dart';
import 'identity_context.dart';
import 'identity_reader.dart';
import 'ios_identity_reader.dart';
import 'mock_identity_reader.dart';

enum IdentityMode {
  /// Signer types their own details (default). No chip read, no mock data.
  manual,
  mock,
  nativeLab,
  verifiedNative;

  static IdentityMode parse(String value) => switch (value) {
    'manual' => manual,
    'mock' => mock,
    'native-lab' => nativeLab,
    'verified-native' => verifiedNative,
    _ => throw const FormatException('IDENTITY_MODE không hợp lệ.'),
  };
}

/// Verification must be independent of a reader's self-reported assurance.
/// A future trusted verifier must also check challenge/role/key bindings.
abstract interface class IdentityVerifier {
  Future<void> verify(IdentityEvidence evidence, IdentityContext context);
}

class UnconfiguredIdentityVerifier implements IdentityVerifier {
  const UnconfiguredIdentityVerifier();
  @override
  Future<void> verify(
    IdentityEvidence evidence,
    IdentityContext context,
  ) async {
    throw const IdentityReaderException(
      'Chưa cấu hình verifier CCCD đáng tin cậy.',
      code: IdentityErrorCode.verifierUnavailable,
    );
  }
}

class IdentityCapability {
  const IdentityCapability(this.available, this.message, [this.error]);
  final bool available;
  final String message;
  final IdentityErrorCode? error;
}

class IdentityService {
  IdentityService({
    required this.mode,
    required this.reader,
    this.isNativeIos = false,
    this.isNativeAndroid = false,
    this.timeout = const Duration(seconds: 45),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  factory IdentityService.forMode(IdentityMode mode) {
    final isIos = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    return IdentityService(
      mode: mode,
      reader: mode == IdentityMode.mock
          ? MockIdentityReader()
          : (mode != IdentityMode.manual && isAndroid)
          ? AndroidNfcIdentityReader()
          : IosIdentityReader(),
      isNativeIos: isIos,
      isNativeAndroid: isAndroid,
    );
  }

  final IdentityMode mode;
  final IdentityReader reader;
  final DateTime Function() _clock;
  final bool isNativeIos;
  final bool isNativeAndroid;
  final Duration timeout;
  Completer<void>? _cancellation;
  bool _busy = false;
  bool _disposed = false;

  bool get isMock => mode == IdentityMode.mock;
  bool get isManual => mode == IdentityMode.manual;

  /// BAC key for the current agreement-creation session. Kept in memory so
  /// the user can retry a disturbed NFC tap without rescanning the MRZ.
  String? _sessionBacKey;

  bool get hasBacKey => (_sessionBacKey ?? '').isNotEmpty;

  /// Configures the ICAO 9303 BAC unlock key on native Android NFC readers.
  void setBacKey(String bacKey) {
    final key = bacKey.trim();
    _sessionBacKey = key.isEmpty ? null : key;
    final activeReader = reader;
    if (activeReader is AndroidNfcIdentityReader) {
      activeReader.mrzBacKey = key.isEmpty ? null : key;
    }
  }

  IdentityEvidence? _lastEvidence;

  /// Identity captured in this session (MRZ + chip or self-declared). Used to
  /// sign without scanning a second time when the same person already verified.
  IdentityEvidence? get lastEvidence => _lastEvidence;

  /// The MRZ-derived BAC key, or null if the document has not been scanned
  /// in this session. Persisted with the encrypted record so later signing
  /// steps only need a chip tap, not another document scan.
  String? get bacKey => _sessionBacKey;

  /// Clears the BAC key when the agreement/template/role changes or the user
  /// cancels the creation session. The MRZ must then be scanned again.
  void clearBacKey() {
    _sessionBacKey = null;
    final activeReader = reader;
    if (activeReader is AndroidNfcIdentityReader) {
      activeReader.mrzBacKey = null;
    }
  }

  String get notice => isManual
      ? 'Bạn tự nhập thông tin theo giấy tờ tùy thân. Ứng dụng không đọc chip và không xác minh với cơ quan cấp; thông tin được ghi là "tự khai".'
      : isMock
      ? 'Dữ liệu mô phỏng; không đọc hoặc xác thực chip CCCD. Không nhập CCCD thật.'
      : isNativeAndroid
      ? 'Chế độ NFC thật (Android IsoDep): không cho tự gõ tay; chạm chip CCCD/Hộ chiếu để kiểm tra EF.SOD + Active Auth.'
      : 'NFC native chưa sẵn sàng: thiếu SDK/verifier và bản iOS đã ký. Không tự chuyển sang mock; chưa đọc hoặc upload CCCD thật.';

  Future<IdentityCapability> capability() async {
    if (isManual) {
      return const IdentityCapability(true, 'Nhập thông tin tự khai.');
    }
    if (!isMock && !isNativeIos && !isNativeAndroid) {
      return const IdentityCapability(
        false,
        'Đọc NFC cần app Android/iOS native, không chạy trên Web/Windows.',
        IdentityErrorCode.unsupported,
      );
    }
    bool supported;
    try {
      supported = await reader.isSupported().timeout(timeout);
    } catch (_) {
      return const IdentityCapability(
        false,
        'Không kiểm tra được adapter; hãy kiểm cấu hình SDK.',
        IdentityErrorCode.misconfigured,
      );
    }
    if (!supported) {
      return const IdentityCapability(
        false,
        'Core NFC/SDK CCCD chưa được cấu hình trên thiết bị.',
        IdentityErrorCode.misconfigured,
      );
    }
    return IdentityCapability(
      true,
      isMock
          ? 'Chỉ có reader mô phỏng.'
          : 'Reader khả dụng; chưa phải kết quả xác thực CCCD.',
    );
  }

  /// Builds self-declared evidence bound to a fresh signing [context].
  IdentityEvidence _selfDeclared(
    IdentityProfile profile,
    IdentityContext context,
  ) => IdentityEvidence(
    source: IdentityEvidence.selfDeclaredSource,
    displayName: profile.fullName,
    documentNumberMasked: profile.maskedNumber,
    readAt: _clock().toUtc(),
    chipAuthentication: 'not-performed',
    identityCommitment: profile.commitment,
    attributes: Map.unmodifiable(profile.toJson()),
    schemaVersion: 2,
    assurance: IdentityAssurance.selfDeclared,
    context: context,
    verifierId: 'none',
    policyVersion: 'self-declared/1',
  );

  Future<IdentityEvidence> identify({
    required IdentityContext context,
    required bool consent,
    IdentityProfile? profile,
  }) async {
    if (isManual) {
      if (_disposed) {
        throw const IdentityReaderException(
          'Reader đã đóng.',
          code: IdentityErrorCode.cancelled,
        );
      }
      if (!consent) {
        throw const IdentityReaderException(
          'Cần đồng ý xử lý thông tin cá nhân trước khi tiếp tục.',
          code: IdentityErrorCode.consentRequired,
        );
      }
      if (profile == null) {
        throw const IdentityReaderException(
          'Chưa có thông tin cá nhân. Hãy nhập và xác nhận thông tin.',
          code: IdentityErrorCode.misconfigured,
        );
      }
      if (!context.isValidAt(_clock())) {
        throw const IdentityReaderException(
          'Phiên xác nhận đã hết hạn. Hãy xác nhận lại.',
          code: IdentityErrorCode.expired,
        );
      }
      final evidence = _selfDeclared(profile, context);
      _lastEvidence = evidence;
      return evidence;
    }
    if (_disposed) {
      throw const IdentityReaderException(
        'Reader đã đóng.',
        code: IdentityErrorCode.cancelled,
      );
    }
    if (!consent) {
      throw const IdentityReaderException(
        'Cần đồng ý trước khi đọc danh tính.',
        code: IdentityErrorCode.consentRequired,
      );
    }
    if (_busy) {
      throw const IdentityReaderException(
        'Đang có lượt đọc.',
        code: IdentityErrorCode.busy,
      );
    }
    if (!context.isValidAt(_clock())) {
      throw const IdentityReaderException(
        'Challenge hết hạn hoặc không hợp lệ.',
        code: IdentityErrorCode.expired,
      );
    }
    _busy = true;
    final cancellation = Completer<void>();
    _cancellation = cancellation;
    try {
      final operation =
          () async {
            final available = await capability();
            if (_disposed || cancellation.isCompleted) {
              throw const IdentityReaderException(
                'Đã hủy đọc danh tính.',
                code: IdentityErrorCode.cancelled,
              );
            }
            if (!available.available) {
              throw IdentityReaderException(
                available.message,
                code: available.error!,
              );
            }
            // iOS CoreNFC remains gated at G1 until Apple signing & CoreNFC bridge exist.
            // Android IsoDep (isNativeAndroid) runs real ICAO 9303 BAC + SOD + DG15.
            if (!isMock && !isNativeAndroid) {
              throw const IdentityReaderException(
                'Luồng CCCD thật chưa được mở ở G1.',
                code: IdentityErrorCode.verifierUnavailable,
              );
            }
            if (!isMock && isNativeAndroid) {
              final r = reader;
              final evidence = r is AndroidNfcIdentityReader
                  ? await r.read(role: context.role, context: context)
                  : await r.read(role: context.role);
              if (mode == IdentityMode.verifiedNative &&
                  !evidence.isChipVerified) {
                throw const IdentityReaderException(
                  'Chế độ verified-native yêu cầu xác thực chip ICAO 9303 (CSCA SOD hoặc Active Auth).',
                  code: IdentityErrorCode.authenticationFailed,
                );
              }
              _lastEvidence = evidence;
              return evidence;
            }
            final evidence = await reader.read(role: context.role);
            if (evidence.source != 'mock' ||
                evidence.chipAuthentication != 'mock' ||
                evidence.assurance != IdentityAssurance.mock ||
                evidence.proof != null) {
              throw const IdentityReaderException(
                'Reader mock trả dữ liệu không đúng chế độ.',
                code: IdentityErrorCode.authenticationFailed,
              );
            }
            final mockEvidence = IdentityEvidence(
              source: 'mock',
              displayName: evidence.displayName,
              documentNumberMasked: evidence.documentNumberMasked,
              readAt: _clock().toUtc(),
              chipAuthentication: 'mock',
              identityCommitment: evidence.identityCommitment,
              attributes: Map.unmodifiable(evidence.attributes),
              schemaVersion: 2,
              assurance: IdentityAssurance.mock,
              context: context,
              verifierId: 'mock-only',
              policyVersion: 'mock-v2',
            );
            _lastEvidence = mockEvidence;
            return mockEvidence;
          }().whenComplete(() {
            _busy = false;
          });
      final result = await Future.any<IdentityEvidence>([
        operation,
        cancellation.future.then<IdentityEvidence>(
          (_) => throw const IdentityReaderException(
            'Đã hủy đọc danh tính.',
            code: IdentityErrorCode.cancelled,
          ),
        ),
      ]).timeout(timeout);
      if (_disposed || cancellation.isCompleted) {
        throw const IdentityReaderException(
          'Đã hủy đọc danh tính.',
          code: IdentityErrorCode.cancelled,
        );
      }
      if (!context.isValidAt(_clock())) {
        throw const IdentityReaderException(
          'Challenge hết hạn.',
          code: IdentityErrorCode.expired,
        );
      }
      return result;
    } on TimeoutException {
      await _cancelReader();
      throw const IdentityReaderException(
        'Hết thời gian đọc danh tính.',
        code: IdentityErrorCode.timeout,
      );
    } on IdentityReaderException {
      rethrow;
    } catch (_) {
      throw const IdentityReaderException(
        'Không đọc được danh tính. Không lưu hoặc hiển thị dữ liệu lỗi từ reader.',
        code: IdentityErrorCode.authenticationFailed,
      );
    } finally {
      if (identical(_cancellation, cancellation)) _cancellation = null;
    }
  }

  /// Fail closed until a real verifier/trust policy is integrated in G3.
  Future<void> verifyForNativeUse(
    IdentityEvidence evidence,
    IdentityContext context,
  ) => const UnconfiguredIdentityVerifier().verify(evidence, context);

  Future<void> cancel() async {
    final cancellation = _cancellation;
    if (cancellation != null && !cancellation.isCompleted) {
      cancellation.complete();
    }
    await _cancelReader();
  }

  Future<void> _cancelReader() async {
    try {
      await reader.cancel().timeout(const Duration(seconds: 2));
    } catch (_) {
      /* Reader remains busy until its operation drains; no raw SDK error/PII. */
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    clearBacKey();
    await cancel();
  }
}
