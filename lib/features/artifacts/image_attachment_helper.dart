import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../../app/flow_widgets.dart';
import '../../core/crypto/hash_service.dart';
import '../../core/models/agreement.dart';

/// Compresses and prepares images strictly on-device so they can be embedded
/// directly inside `agreement.pdf` without uploading to any 3rd-party or
/// CivilTrust media server.
class ImageAttachmentHelper {
  static const maxAttachments = 5;
  static const maxDimension = 1280;
  static const maxEncodedBytes = 512 * 1024; // 512 KiB per photo

  static AgreementAttachment prepareFromBytes({
    required Uint8List rawBytes,
    required String id,
    String caption = '',
    HashService hashService = const HashService(),
  }) {
    if (rawBytes.isEmpty) {
      throw const FormatException('Tệp ảnh rỗng.');
    }
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) {
      throw const FormatException(
        'Không đọc được định dạng ảnh (hỗ trợ PNG/JPEG/WebP).',
      );
    }

    // Zero-generation-loss fast path: if input is already a properly oriented
    // JPEG within size & dimension limits, embed it directly without re-encoding.
    final isJpeg =
        rawBytes.length >= 3 &&
        rawBytes[0] == 0xFF &&
        rawBytes[1] == 0xD8 &&
        rawBytes[2] == 0xFF;
    final orientation = decoded.exif.imageIfd.orientation ?? 1;
    if (isJpeg &&
        orientation == 1 &&
        decoded.width <= maxDimension &&
        decoded.height <= maxDimension &&
        rawBytes.length <= maxEncodedBytes) {
      return AgreementAttachment(
        id: id,
        mime: 'image/jpeg',
        bytesBase64: base64Encode(rawBytes),
        hash: hashService.keccakHex(rawBytes),
        caption: caption.trim(),
      );
    }

    final oriented = img.bakeOrientation(decoded);
    final resized =
        (oriented.width > maxDimension || oriented.height > maxDimension)
        ? (oriented.width >= oriented.height
              ? img.copyResize(oriented, width: maxDimension)
              : img.copyResize(oriented, height: maxDimension))
        : oriented;

    var quality = 75;
    var jpegBytes = Uint8List.fromList(
      img.encodeJpg(resized, quality: quality, chroma: img.JpegChroma.yuv420),
    );
    while (jpegBytes.length > maxEncodedBytes && quality > 40) {
      quality -= 15;
      jpegBytes = Uint8List.fromList(
        img.encodeJpg(resized, quality: quality, chroma: img.JpegChroma.yuv420),
      );
    }
    if (jpegBytes.length > maxEncodedBytes) {
      throw const FormatException(
        'Ảnh vẫn quá lớn sau khi nén (tối đa 512 KiB/ảnh).',
      );
    }

    return AgreementAttachment(
      id: id,
      mime: 'image/jpeg',
      bytesBase64: base64Encode(jpegBytes),
      hash: hashService.keccakHex(jpegBytes),
      caption: caption.trim(),
    );
  }
}

/// Reusable on-device photo picker card for attaching up to 5 compressed
/// images that are embedded directly into the final PDF.
class AgreementPhotoPickerCard extends StatelessWidget {
  const AgreementPhotoPickerCard({
    required this.attachments,
    required this.onChanged,
    this.enabled = true,
    super.key,
  });

  final List<AgreementAttachment> attachments;
  final ValueChanged<List<AgreementAttachment>> onChanged;
  final bool enabled;

  Future<void> _pick(BuildContext context) async {
    final remaining = ImageAttachmentHelper.maxAttachments - attachments.length;
    if (remaining <= 0) return;

    final files = await FilePicker.pickFiles(type: FileType.image);
    if (files.isEmpty) return;

    final next = List<AgreementAttachment>.from(attachments);
    var counter = next.length + 1;
    final errors = <String>[];

    for (final file in files.take(remaining)) {
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) continue;
      try {
        next.add(
          ImageAttachmentHelper.prepareFromBytes(
            rawBytes: bytes,
            id: 'photo-${DateTime.now().millisecondsSinceEpoch}-$counter',
            caption: file.name,
          ),
        );
        counter++;
      } on FormatException catch (e) {
        errors.add('${file.name}: ${e.message}');
      }
    }

    onChanged(next);
    if (errors.isNotEmpty && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(errors.join('\n'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) => SectionCard(
    title: 'Ảnh đính kèm trong PDF (tùy chọn · tối đa 5 ảnh)',
    icon: Icons.photo_library_outlined,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Ảnh hiện trường/giấy tờ được nén cục bộ trên thiết bị và nhúng trực tiếp vào tệp PDF thỏa thuận — không tải lên máy chủ hay bên thứ ba.',
        ),
        const SizedBox(height: 12),
        if (attachments.isNotEmpty) ...[
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (var i = 0; i < attachments.length; i++)
                SizedBox(
                  width: 120,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.memory(
                              attachments[i].bytes,
                              width: 120,
                              height: 90,
                              fit: BoxFit.cover,
                            ),
                          ),
                          if (enabled)
                            Positioned(
                              top: 2,
                              right: 2,
                              child: IconButton.filledTonal(
                                visualDensity: VisualDensity.compact,
                                iconSize: 16,
                                tooltip: 'Xóa ảnh',
                                onPressed: () {
                                  final next = List<AgreementAttachment>.from(
                                    attachments,
                                  )..removeAt(i);
                                  onChanged(next);
                                },
                                icon: const Icon(Icons.close),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        attachments[i].caption.isEmpty
                            ? 'Ảnh ${i + 1}'
                            : attachments[i].caption,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        OutlinedButton.icon(
          onPressed:
              enabled &&
                  attachments.length < ImageAttachmentHelper.maxAttachments
              ? () => _pick(context)
              : null,
          icon: const Icon(Icons.add_a_photo_outlined),
          label: Text(
            attachments.length >= ImageAttachmentHelper.maxAttachments
                ? 'Đã đủ 5 ảnh đính kèm'
                : 'Chọn ảnh nhúng vào PDF (${attachments.length}/${ImageAttachmentHelper.maxAttachments})',
          ),
        ),
      ],
    ),
  );
}
