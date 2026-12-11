import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';

import '../../app/flow_widgets.dart';
import '../../ui/app_theme.dart';
import '../../core/config/app_config.dart';
import '../../core/crypto/hash_service.dart';
import '../identity/csca_trust_store_loader.dart';
import '../identity/icao_pkd_parser.dart';
import '../signing/mock_party_signer.dart';
import '../signing/session_validator.dart';
import 'artifact_service.dart';
import 'bundle_verifier.dart';
import 'protected_bundle.dart';

export 'bundle_verifier.dart';

class VerifyBundlePage extends StatefulWidget {
  const VerifyBundlePage({required this.config, super.key});
  final AppConfig config;

  @override
  State<VerifyBundlePage> createState() => _VerifyBundlePageState();
}

class _VerifyBundlePageState extends State<VerifyBundlePage> {
  List<VerificationResult> results = const [];
  ArtifactBundle? bundle;
  String? documentHash;
  String? error;
  String? onlineNote;
  var busy = false;
  String _selectedParty = 'partyA';
  final _idCheckController = TextEditingController();
  VerificationResult? _idCheckResult;

  @override
  void dispose() {
    _idCheckController.dispose();
    super.dispose();
  }

  void _checkDocumentId() {
    final current = bundle;
    if (current == null) return;
    final isA = _selectedParty == 'partyA';
    final sig = isA
        ? current.evidence.session.partyA
        : current.evidence.session.partyB;
    setState(() {
      _idCheckResult = verifyPartyDocumentId(
        partySignature: sig,
        partyLabel: isA ? 'Bên A' : 'Bên B',
        rawInput: _idCheckController.text,
      );
    });
  }

  Future<void> verify() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['zip', 'ctbundle'],
    );
    if (picked == null) return;
    var rawBytes = await picked.readAsBytes();
    if (ProtectedBundleCodec.isProtectedBundle(rawBytes)) {
      if (!mounted) return;
      final password = await promptBundlePassword(context);
      if (password == null) return;
      try {
        rawBytes = await ProtectedBundleCodec.decryptZip(rawBytes, password);
      } catch (e) {
        if (!mounted) return;
        setState(() {
          error = e.toString();
          results = const [
            VerificationResult(
              'Mở khóa gói bảo vệ',
              'Sai mật khẩu hoặc gói đã bị hỏng.',
              VerificationLevel.invalid,
            ),
          ];
        });
        return;
      }
    }
    setState(() {
      busy = true;
      error = null;
      onlineNote = null;
      bundle = null;
      documentHash = null;
      results = const [];
      _idCheckResult = null;
    });
    try {
      final restored = ArtifactService(
        const HashService(),
      ).restoreBundle(rawBytes);
      await SessionValidator(
        const HashService(),
        MockPartySigner(),
      ).validate(restored.evidence.session, requirePartyB: true);
      CscaTrustStore? trustStore;
      try {
        trustStore = await CscaTrustStoreLoader.load();
      } catch (_) {}
      final baseResults = verificationResultsFor(
        restored.evidence,
        widget.config,
      );
      final chipResult = chipVerificationResultFor(
        restored.evidence,
        trustStore: trustStore,
      );
      final updatedResults = [
        for (final r in baseResults)
          if (r.label == chipResult.label) chipResult else r,
      ];
      if (!mounted) return;
      setState(() {
        bundle = restored;
        documentHash = restored.evidence.documentHash;
        results = updatedResults;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        error = exception.toString();
        results = const [
          VerificationResult(
            'Hồ sơ CivilTrust',
            'Không thể xác nhận tính toàn vẹn của gói được chọn.',
            VerificationLevel.invalid,
          ),
        ];
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> verifyOnline() async {
    final current = bundle;
    if (current == null || busy) return;
    setState(() {
      busy = true;
      onlineNote = null;
    });
    try {
      final outcome = await verifyManifestOnline(
        current.evidence,
        widget.config,
      );
      var updated = current;
      if (outcome.merkleProof != null) {
        updated = ArtifactService(const HashService()).attachProof(
          current,
          merkleProof: outcome.merkleProof!,
          anchorProof: outcome.anchorProof,
        );
      }
      final base = verificationResultsFor(updated.evidence, widget.config);
      final merged = [
        for (final row in base)
          if (row.label == 'Merkle proof')
            outcome.merkleResult
          else if (row.label == 'Blockchain')
            outcome.blockchainResult
          else
            row,
      ];
      if (!mounted) return;
      setState(() {
        bundle = updated;
        results = merged;
        onlineNote = outcome.summary;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => onlineNote = 'Không thể kiểm tra online: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> saveUpdatedZip() async {
    final current = bundle;
    if (current == null) return;
    await FileSaver.instance.saveFile(
      name: 'civiltrust-${current.evidence.session.draft.id}-verified',
      bytes: current.zip,
      fileExtension: 'zip',
      mimeType: MimeType.zip,
    );
  }

  @override
  Widget build(BuildContext context) {
    final canCheckOnline =
        bundle != null &&
        (widget.config.notaryEnabled || widget.config.hasRegistry);
    final hasProof = bundle?.evidence.merkleProof != null;
    return ListView(
      padding: AppLayout.pagePadding,
      children: [
        const FlowHeader(
          title: 'Kiểm tra hợp đồng',
          subtitle:
              'Chọn file bằng chứng bạn nhận được để biết hợp đồng còn nguyên vẹn hay đã bị sửa.',
        ),
        DropZone(
          icon: Icons.file_upload_outlined,
          title: 'Chọn file bằng chứng',
          subtitle: 'File .zip tải về khi hợp đồng hoàn tất',
          onTap: busy ? null : verify,
        ),
        const SizedBox(height: AppSpacing.lg),
        const TrustNotice(
          tone: AppTone.info,
          icon: Icons.lock_outline,
          title: 'Không cần đăng nhập. Kiểm tra hoàn toàn miễn phí.',
          message: 'Kiểm tra ngay trên máy; tệp hợp đồng không tải lên máy chủ.',
        ),
        const SizedBox(height: AppSpacing.lg),
        Builder(
          builder: (context) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton(
                onPressed: busy ? null : verify,
                child: const Text('Kiểm tra'),
              ),
              if (canCheckOnline) ...[
                const SizedBox(height: AppSpacing.sm),
                OutlinedButton.icon(
                  onPressed: busy ? null : verifyOnline,
                  icon: const Icon(Icons.verified_user_outlined),
                  label: const Text(
                    'Đối chiếu Notary & Blockchain (chỉ gửi mã băm)',
                  ),
                ),
              ],
              if (hasProof) ...[
                const SizedBox(height: AppSpacing.sm),
                OutlinedButton.icon(
                  onPressed: busy ? null : saveUpdatedZip,
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('Tải ZIP đã đính kèm Merkle proof'),
                ),
              ],
              if (busy) ...[
                const SizedBox(height: AppSpacing.md),
                const LinearProgressIndicator(),
              ],
              if (error != null) ...[
                const SizedBox(height: AppSpacing.sm),
                StatusMessage(error!, tone: AppTone.danger),
              ],
              if (onlineNote != null) ...[
                const SizedBox(height: AppSpacing.sm),
                StatusMessage(onlineNote!),
              ],
              if (documentHash != null) ...[
                const SizedBox(height: AppSpacing.md),
                SelectableText(
                  'Hash PDF: $documentHash',
                  style: const TextStyle(fontFamily: AppFonts.mono, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
        if (results.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          SectionCard(
            title: 'Kết quả theo từng lớp',
            icon: Icons.fact_check_outlined,
            child: Column(
              children: [for (final result in results) _ResultTile(result)],
            ),
          ),
        ],
        if (bundle != null) ...[
          const SizedBox(height: AppSpacing.md),
          SectionCard(
            title: 'Đối chiếu số CCCD / Hộ chiếu với hồ sơ',
            icon: Icons.badge_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Nhập số CCCD/Hộ chiếu (hoặc dán mã QR CCCD / MRZ / Chip JSON) để kiểm tra có khớp đúng số giấy tờ và mã cam kết identityCommitment của Bên A hoặc Bên B trong tệp hay không.',
                ),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'partyA', label: Text('Bên A')),
                    ButtonSegment(value: 'partyB', label: Text('Bên B')),
                  ],
                  selected: {_selectedParty},
                  onSelectionChanged: (next) => setState(() {
                    _selectedParty = next.first;
                    _idCheckResult = null;
                  }),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _idCheckController,
                  minLines: 1,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Số CCCD / Hộ chiếu hoặc QR / MRZ',
                    hintText: 'VD: 001099012345 hoặc chuỗi QR CCCD',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _checkDocumentId,
                  icon: const Icon(Icons.person_search_outlined),
                  label: const Text('Đối chiếu số giấy tờ'),
                ),
                if (_idCheckResult != null) ...[
                  const SizedBox(height: 12),
                  _ResultTile(_idCheckResult!),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _ResultTile extends StatelessWidget {
  const _ResultTile(this.result);
  final VerificationResult result;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final (icon, color, status) = switch (result.level) {
      VerificationLevel.valid => (
        Icons.check_circle,
        palette.signalText,
        'Hợp lệ',
      ),
      VerificationLevel.invalid => (
        Icons.cancel,
        palette.alertText,
        'Không hợp lệ',
      ),
      VerificationLevel.present => (
        Icons.info,
        AppTone.info.fg(context),
        'Có dữ liệu',
      ),
      VerificationLevel.unavailable => (
        Icons.remove_circle_outline,
        palette.muted,
        'Chưa có',
      ),
      VerificationLevel.notChecked => (
        Icons.help_outline,
        AppTone.warning.fg(context),
        'Chưa kiểm tra',
      ),
      VerificationLevel.notConfigured => (
        Icons.settings_outlined,
        AppTone.warning.fg(context),
        'Chưa cấu hình',
      ),
      VerificationLevel.unsupported => (
        Icons.report_outlined,
        AppTone.warning.fg(context),
        'Chưa hỗ trợ',
      ),
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: color),
      title: Text(
        result.label,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: Text(result.detail),
      trailing: Text(
        status,
        style: TextStyle(color: color, fontWeight: FontWeight.w700),
      ),
    );
  }
}
