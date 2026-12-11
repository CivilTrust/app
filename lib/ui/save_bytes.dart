import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// Asks the user where to save [bytes] (SAF on Android, document picker on
/// iOS, save dialog on desktop, download on web) and writes the file there.
///
/// Returns the saved location, or null when the user cancels the dialog.
Future<Uri?> saveBytes({
  required String fileName,
  required Uint8List bytes,
  required String mimeType,
}) => FilePicker.saveFile(
  dialogTitle: 'Lưu tệp',
  fileName: fileName,
  bytes: bytes,
  mimeType: mimeType,
);
