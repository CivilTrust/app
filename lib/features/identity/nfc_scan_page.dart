import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models/identity_evidence.dart';
import '../../core/models/identity_profile.dart';
import '../../app/flow_widgets.dart';
import '../../ui/app_theme.dart';
import 'identity_context.dart';
import 'identity_reader.dart';
import 'identity_service.dart';
import 'mrz_ocr_service.dart';
import 'mrz_scan_outcome.dart';

/// Dedicated NFC scan screen. Keeps the NFC attempt, retry and error states
/// out of the MRZ card so a dropped tag does not look like a frozen form.
class NfcScanPage extends StatefulWidget {
  const NfcScanPage({
    required this.identityService,
    required this.identityContext,
    required this.consent,
    required this.roleLabel,
    this.profile,
    super.key,
  });

  final IdentityService identityService;
  final IdentityContext identityContext;
  final bool consent;
  final String roleLabel;
  final IdentityProfile? profile;

  static Future<IdentityEvidence?> show(
    BuildContext context, {
    required IdentityService identityService,
    required IdentityContext identityContext,
    required bool consent,
    required String roleLabel,
    IdentityProfile? profile,
  }) {
    return Navigator.of(context).push<IdentityEvidence>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => NfcScanPage(
          identityService: identityService,
          identityContext: identityContext,
          consent: consent,
          roleLabel: roleLabel,
          profile: profile,
        ),
      ),
    );
  }

  @override
  State<NfcScanPage> createState() => _NfcScanPageState();
}

enum _NfcStage { scanning, success, error }

class _NfcScanPageState extends State<NfcScanPage> {
  _NfcStage _stage = _NfcStage.scanning;
  String? _error;
  IdentityEvidence? _result;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    // Defer the first frame: when no BAC key is cached the scanner page is
    // pushed immediately, which must not happen during initState.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_scan());
    });
  }

  @override
  void dispose() {
    // Do not await: a native reader can take up to 2 s to unwind, and the
    // user must never see the screen freeze after pressing cancel.
    unawaited(widget.identityService.cancel());
    super.dispose();
  }

  Future<void> _scan() async {
    if (!mounted) return;
    setState(() {
      _stage = _NfcStage.scanning;
      _error = null;
    });
    if (!await _ensureBacKey()) return;
    try {
      final evidence = await widget.identityService.identify(
        context: widget.identityContext,
        consent: widget.consent,
        profile: widget.profile,
      );
      if (!mounted || _finished) return;
      _finished = true;
      setState(() {
        _stage = _NfcStage.success;
        _result = evidence;
      });
      unawaited(HapticFeedback.mediumImpact());
      Navigator.of(context).pop(evidence);
    } on IdentityReaderException catch (e) {
      if (!mounted || _finished) return;
      if (e.code == IdentityErrorCode.cancelled) {
        _close();
        return;
      }
      setState(() {
        _stage = _NfcStage.error;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted || _finished) return;
      setState(() {
        _stage = _NfcStage.error;
        _error = 'Không đọc được chip. Hãy thử lại.';
      });
    }
  }

  /// The native reader needs the MRZ-derived BAC key. Callers such as the
  /// workspace signing sheet may not have scanned the document yet, so collect
  /// it here (scanner UI + retry) instead of failing with
  /// "Cần quét mặt sau CCCD…" and leaving the user stuck.
  Future<bool> _ensureBacKey() async {
    if (widget.identityService.isMock ||
        widget.identityService.isManual ||
        widget.identityService.hasBacKey) {
      return true;
    }
    if (!mounted) return false;
    final outcome = await const MrzOcrService().scanMrz(context);
    if (!mounted || _finished) return false;
    final result = outcome.result;
    final bacKey = result?.mrzBacKey ?? '';
    if (outcome.exit == MrzScanExit.captured &&
        result?.checkDigitsValid == true &&
        bacKey.isNotEmpty) {
      widget.identityService.setBacKey(bacKey);
      return true;
    }
    if (outcome.exit == MrzScanExit.cancelled) {
      _close();
      return false;
    }
    setState(() {
      _stage = _NfcStage.error;
      _error = 'Chưa đọc được mã giấy tờ. Bấm “Thử lại” để quét lại mặt sau CCCD / trang ảnh hộ chiếu.';
    });
    return false;
  }

  void _close() {
    if (!mounted) return;
    unawaited(widget.identityService.cancel());
    Navigator.of(context).pop(null);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Hủy quét',
          icon: const Icon(Icons.close),
          onPressed: _close,
        ),
        title: Text('Quét chip ${widget.roleLabel}'),
        centerTitle: false,
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    child: _stage == _NfcStage.success
                        ? _successView()
                        : _stage == _NfcStage.error
                        ? _errorView()
                        : _scanningView(scheme),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              if (_stage == _NfcStage.error) ...[
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _scan,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Thử lại'),
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
              ],
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _close,
                  icon: const Icon(Icons.close),
                  label: const Text('Hủy quét'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _scanningView(ColorScheme scheme) => Column(
    key: const ValueKey('scanning'),
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      SizedBox(
        width: 110,
        height: 110,
        child: Stack(
          alignment: Alignment.center,
          children: [
            const SizedBox(
              width: 110,
              height: 110,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            Icon(Icons.nfc, size: 54, color: scheme.primary),
          ],
        ),
      ),
      const SizedBox(height: AppSpacing.lg),
      Text(
        widget.identityService.hasBacKey || widget.identityService.isMock
            ? 'Đang chờ chạm chip ${widget.roleLabel}'
            : 'Đang mở máy quét mã giấy tờ',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: AppSpacing.sm),
      Text(
        widget.identityService.hasBacKey || widget.identityService.isMock
            ? 'Đặt CCCD / Hộ chiếu vào mặt sau điện thoại và giữ yên. '
                  'Nếu thẻ bị xê dịch, bạn có thể thử lại mà không cần quét MRZ lại.'
            : 'Quét mặt sau CCCD / trang ảnh hộ chiếu để mở khóa chip. '
                  'Sau đó chạm thẻ vào mặt sau điện thoại.',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: scheme.onSurfaceVariant, height: 1.45),
      ),
      const SizedBox(height: AppSpacing.lg),
      const StatusMessage(
        'Đang mở kênh an toàn tới chip. Không rút thẻ ra giữa chừng.',
        tone: AppTone.info,
      ),
    ],
  );

  Widget _successView() => Column(
    key: const ValueKey('success'),
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Container(
        width: 100,
        height: 100,
        decoration: BoxDecoration(
          color: AppTone.success.bg(context),
          shape: BoxShape.circle,
        ),
        child: Icon(
          Icons.check_rounded,
          size: 60,
          color: AppTone.success.fg(context),
        ),
      ),
      const SizedBox(height: AppSpacing.lg),
      Text(
        'Đã xác thực chip ${widget.roleLabel}',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: AppSpacing.sm),
      Text(
        _result?.displayName ?? '',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyLarge,
      ),
      const SizedBox(height: AppSpacing.sm),
      const Text(
        'Đang điền thông tin vào hợp đồng…',
        textAlign: TextAlign.center,
      ),
    ],
  );

  Widget _errorView() => Column(
    key: const ValueKey('error'),
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Icon(Icons.error_outline, size: 64, color: AppTone.danger.fg(context)),
      const SizedBox(height: AppSpacing.md),
      Text('Chưa đọc được chip', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: AppSpacing.sm),
      StatusMessage(
        _error ?? 'Thẻ bị xê dịch hoặc phiên đọc đã hết hạn.',
        tone: AppTone.danger,
      ),
      const SizedBox(height: AppSpacing.sm),
      Text(
        'Đặt lại thẻ vào mặt sau điện thoại và bấm “Thử lại”. '
        'MRZ đã đọc vẫn được giữ, bạn không phải quét lại giấy tờ.',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );
}
