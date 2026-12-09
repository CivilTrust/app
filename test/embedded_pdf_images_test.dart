import 'dart:convert';
import 'dart:typed_data';

import 'package:civiltrust_app/core/crypto/hash_service.dart';
import 'package:civiltrust_app/core/encoding/encoding_utils.dart';
import 'package:civiltrust_app/core/models/agreement.dart';
import 'package:civiltrust_app/features/artifacts/artifact_service.dart';
import 'package:civiltrust_app/features/artifacts/image_attachment_helper.dart';
import 'package:civiltrust_app/features/identity/mock_identity_reader.dart';
import 'package:civiltrust_app/features/signing/mock_party_signer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/widgets.dart' as pw;

void main() {
  test('ImageAttachmentHelper compresses and embeds images into PDF', () async {
    // Generate a 1600x900 PNG in memory, verify it resizes to <= 1280 and encodes as JPEG.
    final source = img.Image(width: 1600, height: 900);
    img.fill(source, color: img.ColorRgb8(24, 96, 180));
    final pngBytes = Uint8List.fromList(img.encodePng(source));

    final attachment = ImageAttachmentHelper.prepareFromBytes(
      rawBytes: pngBytes,
      id: 'scene-1',
      caption: 'Hien trang phong 302',
    );
    expect(attachment.mime, 'image/jpeg');
    final decoded = img.decodeJpg(attachment.bytes)!;
    expect(decoded.width, 1280);
    expect(decoded.height, 720);

    const hash = HashService();
    final draft = AgreementDraft(
      id: 'ag-img-1',
      title: 'Dat coc thue phong 302',
      terms: 'Hai ben thong nhat dat coc kem anh hien trang.',
      amountVnd: 2000000,
      createdAt: DateTime.utc(2026, 12, 9),
      templateId: 'deposit-v1',
      attachments: [attachment],
    );

    // Round-trip draft JSON preserves attachments.
    final decodedDraft = AgreementDraft.fromJson(
      jsonDecode(jsonEncode(draft.toJson())) as Map<String, dynamic>,
    );
    expect(decodedDraft.attachments.length, 1);
    expect(decodedDraft.attachments.first.hash, attachment.hash);

    final digest = hash.canonicalObjectHash(draft.toJson());
    final reader = MockIdentityReader();
    final signer = MockPartySigner();

    final sigA = await signer.sign(
      role: 'partyA',
      digest: hexToBytes(digest),
      identity: await reader.read(role: 'partyA'),
    );
    final sigB = await signer.sign(
      role: 'partyB',
      digest: hexToBytes(digest),
      identity: await reader.read(role: 'partyB'),
    );

    final session = SigningSession(
      draft: draft,
      state: AgreementState.paymentConfirmed,
      frozenDigest: digest,
      partyA: sigA,
      partyB: sigB,
      payment: PaymentReceipt(
        confirmedByPartyA: true,
        confirmedAt: DateTime.utc(2026, 12, 9, 12),
        reference: 'CT-IMG-1',
      ),
    );

    final artifacts = ArtifactService(
      hash,
      regularFont: () async => pw.Font.helvetica(),
      boldFont: () async => pw.Font.helveticaBold(),
    );
    final bundle = await artifacts.build(session);

    // Verify the PDF actually contains an embedded JPEG Image XObject.
    final pdfLatin1 = latin1.decode(bundle.pdf, allowInvalid: true);
    expect(pdfLatin1, matches(RegExp(r'/Subtype\s*/Image')));
    expect(pdfLatin1, matches(RegExp(r'/Filter\s*/DCTDecode')));

    // Offline ZIP import & verification succeeds.
    final imported = artifacts.importZip(bundle.zip);
    expect(imported.documentHash, bundle.evidence.documentHash);
    expect(imported.session.draft.attachments.length, 1);
  });

  test('AgreementDraft without attachments omits attachments key in JSON', () {
    final draft = AgreementDraft(
      id: 'ag-plain',
      title: 'Plain',
      terms: 'Terms',
      amountVnd: 100000,
      createdAt: DateTime.utc(2026, 12, 9),
    );
    expect(draft.toJson().containsKey('attachments'), isFalse);
  });
}
