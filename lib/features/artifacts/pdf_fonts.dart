import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/widgets.dart' as pw;

/// Bundled BeVietnamPro bytes for the evidence PDF.
///
/// `PdfGoogleFonts` fetches the font over the network on first use (a stall on
/// the first finalize) and the result cannot be shared with a background
/// isolate. The app already ships these fonts, so the bytes are loaded once
/// from the asset bundle and can be handed to an isolate.
class PdfFonts {
  PdfFonts({required this.regularBytes, required this.boldBytes});

  final Uint8List regularBytes;
  final Uint8List boldBytes;

  pw.Font? _regular;
  pw.Font? _bold;

  pw.Font get regular =>
      _regular ??= pw.Font.ttf(ByteData.sublistView(regularBytes));
  pw.Font get bold => _bold ??= pw.Font.ttf(ByteData.sublistView(boldBytes));

  static PdfFonts? _cached;

  /// Loads the bundled TTFs (main isolate only: uses the asset bundle).
  static Future<PdfFonts> load() async {
    final cached = _cached;
    if (cached != null) return cached;
    final regular = await rootBundle.load(
      'assets/fonts/BeVietnamPro-Regular.ttf',
    );
    final bold = await rootBundle.load('assets/fonts/BeVietnamPro-Bold.ttf');
    return _cached = PdfFonts(
      regularBytes: regular.buffer.asUint8List(
        regular.offsetInBytes,
        regular.lengthInBytes,
      ),
      boldBytes: bold.buffer.asUint8List(
        bold.offsetInBytes,
        bold.lengthInBytes,
      ),
    );
  }
}
