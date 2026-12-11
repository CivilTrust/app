import 'document_reader_parser.dart';

/// Result of feeding one OCR frame into [MrzScanGate].
enum MrzScanDecision {
  /// No usable MRZ in the frame yet.
  searching,

  /// A structurally valid MRZ was read; waiting for a stable confirmation.
  holding,

  /// The same MRZ was read consistently enough to auto-capture.
  confirmed,
}

/// Debounces noisy per-frame OCR into a single confident MRZ capture.
///
/// A frame is only accepted when [DocumentAutofillResult.checkDigitsValid] is
/// true, so a rectangle that merely "looks like" a document cannot trigger the
/// shutter. Two or more reads of the exact same BAC key within
/// [stabilityWindow] are required by default.
class MrzScanGate {
  MrzScanGate({
    this.requiredStableReads = 2,
    this.stabilityWindow = const Duration(seconds: 2),
  }) : assert(requiredStableReads > 0);

  final int requiredStableReads;
  final Duration stabilityWindow;

  DocumentAutofillResult? _candidate;
  int _stableReads = 0;
  DateTime? _lastReadAt;

  DocumentAutofillResult? get candidate => _candidate;

  int get stableReads => _stableReads;

  /// Feeds one parsed result. Pass [at] in tests to control the clock.
  MrzScanDecision add(DocumentAutofillResult result, {DateTime? at}) {
    final key = result.mrzBacKey;
    if (result.checkDigitsValid != true || key == null || key.isEmpty) {
      reset();
      return MrzScanDecision.searching;
    }

    final now = at ?? DateTime.now();
    final sameDocument = _candidate?.mrzBacKey == key;
    final recent =
        _lastReadAt != null && now.difference(_lastReadAt!) <= stabilityWindow;

    if (sameDocument && recent) {
      _stableReads += 1;
      _candidate = result;
    } else {
      _candidate = result;
      _stableReads = 1;
    }
    _lastReadAt = now;

    return _stableReads >= requiredStableReads
        ? MrzScanDecision.confirmed
        : MrzScanDecision.holding;
  }

  /// Records a frame with no readable MRZ without discarding a candidate that
  /// was read moments ago. The stability window expires stale candidates.
  void markUnreadable({DateTime? at}) {
    if (_lastReadAt == null) return;
    final now = at ?? DateTime.now();
    if (now.difference(_lastReadAt!) > stabilityWindow) {
      reset();
    }
  }

  void reset() {
    _candidate = null;
    _stableReads = 0;
    _lastReadAt = null;
  }
}
