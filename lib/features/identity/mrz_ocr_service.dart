import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';

import 'document_reader_parser.dart';

/// Captures a temporary camera shot of the document MRZ (back of CCCD or
/// passport data page), runs on-device ML Kit OCR to extract and check-digit
/// validate the ICAO 9303 BAC key, and immediately deletes the temporary image.
class MrzOcrService {
  MrzOcrService({ImagePicker? picker}) : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  /// Returns the validated `mrzBacKey`, or `null` if the user cancelled the
  /// camera capture. Throws [FormatException] or [StateError] on OCR failure.
  Future<String?> captureAndExtractBacKey() async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      throw StateError(
        'Chụp MRZ chỉ hỗ trợ trên thiết bị Android / iOS.',
      );
    }

    final picked = await _picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 95,
      requestFullMetadata: false,
    );
    if (picked == null) return null;

    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final input = InputImage.fromFilePath(picked.path);
      final recognized = await recognizer.processImage(input);
      final parsed = DocumentReaderParser.extractMrzFromOcrText(
        recognized.text,
      );
      final key = parsed.mrzBacKey;
      if (key == null || key.isEmpty) {
        throw const FormatException('Không trích xuất được khóa BAC từ MRZ.');
      }
      return key;
    } finally {
      await recognizer.close();
      try {
        final file = File(picked.path);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    }
  }
}
