import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../core/crypto/hash_service.dart';
import '../../core/encoding/encoding_utils.dart';
import '../../core/formatting/display_formatters.dart';
import '../../core/models/agreement.dart';
import '../../core/models/identity_evidence.dart';
import 'evidence_manifest.dart';
import '../workspace/workflow_rules.dart';
import '../workspace/payer_proposal.dart';
import '../payment/payment_details.dart';

class ArtifactBundle {
  const ArtifactBundle({
    required this.pdf,
    required this.evidence,
    required this.zip,
  });
  final Uint8List pdf;
  final EvidenceManifest evidence;
  final Uint8List zip;
}

class ArtifactService {
  ArtifactService(
    this._hash, {
    Future<pw.Font> Function()? regularFont,
    Future<pw.Font> Function()? boldFont,
  }) : _regularFont = regularFont ?? PdfGoogleFonts.notoSansRegular,
       _boldFont = boldFont ?? PdfGoogleFonts.notoSansBold;
  final HashService _hash;
  final Future<pw.Font> Function() _regularFont;
  final Future<pw.Font> Function() _boldFont;

  Future<ArtifactBundle> build(SigningSession session) async {
    final payer = WorkflowRules.isPayerProposal(session.draft);
    // B may seal an "unconfirmed transfer" bundle while A has not confirmed
    // (awaitingReceipt) or after escalation (paymentDisputed); the PDF then
    // states that receipt is NOT confirmed.
    final unconfirmed = _isUnconfirmedTransfer(session);
    if (session.partyA == null ||
        session.partyB == null ||
        (!payer && session.payment == null && !unconfirmed)) {
      throw StateError('Cần đủ hai chữ ký và xác nhận thanh toán.');
    }
    // Only mock (legacy) or self-declared identities may be exported; chip-
    // verified identities stay blocked until a reviewed proof policy exists.
    for (final signature in [session.partyA!, session.partyB!]) {
      final evidence = IdentityEvidence.fromJson(signature.identity);
      if (!evidence.acceptedForSigning) {
        throw StateError(
          'Loại danh tính này không cho xuất ra PDF/ZIP; chỉ hỗ trợ tự khai hoặc dữ liệu mô phỏng cũ.',
        );
      }
    }
    final evidenceHash = _hash.keccakHex(
      utf8.encode(canonicalJson(session.toJson())),
    );
    final pdf = await _buildPdf(session, evidenceHash);
    final documentHash = _hash.keccakHex(pdf);
    final evidence = EvidenceManifest(
      schema: payer
          ? EvidenceManifest.payerSchema
          : session.partyA!.schemaVersion == 2 &&
                session.partyB!.schemaVersion == 2
          ? EvidenceManifest.currentSchema
          : EvidenceManifest.legacySchema,
      documentHash: documentHash,
      evidenceHash: evidenceHash,
      // An unconfirmed-transfer bundle keeps its real state so importers can
      // tell it apart from a receipt-confirmed one.
      session: payer || unconfirmed
          ? session
          : session.copyWith(state: AgreementState.committedPendingAnchor),
      signedSnapshotHash: payer
          ? _hash.canonicalObjectHash(signedSnapshot(session).toJson())
          : null,
    );
    final evidenceBytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(evidence.toJson()),
    );
    final archive = Archive()
      ..addFile(_storedFile('agreement.pdf', pdf))
      ..addFile(_storedFile('evidence.civiltrust.json', evidenceBytes));
    return ArtifactBundle(
      pdf: pdf,
      evidence: evidence,
      zip: Uint8List.fromList(ZipEncoder().encodeBytes(archive)),
    );
  }

  ArtifactBundle attachNotary(ArtifactBundle bundle, Map<String, dynamic> sct) {
    final evidence = EvidenceManifest(
      schema: bundle.evidence.schema,
      documentHash: bundle.evidence.documentHash,
      evidenceHash: bundle.evidence.evidenceHash,
      session: bundle.evidence.session,
      signedCommitment: sct,
      merkleProof: bundle.evidence.merkleProof,
      anchorProof: bundle.evidence.anchorProof,
      signedSnapshotHash: bundle.evidence.signedSnapshotHash,
    );
    return _rebuildWithEvidence(bundle.pdf, evidence);
  }

  ArtifactBundle attachProof(
    ArtifactBundle bundle, {
    required List<String> merkleProof,
    Map<String, dynamic>? anchorProof,
  }) {
    final evidence = EvidenceManifest(
      schema: bundle.evidence.schema,
      documentHash: bundle.evidence.documentHash,
      evidenceHash: bundle.evidence.evidenceHash,
      session: bundle.evidence.session,
      signedCommitment: bundle.evidence.signedCommitment,
      merkleProof: List.unmodifiable(merkleProof),
      anchorProof: anchorProof ?? bundle.evidence.anchorProof,
      signedSnapshotHash: bundle.evidence.signedSnapshotHash,
    );
    return _rebuildWithEvidence(bundle.pdf, evidence);
  }

  ArtifactBundle _rebuildWithEvidence(
    Uint8List pdf,
    EvidenceManifest evidence,
  ) {
    final bytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(evidence.toJson()),
    );
    final archive = Archive()
      ..addFile(_storedFile('agreement.pdf', pdf))
      ..addFile(_storedFile('evidence.civiltrust.json', bytes));
    return ArtifactBundle(
      pdf: pdf,
      evidence: evidence,
      zip: Uint8List.fromList(ZipEncoder().encodeBytes(archive)),
    );
  }

  Future<Uint8List> _buildPdf(
    SigningSession session,
    String evidenceHash,
  ) async {
    final regular = await _regularFont();
    final bold = await _boldFont();
    final doc = pw.Document();
    final d = session.draft;
    final amountLabel = switch (d.templateId) {
      'deposit-v1' => 'Số tiền đặt cọc',
      'loan-v1' => 'Số tiền vay',
      'lease-v1' => 'Số tiền thanh toán kỳ đầu',
      'settlement-v1' => 'Số tiền tất toán / hoàn trả',
      _ => 'Giá trị giao dịch',
    };
    doc.addPage(
      pw.MultiPage(
        theme: pw.ThemeData.withFont(base: regular, bold: bold),
        pageFormat: PdfPageFormat.a4,
        build: (_) => [
          pw.Header(level: 0, child: pw.Text('THỎA THUẬN ĐIỆN TỬ CIVILTRUST')),
          pw.Text(d.title, style: pw.TextStyle(font: bold, fontSize: 16)),
          pw.Text(
            'Mẫu dữ liệu: ${d.templateId}',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
          ),
          pw.Text(
            'BẢN DEMO: danh tính mô phỏng, chữ ký Ed25519 tạm thời; '
            'xác nhận nhận tiền do Bên A tự khai.',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
          ),
          pw.SizedBox(height: 12),
          pw.Text(d.terms),
          pw.SizedBox(height: 12),
          pw.Text('$amountLabel: ${DisplayFormatters.vnd(d.amountVnd)}'),
          ..._embeddedDraftAttachments(d.attachments),
          pw.Divider(),
          _signatureBlock(
            'Bên A',
            session.partyA!.identity,
            session.partyA!.signedAt,
          ),
          _signatureBlock(
            'Bên B',
            session.partyB!.identity,
            session.partyB!.signedAt,
          ),
          if (WorkflowRules.isPayerProposal(d)) ...[
            pw.Text(
              'Thông tin nhận tiền A:\n${PaymentDetails.fromDraft(d).copyText}',
            ),
            pw.Text(
              'Hồ sơ đủ hai chữ ký. Thanh toán được ghi nhận riêng trong evidence; PDF này không xác nhận đã nhận tiền.',
            ),
          ] else if (session.payment == null) ...[
            pw.Text(
              'Bên B báo đã chuyển tiền: '
              '${session.transfer?['reference']?.toString().trim().isNotEmpty == true ? session.transfer!['reference'] : '(không ghi mã giao dịch)'}',
            ),
            pw.Text(
              'Báo lúc: ${session.transfer?['reportedAt'] ?? 'không rõ'}',
            ),
            pw.Text(
              'CHƯA có xác nhận đã nhận tiền của Bên A '
              '(${session.state == AgreementState.paymentDisputed ? 'đang đối soát' : 'đang chờ A xác nhận'}). '
              'PDF này chỉ ghi nhận việc Bên B báo đã chuyển.',
            ),
            ..._embeddedTransferImage(session.transfer),
          ] else ...[
            pw.Text('Thanh toán/nhận tiền: ${session.payment!.reference}'),
            pw.Text(
              'Xác nhận lúc: ${session.payment!.confirmedAt.toUtc().toIso8601String()}',
            ),
            ..._embeddedTransferImage(session.transfer),
          ],
          pw.Divider(),
          pw.Text('Mã nội dung đã ký: ${session.frozenDigest}'),
          pw.Text(
            '${WorkflowRules.isPayerProposal(d) ? 'Mã hồ sơ tại thời điểm đủ hai chữ ký' : 'Mã evidence trước khi gửi Notary'}: $evidenceHash',
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            'Bản PDF này là hiện vật bất biến. SCT và Merkle proof được lưu trong '
            'evidence.civiltrust.json để tránh vòng lặp hash. Chữ ký A/B xác thực '
            'digest nội dung đã khóa; xác nhận nhận tiền là ghi nhận riêng của Bên A.',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
          ),
        ],
      ),
    );
    return doc.save();
  }

  List<pw.Widget> _embeddedDraftAttachments(
    List<AgreementAttachment> attachments,
  ) {
    if (attachments.isEmpty) return const [];
    final widgets = <pw.Widget>[
      pw.Divider(),
      pw.Text(
        'ẢNH ĐÍNH KÈM TRONG THỎA THUẬN (NHÚNG TRỰC TIẾP)',
        style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
      ),
      pw.SizedBox(height: 6),
    ];
    for (var i = 0; i < attachments.length; i++) {
      final item = attachments[i];
      widgets.add(
        pw.Inseparable(
          child: pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 10),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'Ảnh ${i + 1}${item.caption.isEmpty ? '' : ': ${item.caption}'}',
                  style: const pw.TextStyle(fontSize: 10),
                ),
                pw.SizedBox(height: 4),
                pw.ConstrainedBox(
                  constraints: const pw.BoxConstraints(maxHeight: 240),
                  child: pw.Image(
                    pw.MemoryImage(item.bytes),
                    fit: pw.BoxFit.contain,
                  ),
                ),
                pw.Text(
                  'Hash ảnh (${item.mime}): ${item.hash}',
                  style: const pw.TextStyle(
                    fontSize: 8,
                    color: PdfColors.grey700,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return widgets;
  }

  static bool _isUnconfirmedTransfer(SigningSession session) =>
      session.payment == null &&
      session.transfer != null &&
      (session.state == AgreementState.awaitingReceipt ||
          session.state == AgreementState.paymentDisputed);

  List<pw.Widget> _embeddedTransferImage(Map<String, dynamic>? transfer) {
    final attachment = transfer?['attachment'];
    if (attachment is! Map) return const [];
    final mime = attachment['mime']?.toString() ?? '';
    final encoded = attachment['bytes']?.toString() ?? '';
    if (!mime.startsWith('image/') || encoded.isEmpty) return const [];
    try {
      final bytes = base64UrlDecodeNoPadding(encoded);
      return [
        pw.SizedBox(height: 6),
        pw.Inseparable(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                'Ảnh chứng từ chuyển khoản đính kèm:',
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
              ),
              pw.SizedBox(height: 4),
              pw.ConstrainedBox(
                constraints: const pw.BoxConstraints(maxHeight: 220),
                child: pw.Image(
                  pw.MemoryImage(bytes),
                  fit: pw.BoxFit.contain,
                ),
              ),
            ],
          ),
        ),
      ];
    } catch (_) {
      return const [];
    }
  }

  pw.Widget _signatureBlock(
    String label,
    Map<String, dynamic> identity,
    DateTime at,
  ) {
    final attributes = identity['attributes'] is Map
        ? Map<String, dynamic>.from(identity['attributes'] as Map)
        : const <String, dynamic>{};
    String value(String key) => attributes[key]?.toString() ?? '';

    return pw.Inseparable(
      child: pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 6),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              '$label: ${identity['displayName'] ?? 'Chưa rõ'}',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
            ),
            if (value('dateOfBirth').isNotEmpty)
              pw.Text('Ngày sinh: ${value('dateOfBirth')}'),
            if ((identity['documentNumberMasked']?.toString() ??
                    value('documentNumber'))
                .isNotEmpty)
              pw.Text(
                '${switch (value('documentType')) {
                  'can-cuoc' => 'Số căn cước',
                  'ho-chieu' => 'Số hộ chiếu',
                  _ => 'Số CCCD',
                }}: ${identity['documentNumberMasked'] ?? value('documentNumber')}',
              ),
            if (value('issuedDate').isNotEmpty || value('issuedBy').isNotEmpty)
              pw.Text(
                'Cấp ngày: ${value('issuedDate')} · Nơi cấp: ${value('issuedBy')}',
              ),
            if (value('permanentAddress').isNotEmpty)
              pw.Text('Thường trú: ${value('permanentAddress')}'),
            if (value('currentAddress').isNotEmpty)
              pw.Text('Nơi ở hiện tại: ${value('currentAddress')}'),
            pw.Text(
              'Loại thông tin: ${_assuranceText(identity)}',
              style: const pw.TextStyle(fontSize: 9),
            ),
            pw.Text(
              'Mã cam kết danh tính: ${identity['identityCommitment'] ?? ''}',
              style: const pw.TextStyle(fontSize: 8),
            ),
            pw.Text('Ký lúc: ${at.toUtc().toIso8601String()}'),
          ],
        ),
      ),
    );
  }

  static String _assuranceText(Map<String, dynamic> identity) {
    try {
      return IdentityEvidence.fromJson(identity).assuranceLabel;
    } catch (_) {
      return 'Chưa xác minh';
    }
  }

  EvidenceManifest importZip(Uint8List bytes) {
    if (bytes.length > 5 * 1024 * 1024) {
      throw const FormatException('ZIP vượt giới hạn demo 5 MiB.');
    }
    if (!_containsBytes(bytes, const [0x50, 0x4b, 0x05, 0x06])) {
      throw const FormatException(
        'ZIP bị hỏng hoặc là gói cũ tạo từ Flutter Web. Hãy hoàn tất lại '
        'thỏa thuận để tải gói ZIP mới.',
      );
    }
    final archive = ZipDecoder().decodeBytes(bytes);
    if (archive.files.length > 8 ||
        archive.files.fold<int>(0, (sum, file) => sum + file.size) >
            32 * 1024 * 1024) {
      throw const FormatException(
        'ZIP có quá nhiều nội dung hoặc kích thước giải nén quá lớn.',
      );
    }
    final pdfFile = _findFile(archive, 'agreement.pdf');
    final evidenceFile = _findFile(archive, 'evidence.civiltrust.json');
    if (pdfFile == null || evidenceFile == null) {
      throw const FormatException(
        'ZIP thiếu agreement.pdf hoặc evidence.civiltrust.json',
      );
    }
    final manifest = EvidenceManifest.fromJson(
      Map<String, dynamic>.from(
        jsonDecode(utf8.decode(evidenceFile.content as List<int>)) as Map,
      ),
    );
    final actual = _hash.keccakHex(pdfFile.content as List<int>);
    if (actual != manifest.documentHash) {
      throw const FormatException('Hash agreement.pdf không khớp evidence.');
    }
    final payer = manifest.schema == EvidenceManifest.payerSchema;
    if (payer != WorkflowRules.isPayerProposal(manifest.session.draft)) {
      throw const FormatException('Evidence schema không khớp workflow.');
    }
    if (payer &&
        manifest.signedSnapshotHash !=
            _hash.canonicalObjectHash(
              signedSnapshot(manifest.session).toJson(),
            )) {
      throw const FormatException('Snapshot hợp đồng đã ký bị thay đổi.');
    }
    final actualEvidence = _hash.keccakHex(
      utf8.encode(
        canonicalJson(
          (payer || _isUnconfirmedTransfer(manifest.session)
                  ? manifest.session
                  : manifest.session.copyWith(
                      state: AgreementState.paymentConfirmed,
                    ))
              .toJson(),
        ),
      ),
    );
    if (actualEvidence != manifest.evidenceHash) {
      throw const FormatException('Evidence đã bị thay đổi.');
    }
    return manifest;
  }

  /// New evidence versions retain the exact original PDF and its hash.
  ArtifactBundle updatePayerEvidence(
    ArtifactBundle original,
    SigningSession current,
  ) {
    if (!WorkflowRules.isPayerProposal(current.draft) ||
        original.evidence.signedSnapshotHash !=
            _hash.canonicalObjectHash(signedSnapshot(current).toJson())) {
      throw const FormatException('Không phải cùng bản hợp đồng đã ký.');
    }
    final evidence = EvidenceManifest(
      schema: EvidenceManifest.payerSchema,
      documentHash: original.evidence.documentHash,
      evidenceHash: _hash.canonicalObjectHash(current.toJson()),
      session: current,
      signedSnapshotHash: original.evidence.signedSnapshotHash,
      signedCommitment: original.evidence.signedCommitment,
      merkleProof: original.evidence.merkleProof,
      anchorProof: original.evidence.anchorProof,
    );
    final archive = Archive()
      ..addFile(_storedFile('agreement.pdf', original.pdf))
      ..addFile(
        _storedFile(
          'evidence.civiltrust.json',
          utf8.encode(
            const JsonEncoder.withIndent('  ').convert(evidence.toJson()),
          ),
        ),
      );
    return ArtifactBundle(
      pdf: original.pdf,
      evidence: evidence,
      zip: Uint8List.fromList(ZipEncoder().encodeBytes(archive)),
    );
  }

  ArtifactBundle restoreBundle(Uint8List bytes) {
    final evidence = importZip(bytes);
    final archive = ZipDecoder().decodeBytes(bytes);
    return ArtifactBundle(
      pdf: Uint8List.fromList(
        _findFile(archive, 'agreement.pdf')!.content as List<int>,
      ),
      evidence: evidence,
      zip: bytes,
    );
  }

  /// Store mode avoids an archive 4.4.0 Web deflate byte-order bug that
  /// corrupts the ZIP central directory. PDF bytes are already compressed.
  ArchiveFile _storedFile(String name, List<int> bytes) =>
      ArchiveFile.bytes(name, bytes)..compression = CompressionType.none;

  ArchiveFile? _findFile(Archive archive, String expectedName) {
    final exact = archive.findFile(expectedName);
    if (exact != null) return exact;
    final matches = archive.files.where((file) {
      final normalized = file.name.replaceAll('\\', '/');
      return file.isFile && normalized.split('/').last == expectedName;
    }).toList();
    return matches.length == 1 ? matches.single : null;
  }

  bool _containsBytes(List<int> bytes, List<int> pattern) {
    for (var offset = 0; offset <= bytes.length - pattern.length; offset++) {
      var matches = true;
      for (var index = 0; index < pattern.length; index++) {
        if (bytes[offset + index] != pattern[index]) {
          matches = false;
          break;
        }
      }
      if (matches) return true;
    }
    return false;
  }
}
