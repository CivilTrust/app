import 'document_reader_parser.dart';

/// How the MRZ scanner page finished.
enum MrzScanExit { captured, cancelled, manualEntry }

/// Result handed back to [MrzOcrService].
class MrzScanOutcome {
  const MrzScanOutcome.captured(this.result) : exit = MrzScanExit.captured;
  const MrzScanOutcome.cancelled()
    : exit = MrzScanExit.cancelled,
      result = null;
  const MrzScanOutcome.manualEntry()
    : exit = MrzScanExit.manualEntry,
      result = null;

  final MrzScanExit exit;
  final DocumentAutofillResult? result;
}
