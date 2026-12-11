import 'package:easy_mrz/easy_mrz.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mrz_parser/mrz_parser.dart';

import '../../ui/app_theme.dart';
import 'document_reader_parser.dart';
import 'mrz_scan_outcome.dart';
import 'mrz_td1_repair.dart';

/// Native live MRZ scanner backed by easy_mrz (Apple Vision on iOS,
/// CameraX + OCR-B Tesseract on Android). It replaces the ML Kit stream
/// pipeline, which was unreliable on some CameraX devices.
class EasyMrzScannerPage extends StatefulWidget {
  const EasyMrzScannerPage({super.key});

  @override
  State<EasyMrzScannerPage> createState() => _EasyMrzScannerPageState();
}

class _EasyMrzScannerPageState extends State<EasyMrzScannerPage> {
  MRZController? _controller;
  bool _finished = false;
  bool _ready = false;
  bool _torch = false;
  String? _error;
  DocumentAutofillResult? _successResult;
  final List<String> _rawMrzLines = [];

  @override
  void initState() {
    super.initState();
    // easy_mrz owns the CameraX session. Do not touch the separate
    // camera/camera_android plugin here: two camera implementations on the
    // same activity can make the CameraX analyser receive unavailable/garbled
    // frames. The native plugin reports a camera-permission error itself.
    _ready = true;
  }

  void _onController(MRZController controller) {
    _controller = controller;
    controller.onParsed = _onParsed;
    controller.onRawText = _onRawOcrText;
    controller.onError = (message) {
      if (!mounted || _finished) return;
      setState(() => _error = message);
    };
    controller.startPreview();
  }

  void _onParsed(MRZResult result) {
    // The package parser is passport/TD3-oriented. CCCD/TD1 is handled by the
    // raw-fragment repair below, so only accept genuine passport results here.
    if (result.documentType.toUpperCase() != 'P') return;
    _acceptResult(_toAutofill(result));
  }

  void _onRawOcrText(String text) {
    if (!mounted || _finished) return;
    final lines = text
        .replaceAll('\r', '\n')
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (lines.isEmpty) return;
    for (final line in lines) {
      if (!_rawMrzLines.contains(line)) _rawMrzLines.add(line);
    }
    while (_rawMrzLines.length > 12) {
      _rawMrzLines.removeAt(0);
    }
    final repaired = MrzTd1Repair.repair(_rawMrzLines);
    if (repaired != null) _acceptResult(repaired);
  }

  void _acceptResult(DocumentAutofillResult result) {
    if (!mounted || _finished) return;
    _finished = true;
    _controller?.stopPreview();
    HapticFeedback.mediumImpact();
    Navigator.of(context).pop(MrzScanOutcome.captured(result));
  }

  DocumentAutofillResult _toAutofill(MRZResult result) {
    final isPassport = result.documentType.toUpperCase() == 'P';
    final dateOfBirth = _formatDate(result.birthDate);
    final expiry = _formatDate(result.expiryDate);
    final fullName = '${result.surnames} ${result.givenNames}'
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');
    return DocumentAutofillResult(
      sourceKind: isPassport
          ? DocumentAutofillSource.mrzPassport
          : DocumentAutofillSource.mrzCccd,
      documentType: isPassport ? 'ho-chieu' : 'cccd',
      documentNumber: result.documentNumber,
      fullName: fullName,
      dateOfBirth: dateOfBirth,
      expiryDate: expiry,
      issuingCountry: result.countryCode,
      nationality: result.nationalityCountryCode,
      gender: switch (result.sex) {
        Sex.male => 'Nam',
        Sex.female => 'Nữ',
        Sex.none => null,
      },
      mrzBacKey: DocumentReaderParser.buildBacKey(
        documentNumber: result.documentNumber,
        birthDate: result.birthDate,
        expiryDate: result.expiryDate,
      ),
      checkDigitsValid: true,
    );
  }

  String _formatDate(DateTime value) =>
      '${value.day.toString().padLeft(2, '0')}/'
      '${value.month.toString().padLeft(2, '0')}/'
      '${value.year}';

  void _toggleTorch() {
    final controller = _controller;
    if (controller == null) return;
    if (_torch) {
      controller.flashlightOff();
    } else {
      controller.flashlightOn();
    }
    setState(() => _torch = !_torch);
  }

  @override
  void dispose() {
    try {
      _controller?.stopPreview();
    } catch (_) {}
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_ready)
            MRZScanner(withOverlay: true, onControllerCreated: _onController)
          else
            const Center(
              child: CircularProgressIndicator(color: AppDarkColors.accent),
            ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _RoundButton(
                    icon: Icons.close,
                    tooltip: 'Đóng',
                    onTap: () =>
                        Navigator.of(context)
                            .pop(const MrzScanOutcome.cancelled()),
                  ),
                  const Spacer(),
                  _RoundButton(
                    icon: _torch ? Icons.flash_on : Icons.flash_off,
                    tooltip: _torch ? 'Tắt đèn' : 'Bật đèn',
                    active: _torch,
                    onTap: _toggleTorch,
                  ),
                ],
              ),
            ),
          ),
          if (_error != null)
            Align(
              alignment: Alignment.bottomCenter,
              child: SafeArea(
                child: Container(
                  margin: const EdgeInsets.all(16),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
              ),
            ),
          if (_successResult != null)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black.withValues(alpha: 0.78),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 96,
                        height: 96,
                        decoration: const BoxDecoration(
                          color: Color(0xff15803d),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.check_rounded,
                          size: 58,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        'Đã đọc MRZ',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Đang mở khóa chip ${_successResult!.documentNumber}…',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) => Material(
    color: active ? AppDarkColors.accent : Colors.black.withValues(alpha: 0.45),
    shape: const CircleBorder(),
    child: IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      icon: Icon(icon, color: active ? Colors.black : Colors.white),
    ),
  );
}
