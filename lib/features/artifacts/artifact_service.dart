import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../core/crypto/hash_service.dart';
import '../../core/encoding/encoding_utils.dart';
import '../../core/formatting/display_formatters.dart';
import '../../core/models/agreement.dart';
import '../../core/models/party_role.dart';
import '../../core/models/party_signature.dart';
import '../../core/models/identity_evidence.dart';
import 'evidence_manifest.dart';
import 'pdf_fonts.dart';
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
    PdfFonts? fonts,
    Future<pw.Font> Function()? regularFont,
    Future<pw.Font> Function()? boldFont,
  }) : _fonts = fonts,
       _regularFont = regularFont ?? PdfGoogleFonts.notoSansRegular,
       _boldFont = boldFont ?? PdfGoogleFonts.notoSansBold;
  final HashService _hash;
  final PdfFonts? _fonts;
  final Future<pw.Font> Function() _regularFont;
  final Future<pw.Font> Function() _boldFont;


  /// Builds the bundle on a background isolate so PDF layout, hashing and ZIP
  /// encoding never block the UI. Falls back to [build] on web (no isolates).
  Future<ArtifactBundle> buildInBackground(SigningSession session) async {
    final fonts = await PdfFonts.load();
    final result = await compute(_buildBundleTask, <String, Object?>{
      'session': session.toJson(),
      'regular': fonts.regularBytes,
      'bold': fonts.boldBytes,
    });
    return _bundleFrom(result);
  }

  /// Restores a ZIP on a background isolate (inflate + document hash checks).
  Future<ArtifactBundle> restoreBundleInBackground(Uint8List bytes) async {
    final result = await compute(_restoreBundleTask, bytes);
    return _bundleFrom(result);
  }

  static ArtifactBundle _bundleFrom(Map<String, Object?> result) =>
      ArtifactBundle(
        pdf: result['pdf'] as Uint8List,
        zip: result['zip'] as Uint8List,
        evidence: EvidenceManifest.fromJson(
          Map<String, dynamic>.from(result['evidence'] as Map),
        ),
      );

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
    final regular = _fonts?.regular ?? await _regularFont();
    final bold = _fonts?.bold ?? await _boldFont();
    final doc = pw.Document();
    final d = session.draft;
    final code = _agreementCode(d.id);
    final state = _stateLabel(session.state);
    final payer = WorkflowRules.isPayerProposal(d);
    final amountLabel = _amountLabel(d.templateId);

    doc.addPage(
      pw.MultiPage(
        theme: pw.ThemeData.withFont(base: regular, bold: bold),
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(40, 44, 40, 44),
        header: (context) => _pdfHeader(bold, code),
        footer: (context) => _pdfFooter(context),
        build: (context) => [
          _titleBlock(bold, d, session.state, state),
          pw.SizedBox(height: 16),
          _metaTable(session, code, state),
          pw.SizedBox(height: 20),
          _sectionTitle(bold, 'CÁC BÊN THAM GIA'),
          pw.SizedBox(height: 6),
          _partiesTable(bold, session),
          pw.SizedBox(height: 20),
          _sectionTitle(bold, 'ĐIỀU KHOẢN THỎA THUẬN'),
          pw.SizedBox(height: 6),
          pw.Text(
            d.terms,
            textAlign: pw.TextAlign.justify,
            style: const pw.TextStyle(fontSize: 10.5),
          ),
          pw.SizedBox(height: 10),
          _amountBox(bold, amountLabel, d),
          ..._embeddedDraftAttachments(d.attachments),
          pw.SizedBox(height: 20),
          _sectionTitle(
            bold,
            payer ? 'TÀI KHOẢN THANH TOÁN CỦA BÊN A' : 'THANH TOÁN & XÁC NHẬN',
          ),
          pw.SizedBox(height: 6),
          _paymentTable(bold, session, payer),
          ..._embeddedTransferImage(session.transfer),
          pw.SizedBox(height: 20),
          _sectionTitle(bold, 'CHỨNG CỨ ĐIỆN TỬ & TÍNH TOÀN VẸN'),
          pw.SizedBox(height: 6),
          _integrityTable(bold, session, evidenceHash, payer),
          pw.SizedBox(height: 24),
          _sectionTitle(bold, 'CHỮ KÝ ĐIỆN TỬ'),
          pw.SizedBox(height: 6),
          _signatureTable(bold, session),
          pw.SizedBox(height: 12),
          _disclaimer(),
        ],
      ),
    );
    return doc.save();
  }

  String _agreementCode(String id) =>
      'CT-${_hash.keccakHex(utf8.encode(id)).substring(2, 10).toUpperCase()}';

  String _amountLabel(String templateId) => switch (templateId) {
    'deposit-v1' => 'Số tiền đặt cọc',
    'loan-v1' => 'Số tiền vay',
    'lease-v1' => 'Số tiền thanh toán kỳ đầu',
    'settlement-v1' => 'Số tiền tất toán / hoàn trả',
    _ => 'Giá trị giao dịch',
  };

  String _dateLabel(DateTime? value) {
    if (value == null) return '—';
    final v = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(v.day)}/${two(v.month)}/${v.year} '
        '${two(v.hour)}:${two(v.minute)}';
  }

  String _stateLabel(AgreementState state) => switch (state) {
    AgreementState.draft => 'Bản nháp',
    AgreementState.contentFrozen => 'Đã khóa nội dung',
    AgreementState.partyASigned => 'Bên A đã ký',
    AgreementState.partyBSigned => 'Bên B đã ký',
    AgreementState.bothSigned => 'Đủ hai chữ ký',
    AgreementState.awaitingReceipt => 'Chờ xác nhận nhận tiền',
    AgreementState.paymentDisputed => 'Đang đối soát thanh toán',
    AgreementState.paymentConfirmed => 'Đã xác nhận nhận tiền',
    AgreementState.finalized => 'Đã hoàn tất',
    AgreementState.committedPendingAnchor => 'Đã hoàn tất · chờ neo',
    AgreementState.batched => 'Đã neo theo lô',
    AgreementState.changesRequested => 'Đề nghị chỉnh sửa',
    AgreementState.declined => 'Đã từ chối',
    AgreementState.cancelRequested => 'Đề nghị hủy',
    AgreementState.cancelled => 'Đã hủy',
    AgreementState.abandoned => 'Đã hủy trước chuyển tiền',
  };

  PdfColor _stateColor(AgreementState state) => switch (state) {
    AgreementState.paymentConfirmed ||
    AgreementState.finalized ||
    AgreementState.committedPendingAnchor ||
    AgreementState.batched ||
    AgreementState.bothSigned =>
      PdfColor.fromHex('#0F7B3F'),
    AgreementState.paymentDisputed ||
    AgreementState.declined ||
    AgreementState.cancelled ||
    AgreementState.abandoned =>
      PdfColor.fromHex('#B42318'),
    AgreementState.awaitingReceipt || AgreementState.cancelRequested =>
      PdfColor.fromHex('#B54708'),
    _ => PdfColor.fromHex('#475467'),
  };

  pw.Widget _pdfHeader(pw.Font bold, String code) => pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            'CIVILTRUST',
            style: pw.TextStyle(
              font: bold,
              fontSize: 8,
              letterSpacing: 1.6,
              color: PdfColors.grey700,
            ),
          ),
          pw.Text(
            code,
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
          ),
        ],
      ),
      pw.SizedBox(height: 4),
      pw.Divider(height: 1, thickness: 0.7, color: PdfColors.grey400),
    ],
  );

  pw.Widget _pdfFooter(pw.Context context) => pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      pw.Divider(height: 1, thickness: 0.7, color: PdfColors.grey400),
      pw.SizedBox(height: 4),
      pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            'Bản PDF bất biến · chữ ký demo, không phải chứng thư số hợp pháp',
            style: const pw.TextStyle(fontSize: 7.5, color: PdfColors.grey600),
          ),
          pw.Text(
            'Trang ${context.pageNumber}/${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 7.5, color: PdfColors.grey600),
          ),
        ],
      ),
    ],
  );

  pw.Widget _titleBlock(
    pw.Font bold,
    AgreementDraft d,
    AgreementState stateValue,
    String state,
  ) =>
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            'THỎA THUẬN ĐIỆN TỬ',
            style: pw.TextStyle(
              font: bold,
              fontSize: 9,
              letterSpacing: 1.8,
              color: PdfColors.grey700,
            ),
          ),
          pw.SizedBox(height: 6),
          pw.Text(
            d.title,
            style: pw.TextStyle(font: bold, fontSize: 20, lineSpacing: 2),
          ),
          pw.SizedBox(height: 8),
          pw.Row(
            children: [
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 3,
                ),
                decoration: pw.BoxDecoration(
                  color: _stateColor(stateValue),
                  borderRadius: pw.BorderRadius.circular(3),
                ),
                child: pw.Text(
                  state,
                  style: pw.TextStyle(
                    font: bold,
                    fontSize: 8,
                    color: PdfColors.white,
                  ),
                ),
              ),
              pw.SizedBox(width: 8),
              pw.Text(
                'Xuất ngày ${_dateLabel(DateTime.now())}',
                style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
              ),
            ],
          ),
        ],
      );

  pw.TableRow _kvRow(String k1, String v1, String k2, String v2) {
    final keyStyle = pw.TextStyle(fontSize: 9, color: PdfColors.grey600);
    final valueStyle = const pw.TextStyle(fontSize: 10);
    pw.Widget cell(String text, {bool key = false}) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: pw.Text(text, style: key ? keyStyle : valueStyle),
    );
    return pw.TableRow(
      children: [
        cell(k1, key: true),
        cell(v1),
        cell(k2, key: true),
        cell(v2),
      ],
    );
  }

  pw.Widget _metaTable(
    SigningSession session,
    String code,
    String state,
  ) => pw.Table(
    border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.6),
    columnWidths: const {
      0: pw.FixedColumnWidth(96),
      1: pw.FlexColumnWidth(2),
      2: pw.FixedColumnWidth(96),
      3: pw.FlexColumnWidth(1.4),
    },
    children: [
      _kvRow('Mã hợp đồng', code, 'Mẫu', session.draft.templateId),
      _kvRow('Trạng thái', state, 'Số tiền', DisplayFormatters.vnd(session.draft.amountVnd)),
      _kvRow(
        'Số điều khoản',
        '${_clauseCount(session.draft.terms)}',
        'Bên A ký',
        _dateLabel(session.partyA?.signedAt),
      ),
      _kvRow(
        'Gói chứng cứ',
        'evidence.civiltrust.json',
        'Bên B ký',
        _dateLabel(session.partyB?.signedAt),
      ),
    ],
  );

  int _clauseCount(String terms) => RegExp(
    r'^(Điều|ĐIỀU) \d+',
    multiLine: true,
  ).allMatches(terms).length;

  pw.Widget _sectionTitle(pw.Font bold, String text) => pw.Container(
    padding: const pw.EdgeInsets.only(bottom: 4),
    decoration: const pw.BoxDecoration(
      border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey400, width: 0.6)),
    ),
    child: pw.Text(
      text,
      style: pw.TextStyle(font: bold, fontSize: 10, letterSpacing: 1.1),
    ),
  );

  pw.Widget _fieldLine(String label, String value) => pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 4),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          label.toUpperCase(),
          style: pw.TextStyle(
            fontSize: 7.5,
            letterSpacing: 0.6,
            color: PdfColors.grey600,
          ),
        ),
        pw.Text(value, style: const pw.TextStyle(fontSize: 9.5)),
      ],
    ),
  );

  pw.Widget _partiesTable(pw.Font bold, SigningSession session) {
    final roleA = _partyLabel(PartyRole.partyA, session.draft.templateId);
    final roleB = _partyLabel(PartyRole.partyB, session.draft.templateId);
    pw.Widget party(String role, PartySignature? signature) {
      IdentityEvidence? evidence;
      if (signature != null) {
        try {
          evidence = IdentityEvidence.fromJson(signature.identity);
        } catch (_) {
          evidence = null;
        }
      }
      return pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            signature?.identity['displayName']?.toString() ?? '—',
            style: pw.TextStyle(font: bold, fontSize: 11),
          ),
          pw.Text(
            role,
            style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey600),
          ),
          pw.SizedBox(height: 6),
          _fieldLine('Giấy tờ', evidence?.documentNumberMasked ?? '—'),
          _fieldLine(
            'Xác thực',
            signature == null ? '—' : _assuranceText(signature.identity),
          ),
          _fieldLine('Ký lúc', _dateLabel(signature?.signedAt)),
        ],
      );
    }

    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.6),
      children: [
        pw.TableRow(
          children: [
            pw.Padding(
              padding: const pw.EdgeInsets.all(10),
              child: party(roleA, session.partyA),
            ),
            pw.Padding(
              padding: const pw.EdgeInsets.all(10),
              child: party(roleB, session.partyB),
            ),
          ],
        ),
      ],
    );
  }

  pw.Widget _amountBox(pw.Font bold, String label, AgreementDraft d) =>
      pw.Container(
        width: double.infinity,
        padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: pw.BoxDecoration(
          color: PdfColors.grey100,
          borderRadius: pw.BorderRadius.circular(4),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(label, style: const pw.TextStyle(fontSize: 10)),
            pw.Text(
              DisplayFormatters.vnd(d.amountVnd),
              style: pw.TextStyle(font: bold, fontSize: 13),
            ),
          ],
        ),
      );

  pw.Widget _paymentTable(
    pw.Font bold,
    SigningSession session,
    bool payer,
  ) {
    final rows = <List<String>>[];
    if (payer) {
      final details = PaymentDetails.fromDraft(session.draft);
      rows
        ..add(['Ngân hàng (BIN)', details.bankBin])
        ..add(['Số tài khoản', details.accountNumber])
        ..add(['Chủ tài khoản', details.accountName])
        ..add(['Nội dung chuyển khoản', details.purpose])
        ..add(['Số tiền', DisplayFormatters.vnd(details.amount)]);
    } else if (session.payment != null) {
      rows
        ..add(['Mã giao dịch', session.payment!.reference])
        ..add([
          'Xác nhận nhận tiền',
          _dateLabel(session.payment!.confirmedAt),
        ]);
    } else {
      final reference =
          session.transfer?['reference']?.toString().trim() ?? '';
      rows
        ..add([
          'Bên B báo đã chuyển',
          reference.isEmpty ? '(không ghi mã giao dịch)' : reference,
        ])
        ..add([
          'Báo lúc',
          session.transfer?['reportedAt']?.toString() ?? 'không rõ',
        ])
        ..add([
          'Trạng thái',
          session.state == AgreementState.paymentDisputed
              ? 'Đang đối soát · Bên A chưa xác nhận đã nhận tiền'
              : 'Chờ Bên A xác nhận đã nhận tiền',
        ]);
    }

    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.6),
      columnWidths: const {
        0: pw.FixedColumnWidth(140),
        1: pw.FlexColumnWidth(),
      },
      children: [
        for (final row in rows)
          pw.TableRow(
            children: [
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 6,
                ),
                child: pw.Text(
                  row[0],
                  style: const pw.TextStyle(
                    fontSize: 9,
                    color: PdfColors.grey600,
                  ),
                ),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 6,
                ),
                child: pw.Text(
                  row[1],
                  style: pw.TextStyle(
                    fontSize: 10,
                    font: row[0] == 'Số tiền' ? bold : null,
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }

  pw.Widget _integrityTable(
    pw.Font bold,
    SigningSession session,
    String evidenceHash,
    bool payer,
  ) {
    pw.TableRow row(String label, String value) => pw.TableRow(
      children: [
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: pw.Text(
            label,
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
          ),
        ),
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: pw.Text(
            value,
            style: const pw.TextStyle(fontSize: 8.5),
          ),
        ),
      ],
    );
    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.6),
      columnWidths: const {
        0: pw.FixedColumnWidth(150),
        1: pw.FlexColumnWidth(),
      },
      children: [
        row('Mã nội dung đã ký', session.frozenDigest ?? '—'),
        row(
          payer
              ? 'Mã hồ sơ tại thời điểm đủ hai chữ ký'
              : 'Mã evidence trước khi gửi Notary',
          evidenceHash,
        ),
        row('Chuẩn băm', 'Keccak-256 (canonical JSON)'),
        row(
          'Chữ ký',
          'Ed25519 + ML-DSA-65 (hybrid demo) · xác thực digest nội dung đã khóa',
        ),
        row(
          'Ghi chú',
          payer
              ? 'Thanh toán được ghi nhận riêng trong evidence; PDF này không xác nhận đã nhận tiền.'
              : 'SCT và Merkle proof nằm trong evidence.civiltrust.json để tránh vòng lặp hash.',
        ),
      ],
    );
  }

  String _partyLabel(PartyRole role, String templateId) =>
      '${role.label} · ${role.businessLabel(templateId)}';

  pw.Widget _signatureTable(pw.Font bold, SigningSession session) {
    final roleA = _partyLabel(PartyRole.partyA, session.draft.templateId);
    final roleB = _partyLabel(PartyRole.partyB, session.draft.templateId);
    pw.Widget cell(String role, PartySignature? signature) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          signature?.identity['displayName']?.toString() ?? '—',
          style: pw.TextStyle(font: bold, fontSize: 10.5),
        ),
        pw.SizedBox(height: 2),
        pw.Text(
          role,
          style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey600),
        ),
        pw.SizedBox(height: 18),
        pw.Container(
          height: 1,
          width: 150,
          color: PdfColors.grey500,
        ),
        pw.SizedBox(height: 4),
        pw.Text(
          'Ký điện tử lúc ${_dateLabel(signature?.signedAt)}',
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
        ),
      ],
    );

    return pw.Table(
      columnWidths: const {
        0: pw.FlexColumnWidth(),
        1: pw.FlexColumnWidth(),
      },
      children: [
        pw.TableRow(
          children: [
            pw.Padding(
              padding: const pw.EdgeInsets.only(right: 12),
              child: cell(roleA, session.partyA),
            ),
            cell(roleB, session.partyB),
          ],
        ),
      ],
    );
  }

  pw.Widget _disclaimer() => pw.Container(
    width: double.infinity,
    padding: const pw.EdgeInsets.all(10),
    decoration: pw.BoxDecoration(
      color: PdfColors.grey100,
      borderRadius: pw.BorderRadius.circular(4),
    ),
    child: pw.Text(
      'Bản PDF này là hiện vật bất biến của thỏa thuận. Chữ ký trong bản demo '
      'không phải chứng thư số hợp pháp và không thay thế xác thực công dân. '
      'Mọi thay đổi nội dung sau khi khóa đều làm sai lệch mã băm ở trên.',
      style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey700),
    ),
  );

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


Future<Map<String, Object?>> _buildBundleTask(Map<String, Object?> args) async {
  final bundle = await ArtifactService(
    const HashService(),
    fonts: PdfFonts(
      regularBytes: args['regular'] as Uint8List,
      boldBytes: args['bold'] as Uint8List,
    ),
  ).build(
    SigningSession.fromJson(
      Map<String, dynamic>.from(args['session'] as Map),
    ),
  );
  return {
    'pdf': bundle.pdf,
    'zip': bundle.zip,
    'evidence': bundle.evidence.toJson(),
  };
}

Map<String, Object?> _restoreBundleTask(Uint8List bytes) {
  final bundle = ArtifactService(const HashService()).restoreBundle(bytes);
  return {
    'pdf': bundle.pdf,
    'zip': bundle.zip,
    'evidence': bundle.evidence.toJson(),
  };
}
