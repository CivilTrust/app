import 'dart:io';

/// Best-effort removal of the temporary still captured for OCR.
Future<void> deleteScanFile(String path) async {
  try {
    final file = File(path);
    if (await file.exists()) await file.delete();
  } catch (_) {
    // The OS/camera cache will eventually reclaim it.
  }
}
