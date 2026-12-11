import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'easy_mrz_scanner_page.dart';
import 'mrz_scan_outcome.dart';

/// Opens the in-app MRZ scanner, which streams camera frames through on-device
/// ML Kit OCR and validates ICAO 9303 check digits before auto-capturing.
///
/// No photo is written to disk or uploaded: only the validated MRZ string is
/// returned to the caller, and it is used solely to unlock the NFC chip (BAC).
class MrzOcrService {
  const MrzOcrService();

  bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Returns the scanner outcome. Callers must treat [MrzScanOutcome.captured]
  /// with a null/invalid result as a failed scan.
  Future<MrzScanOutcome> scanMrz(BuildContext context) async {
    if (!isSupported) {
      throw StateError('Quét giấy tờ chỉ hỗ trợ trên thiết bị Android / iOS.');
    }
    final outcome = await Navigator.of(context).push<MrzScanOutcome>(
      MaterialPageRoute(
        builder: (_) => const EasyMrzScannerPage(),
        fullscreenDialog: true,
      ),
    );
    return outcome ?? const MrzScanOutcome.cancelled();
  }
}
