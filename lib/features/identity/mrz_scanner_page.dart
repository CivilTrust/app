import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../../ui/app_theme.dart';
import 'document_reader_parser.dart';
import 'mrz_camera_frame.dart';
import 'mrz_scan_file_stub.dart' if (dart.library.io) 'mrz_scan_file_io.dart';
import 'mrz_scan_gate.dart';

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

enum _ScanStage { searching, holding, confirmed }

/// Full-screen, in-app ID scanner.
///
/// The preview is streamed into on-device ML Kit OCR; frames are never written
/// to disk. A capture is triggered automatically once two consecutive frames
/// produce the same document code whose ICAO 9303 check digits validate (or via
/// automatic full-resolution still fallback), then immediately hands off to NFC
/// chip scanning.
class MrzScannerPage extends StatefulWidget {
  const MrzScannerPage({super.key});

  @override
  State<MrzScannerPage> createState() => _MrzScannerPageState();
}

class _MrzScannerPageState extends State<MrzScannerPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final MrzScanGate _gate = MrzScanGate();
  final GlobalKey _previewKey = GlobalKey();

  late final AnimationController _scanAnimation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1700),
  )..repeat(reverse: true);

  CameraController? _controller;
  TextRecognizer? _recognizer;
  Timer? _noticeTimer;
  Timer? _autoStillTimer;
  Timer? _focusTimer;

  bool _initializing = true;
  bool _processing = false;
  bool _finished = false;
  bool _torchOn = false;
  bool _capturingStill = false;
  int _stillAttempts = 0;
  int _consecutiveOcrErrors = 0;

  DateTime _lastProcessedAt = DateTime.fromMillisecondsSinceEpoch(0);
  _ScanStage _stage = _ScanStage.searching;
  String? _error;
  String? _notice;
  String? _lastOcrText;
  Offset? _focusTap;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]),
    );
    unawaited(_bootstrapCamera());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _noticeTimer?.cancel();
    _autoStillTimer?.cancel();
    _focusTimer?.cancel();
    unawaited(
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]),
    );
    _scanAnimation.dispose();
    final controller = _controller;
    final recognizer = _recognizer;
    _controller = null;
    _recognizer = null;
    if (controller != null) {
      unawaited(_disposeController(controller));
    }
    if (recognizer != null) {
      unawaited(recognizer.close());
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      final controller = _controller;
      if (controller != null) {
        unawaited(_stopStream(controller));
      }
    } else if (state == AppLifecycleState.resumed &&
        _controller != null &&
        !_initializing &&
        _error == null &&
        !_finished) {
      final controller = _controller!;
      if (!controller.value.isStreamingImages) {
        unawaited(_startStream(controller));
      }
    }
  }

  Future<void> _bootstrapCamera() async {
    if (!mounted) return;
    setState(() {
      _initializing = true;
      _error = null;
      _notice = null;
    });

    final previous = _controller;
    _controller = null;
    if (previous != null) {
      await _disposeController(previous);
    }

    try {
      _recognizer ??= TextRecognizer(script: TextRecognitionScript.latin);
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        throw CameraException(
          'cameraNotFound',
          'Không tìm thấy camera trên thiết bị.',
        );
      }
      final description = cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        description,
        ResolutionPreset.veryHigh,
        enableAudio: false,
        imageFormatGroup: defaultTargetPlatform == TargetPlatform.android
            ? ImageFormatGroup.nv21
            : ImageFormatGroup.bgra8888,
      );
      await controller.initialize();
      await controller.setFocusMode(FocusMode.auto);
      await controller.setExposureMode(ExposureMode.auto);
      try {
        await controller.setFlashMode(FlashMode.off);
      } catch (_) {
        // Some cameras expose no torch; the toggle will simply stay disabled.
      }

      if (!mounted) {
        await controller.dispose();
        return;
      }
      _gate.reset();
      _finished = false;
      setState(() {
        _controller = controller;
        _initializing = false;
        _stage = _ScanStage.searching;
      });
      await _startStream(controller);
    } on CameraException catch (e) {
      _fail(_cameraErrorMessage(e));
    } catch (e) {
      _fail('Không mở được camera: $e');
    }
  }

  String _cameraErrorMessage(CameraException error) {
    final code = error.code.toLowerCase();
    if (code.contains('accessdenied') || code.contains('permission')) {
      return 'Ứng dụng chưa được cấp quyền camera. Hãy bật quyền Camera cho CivilTrust trong Cài đặt, rồi thử lại.';
    }
    if (code.contains('notfound') || code.contains('unavailable')) {
      return 'Không tìm thấy camera khả dụng trên thiết bị này.';
    }
    return error.description ?? 'Không mở được camera (${error.code}).';
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _initializing = false;
      _error = message;
    });
  }

  Future<void> _startStream(CameraController controller) async {
    try {
      if (!controller.value.isStreamingImages) {
        await controller.startImageStream(_onFrame);
      }
    } catch (e) {
      _fail('Không khởi động được luồng camera: $e');
    }
  }

  Future<void> _stopStream(CameraController controller) async {
    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
    } catch (_) {
      // The controller may already be torn down.
    }
  }

  Future<void> _disposeController(CameraController controller) async {
    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
    } catch (_) {}
    try {
      await controller.dispose();
    } catch (_) {}
  }

  void _onFrame(CameraImage image) {
    final controller = _controller;
    final recognizer = _recognizer;
    if (controller == null ||
        recognizer == null ||
        _finished ||
        _processing ||
        _error != null) {
      return;
    }

    final now = DateTime.now();
    if (now.difference(_lastProcessedAt) < const Duration(milliseconds: 240)) {
      return;
    }
    _lastProcessedAt = now;
    _processing = true;

    final InputImage input;
    try {
      input = MrzCameraFrame.toInputImage(
        image: image,
        description: controller.description,
        deviceOrientation: controller.value.deviceOrientation,
      );
    } catch (_) {
      _processing = false;
      return;
    }
    unawaited(_recognize(recognizer, input));
  }

  Future<void> _recognize(TextRecognizer recognizer, InputImage input) async {
    try {
      final recognized = await recognizer.processImage(input);
      _consecutiveOcrErrors = 0;
      if (!mounted || _finished) return;
      _handleRecognizedText(recognized);
    } catch (_) {
      _consecutiveOcrErrors += 1;
      if (_consecutiveOcrErrors >= 6 && mounted && !_finished) {
        _consecutiveOcrErrors = 0;
        _showNotice(
          'Không đọc được khung hình. Hãy thử lại hoặc nhập thông tin thủ công.',
        );
      }
    } finally {
      _processing = false;
    }
  }

  void _handleRecognizedText(RecognizedText recognized, {bool force = false}) {
    final merged = _reconstructLinesFromBlocks(recognized);
    _lastOcrText = merged.trim().isNotEmpty ? merged : recognized.text;
    DocumentAutofillResult? result;
    for (final candidate in [merged, recognized.text]) {
      if (candidate.trim().isEmpty) continue;
      try {
        result = DocumentReaderParser.extractMrzFromOcrText(candidate);
        break;
      } on FormatException {
        // Try the next representation.
      }
    }

    if (result == null) {
      _gate.markUnreadable();
      if (force) {
        _showNotice(
          'Chưa đọc được mã giấy tờ. Hãy giữ máy chắc, đủ sáng và đưa vào khung.',
        );
      } else {
        _setStage(_ScanStage.searching);
      }
      return;
    }

    // A full-resolution still has already passed the same check-digit parser,
    // so it can be accepted without waiting for a second live frame.
    if (force) {
      _accept(result);
      return;
    }

    final decision = _gate.add(result);
    if (decision == MrzScanDecision.confirmed) {
      _accept(result);
    } else if (decision == MrzScanDecision.holding) {
      _setStage(_ScanStage.holding);
    } else {
      _setStage(_ScanStage.searching);
    }
  }

  /// Groups ML Kit [TextLine]s that sit on the same horizontal row so a single
  /// MRZ line split across multiple blocks is stitched back together.
  String _reconstructLinesFromBlocks(RecognizedText recognized) {
    final allLines = <TextLine>[
      for (final block in recognized.blocks) ...block.lines,
    ];
    if (allLines.isEmpty) return recognized.text;

    allLines.sort(
      (a, b) => a.boundingBox.center.dy.compareTo(b.boundingBox.center.dy),
    );

    final rows = <List<TextLine>>[];
    for (final line in allLines) {
      final cy = line.boundingBox.center.dy;
      final h = math.max(line.boundingBox.height, 8.0);
      List<TextLine>? targetRow;
      for (final row in rows) {
        final ref = row.first;
        final refCy = ref.boundingBox.center.dy;
        final refH = math.max(ref.boundingBox.height, 8.0);
        final tolerance = math.max(h, refH) * 0.6;
        if ((cy - refCy).abs() <= tolerance) {
          targetRow = row;
          break;
        }
      }
      if (targetRow != null) {
        targetRow.add(line);
      } else {
        rows.add([line]);
      }
    }

    final buffer = StringBuffer();
    for (final row in rows) {
      row.sort((a, b) => a.boundingBox.left.compareTo(b.boundingBox.left));
      buffer.writeln(row.map((l) => l.text).join());
    }
    return buffer.toString();
  }

  void _accept(DocumentAutofillResult result) {
    if (_finished) return;
    _finished = true;
    _autoStillTimer?.cancel();
    setState(() {
      _stage = _ScanStage.confirmed;
      _notice = null;
    });
    unawaited(HapticFeedback.mediumImpact());
    final controller = _controller;
    if (controller != null) {
      unawaited(_stopStream(controller));
    }
    Future<void>.delayed(const Duration(milliseconds: 900), () {
      if (!mounted) return;
      Navigator.of(context).pop(MrzScanOutcome.captured(result));
    });
  }

  /// Full-resolution still fallback. Live frames are fast but can miss small
  /// MRZ glyphs; a still gives ML Kit the best chance and handles autofocus and
  /// EXIF orientation correctly.
  void _scheduleStillFallback() {
    if (_finished || _capturingStill || _stillAttempts >= 3) return;
    _autoStillTimer?.cancel();
    _autoStillTimer = Timer(const Duration(milliseconds: 2200), () {
      if (!mounted ||
          _finished ||
          _capturingStill ||
          _stage == _ScanStage.holding ||
          _stage == _ScanStage.confirmed) {
        return;
      }
      unawaited(_captureStillAndRecognize());
    });
  }

  Future<void> _captureStillAndRecognize() async {
    final controller = _controller;
    final recognizer = _recognizer;
    if (controller == null ||
        recognizer == null ||
        _capturingStill ||
        _finished) {
      return;
    }
    _capturingStill = true;
    _autoStillTimer?.cancel();
    setState(() {
      _notice = 'Đang lấy nét để đọc giấy tờ…';
    });

    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
      try {
        await controller.setFocusPoint(const Offset(0.5, 0.7));
      } catch (_) {}
      // Give continuous autofocus a moment before reading the still.
      await Future<void>.delayed(const Duration(milliseconds: 350));
      final shot = await controller.takePicture();
      try {
        final input = InputImage.fromFilePath(shot.path);
        final recognized = await recognizer.processImage(input);
        if (!mounted || _finished) return;
        _handleRecognizedText(recognized, force: true);
      } finally {
        await deleteScanFile(shot.path);
      }
    } catch (_) {
      if (mounted && !_finished) {
        _showNotice('Không đọc được giấy tờ. Hãy giữ máy chắc và thử lại.');
      }
    } finally {
      _capturingStill = false;
      if (mounted && !_finished) {
        await _startStream(controller);
        _stillAttempts += 1;
        _scheduleStillFallback();
      }
    }
  }

  void _requestManualEntry() {
    if (_finished) return;
    Navigator.of(context).pop(const MrzScanOutcome.manualEntry());
  }

  void _cancel() {
    if (_finished) return;
    Navigator.of(context).pop(const MrzScanOutcome.cancelled());
  }

  Future<void> _toggleTorch() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final next = !_torchOn;
    try {
      await controller.setFlashMode(next ? FlashMode.torch : FlashMode.off);
      if (mounted) setState(() => _torchOn = next);
    } catch (_) {
      if (mounted) {
        _showNotice('Thiết bị không hỗ trợ bật đèn khi quét.');
      }
    }
  }

  void _focusAt(Offset localPosition, Size size) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final point = Offset(
      (localPosition.dx / math.max(size.width, 1)).clamp(0.0, 1.0),
      (localPosition.dy / math.max(size.height, 1)).clamp(0.0, 1.0),
    );
    setState(() => _focusTap = localPosition);
    _focusTimer?.cancel();
    _focusTimer = Timer(const Duration(milliseconds: 850), () {
      if (mounted) setState(() => _focusTap = null);
    });
    unawaited(_applyFocus(controller, point));
  }

  Future<void> _applyFocus(CameraController controller, Offset point) async {
    try {
      await controller.setFocusPoint(point);
      await controller.setExposurePoint(point);
      await controller.setFocusMode(FocusMode.auto);
    } catch (_) {
      // Tap-to-focus is best effort.
    }
  }

  void _setStage(_ScanStage stage) {
    if (!mounted || _stage == stage) return;
    setState(() => _stage = stage);
  }

  void _showNotice(String text) {
    if (!mounted) return;
    setState(() => _notice = text);
    _noticeTimer?.cancel();
    _noticeTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_initializing) _buildLoading() else ..._buildScanner(context),
          if (_initializing || _error != null) _buildErrorPanelIfNeeded(),
          _buildTopBar(),
          _buildSuccessFlash(),
        ],
      ),
    );
  }

  Widget _buildLoading() => const ColoredBox(
    color: Colors.black,
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: AppDarkColors.accent),
          SizedBox(height: 18),
          Text(
            'Đang khởi động camera…',
            style: TextStyle(color: Colors.white70),
          ),
        ],
      ),
    ),
  );

  List<Widget> _buildScanner(BuildContext context) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const [ColoredBox(color: Colors.black)];
    }
    return [
      _buildPreview(controller),
      Positioned.fill(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) =>
              _focusAt(details.localPosition, MediaQuery.sizeOf(context)),
          child: const SizedBox.expand(),
        ),
      ),
      Positioned.fill(
        child: IgnorePointer(
          child: AnimatedBuilder(
            animation: _scanAnimation,
            builder: (context, _) => LayoutBuilder(
              builder: (context, constraints) {
                final size = Size(constraints.maxWidth, constraints.maxHeight);
                final frame = _frameRect(size);
                return CustomPaint(
                  painter: _MrzOverlayPainter(
                    frame: frame,
                    band: _mrzBand(frame),
                    progress: _scanAnimation.value,
                    stage: _stage,
                  ),
                );
              },
            ),
          ),
        ),
      ),
      if (_focusTap != null) _buildFocusRing(),
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: _buildBottomPanel(context),
      ),
    ];
  }

  Widget _buildPreview(CameraController controller) {
    final size = MediaQuery.sizeOf(context);
    final scale = size.aspectRatio * controller.value.aspectRatio;
    return ClipRect(
      child: Transform.scale(
        scale: scale < 1 ? 1 / scale : scale,
        child: Center(key: _previewKey, child: CameraPreview(controller)),
      ),
    );
  }

  Rect _frameRect(Size size) {
    final panelReserve = size.height < 560 ? 150.0 : 250.0;
    final usableHeight = math.max(160.0, size.height - panelReserve - 80);
    final width = math.min(
      math.min(size.width - 32, 440.0),
      usableHeight * 1.5,
    );
    final height = width / 1.5;
    final center = Offset(size.width / 2, 72 + usableHeight / 2);
    return Rect.fromCenter(center: center, width: width, height: height);
  }

  Rect _mrzBand(Rect frame) => Rect.fromLTWH(
    frame.left + 10,
    frame.top + frame.height * 0.66,
    frame.width - 20,
    frame.height * 0.26,
  );

  Widget _buildFocusRing() {
    final point = _focusTap!;
    return Positioned(
      left: point.dx - 24,
      top: point.dy - 24,
      child: IgnorePointer(
        child: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: AppDarkColors.accent, width: 2),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              _GlassButton(
                icon: Icons.close,
                tooltip: 'Đóng',
                onPressed: _cancel,
              ),
              const Spacer(),
              _GlassButton(
                icon: _torchOn ? Icons.flash_on : Icons.flash_off,
                tooltip: _torchOn ? 'Tắt đèn' : 'Bật đèn',
                active: _torchOn,
                onPressed: _toggleTorch,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomPanel(BuildContext context) {
    final status = _statusPresentation();
    final hint = _notice ?? _stageHint;
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Color(0xe6000000)],
        ),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(20, 34, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: status.color.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: status.color.withValues(alpha: 0.55)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(status.icon, size: 16, color: status.color),
                  const SizedBox(width: 6),
                  Text(
                    status.label,
                    style: TextStyle(
                      color: status.color,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              hint,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white70,
                height: 1.35,
                fontSize: 13,
              ),
            ),
            if (kDebugMode &&
                _lastOcrText != null &&
                _lastOcrText!.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                'OCR: ${_lastOcrText!.replaceAll(RegExp(r"\s+"), " ").trim()}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white38, fontSize: 10),
              ),
            ],
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _BottomAction(
                  icon: Icons.keyboard_outlined,
                  label: 'Nhập tay',
                  onTap: _requestManualEntry,
                ),
                _BottomAction(
                  icon: _torchOn ? Icons.flash_on : Icons.flash_off,
                  label: _torchOn ? 'Đang bật' : 'Bật đèn',
                  active: _torchOn,
                  onTap: _toggleTorch,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  _StatusPresentation _statusPresentation() {
    return switch (_stage) {
      _ScanStage.searching => const _StatusPresentation(
        label: 'Đang quét giấy tờ',
        icon: Icons.qr_code_scanner,
        color: Colors.white,
      ),
      _ScanStage.holding => const _StatusPresentation(
        label: 'Đã nhận diện — giữ yên',
        icon: Icons.verified_outlined,
        color: AppDarkColors.accent,
      ),
      _ScanStage.confirmed => const _StatusPresentation(
        label: 'Đã nhận diện giấy tờ',
        icon: Icons.check_circle_outline,
        color: Color(0xff4ade80),
      ),
    };
  }

  String get _stageHint => switch (_stage) {
    _ScanStage.searching =>
      'Đưa mặt sau CCCD hoặc trang ảnh Hộ chiếu vào khung. Ứng dụng sẽ tự động lưu khi nhận diện xong.',
    _ScanStage.holding =>
      'Đang xác nhận thông tin giấy tờ. Giữ yên máy thêm một nhịp…',
    _ScanStage.confirmed =>
      'Đã lưu thông tin mở khóa chip. Hãy chạm thẻ CCCD / Hộ chiếu vào lưng điện thoại để quét NFC…',
  };

  Widget _buildErrorPanelIfNeeded() {
    if (_initializing) return const SizedBox.shrink();
    final message = _error;
    if (message == null) return const SizedBox.shrink();
    return ColoredBox(
      color: Colors.black.withValues(alpha: 0.86),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(28, 80, 28, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.no_photography_outlined,
                size: 52,
                color: Colors.white54,
              ),
              const SizedBox(height: 16),
              const Text(
                'Không mở được camera',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, height: 1.4),
              ),
              const SizedBox(height: 22),
              FilledButton.icon(
                onPressed: () => unawaited(_bootstrapCamera()),
                icon: const Icon(Icons.refresh),
                label: const Text('Thử lại'),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: _requestManualEntry,
                child: const Text(
                  'Nhập thông tin thủ công',
                  style: TextStyle(color: AppDarkColors.accent),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSuccessFlash() {
    if (_stage != _ScanStage.confirmed) return const SizedBox.shrink();
    return IgnorePointer(
      child: ColoredBox(
        color: const Color(0xff15803d).withValues(alpha: 0.28),
        child: Center(
          child: Container(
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
        ),
      ),
    );
  }
}

class _StatusPresentation {
  const _StatusPresentation({
    required this.label,
    required this.icon,
    required this.color,
  });
  final String label;
  final IconData icon;
  final Color color;
}

class _GlassButton extends StatelessWidget {
  const _GlassButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) => Material(
    color: active ? AppDarkColors.accent : Colors.black.withValues(alpha: 0.42),
    shape: const CircleBorder(),
    child: IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      icon: Icon(icon, size: 22, color: active ? Colors.black : Colors.white),
    ),
  );
}

class _BottomAction extends StatelessWidget {
  const _BottomAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: active
              ? AppDarkColors.accent
              : Colors.white.withValues(alpha: 0.14),
          shape: const CircleBorder(),
          child: IconButton(
            onPressed: onTap,
            tooltip: label,
            icon: Icon(icon, color: active ? Colors.black : Colors.white),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          style: const TextStyle(color: Colors.white70, fontSize: 12),
        ),
      ],
    ),
  );
}

class _MrzOverlayPainter extends CustomPainter {
  _MrzOverlayPainter({
    required this.frame,
    required this.band,
    required this.progress,
    required this.stage,
  });

  final Rect frame;
  final Rect band;
  final double progress;
  final _ScanStage stage;

  Color get _accent => switch (stage) {
    _ScanStage.confirmed => const Color(0xff4ade80),
    _ScanStage.holding => AppDarkColors.accent,
    _ScanStage.searching => Colors.white,
  };

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular(18);
    final rr = RRect.fromRectAndRadius(frame, radius);

    final scrim = Path()
      ..addRect(Offset.zero & size)
      ..addRRect(rr)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(
      scrim,
      Paint()..color = Colors.black.withValues(alpha: 0.66),
    );

    canvas.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = Colors.white.withValues(alpha: 0.55),
    );

    // MRZ band and its live scan line.
    final bandRr = RRect.fromRectAndRadius(band, const Radius.circular(10));
    canvas.drawRRect(bandRr, Paint()..color = _accent.withValues(alpha: 0.12));
    canvas.drawRRect(
      bandRr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = _accent.withValues(alpha: 0.75),
    );

    final lineY = band.top + band.height * progress;
    canvas.drawLine(
      Offset(band.left + 6, lineY),
      Offset(band.right - 6, lineY),
      Paint()
        ..color = _accent.withValues(alpha: 0.9)
        ..strokeWidth = 2,
    );

    // Corner brackets.
    final bracket = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..color = _accent;
    const arm = 26.0;
    final path = Path()
      ..moveTo(frame.left, frame.top + arm)
      ..lineTo(frame.left, frame.top + 6)
      ..quadraticBezierTo(frame.left, frame.top, frame.left + 6, frame.top)
      ..lineTo(frame.left + arm, frame.top)
      ..moveTo(frame.right - arm, frame.top)
      ..lineTo(frame.right - 6, frame.top)
      ..quadraticBezierTo(frame.right, frame.top, frame.right, frame.top + 6)
      ..lineTo(frame.right, frame.top + arm)
      ..moveTo(frame.right, frame.bottom - arm)
      ..lineTo(frame.right, frame.bottom - 6)
      ..quadraticBezierTo(
        frame.right,
        frame.bottom,
        frame.right - 6,
        frame.bottom,
      )
      ..lineTo(frame.right - arm, frame.bottom)
      ..moveTo(frame.left + arm, frame.bottom)
      ..lineTo(frame.left + 6, frame.bottom)
      ..quadraticBezierTo(
        frame.left,
        frame.bottom,
        frame.left,
        frame.bottom - 6,
      )
      ..lineTo(frame.left, frame.bottom - arm);
    canvas.drawPath(path, bracket);
  }

  @override
  bool shouldRepaint(_MrzOverlayPainter oldDelegate) =>
      oldDelegate.frame != frame ||
      oldDelegate.band != band ||
      oldDelegate.progress != progress ||
      oldDelegate.stage != stage;
}
