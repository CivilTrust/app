import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';

import '../../ui/notifier.dart';
import '../../ui/save_bytes.dart';

import '../../core/encoding/encoding_utils.dart';

/// Encrypts and decrypts an exported CivilTrust `.zip` bundle with a
/// user-chosen password (PBKDF2-HMAC-SHA256 + AES-256-GCM) without altering
/// `agreement.pdf` or its `keccak256` hash.
class ProtectedBundleCodec {
  static const schema = 'civiltrust-protected-bundle/1';
  static const defaultIterations = 600000;
  static const minPasswordLength = 8;
  static const maxPasswordLength = 256;

  static bool isProtectedBundle(Uint8List bytes) {
    if (bytes.isEmpty || bytes.first != 0x7B /* '{' */) return false;
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      return decoded is Map && decoded['schema'] == schema;
    } catch (_) {
      return false;
    }
  }

  static Future<Uint8List> encryptZip(
    Uint8List zipBytes,
    String password, {
    int iterations = defaultIterations,
  }) async {
    if (password.length < minPasswordLength ||
        password.length > maxPasswordLength) {
      throw const FormatException(
        'Mật khẩu gói phải từ 8 đến 256 ký tự.',
      );
    }
    final random = Random.secure();
    final salt = Uint8List.fromList(
      List<int>.generate(16, (_) => random.nextInt(256)),
    );
    final key = await _derive(password, salt, iterations);
    final algorithm = AesGcm.with256bits();
    final nonce = algorithm.newNonce();
    final secretBox = await algorithm.encrypt(
      zipBytes,
      secretKey: SecretKey(key),
      nonce: nonce,
      aad: utf8.encode(schema),
    );
    key.fillRange(0, key.length, 0);

    final payload = {
      'schema': schema,
      'kdf': 'PBKDF2-HMAC-SHA256',
      'iterations': iterations,
      'salt': base64UrlNoPadding(salt),
      'cipher': 'AES-256-GCM',
      'nonce': base64UrlNoPadding(secretBox.nonce),
      'mac': base64UrlNoPadding(secretBox.mac.bytes),
      'ciphertext': base64UrlNoPadding(secretBox.cipherText),
    };
    return Uint8List.fromList(utf8.encode(jsonEncode(payload)));
  }

  static Future<Uint8List> decryptZip(
    Uint8List protectedBytes,
    String password,
  ) async {
    if (password.isEmpty) {
      throw const FormatException('Vui lòng nhập mật khẩu để mở gói.');
    }
    final decoded = jsonDecode(utf8.decode(protectedBytes));
    if (decoded is! Map || decoded['schema'] != schema) {
      throw const FormatException('Không phải gói bảo vệ CivilTrust hợp lệ.');
    }
    final iterations = decoded['iterations'];
    if (iterations is! int || iterations < 10000 || iterations > 2000000) {
      throw const FormatException('Tham số KDF của gói không hợp lệ.');
    }
    final salt = base64UrlDecodeNoPadding(decoded['salt'] as String);
    final nonce = base64UrlDecodeNoPadding(decoded['nonce'] as String);
    final macBytes = base64UrlDecodeNoPadding(decoded['mac'] as String);
    final cipherText = base64UrlDecodeNoPadding(
      decoded['ciphertext'] as String,
    );

    final key = await _derive(password, salt, iterations);
    try {
      final algorithm = AesGcm.with256bits();
      final clear = await algorithm.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
        secretKey: SecretKey(key),
        aad: utf8.encode(schema),
      );
      return Uint8List.fromList(clear);
    } catch (_) {
      throw const FormatException('Sai mật khẩu hoặc gói đã bị hỏng.');
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  static Future<List<int>> _derive(
    String password,
    List<int> salt,
    int iterations,
  ) async {
    final secretKey = await Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    ).deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
    return List<int>.of(await secretKey.extractBytes());
  }
}

/// Prompts the user whether to export a plain `.zip` or an AES-256-GCM
/// password-protected `.ctbundle` (preserving the exact inner PDF hash).
Future<void> exportBundleWithOptionalPassword(
  BuildContext context, {
  required String baseName,
  required Uint8List zipBytes,
}) async {
  final password = await showDialog<String?>(
    context: context,
    builder: (ctx) => const _ExportPasswordDialog(),
  );
  if (password == null) return; // cancelled

  if (password.isEmpty) {
    await _saveAndConfirm(context, '$baseName.zip', zipBytes);
    return;
  }

  final encrypted = await ProtectedBundleCodec.encryptZip(zipBytes, password);
  await _saveAndConfirm(context, '$baseName.ctbundle', encrypted);

  // The user picked the destination in the system dialog; confirm the name.
  if (context.mounted) {
    showAppToast(context, 'Đã lưu gói bằng chứng.');
  }
}



Future<void> _saveAndConfirm(
  BuildContext context,
  String fileName,
  Uint8List bytes,
) async {
  final saved = await saveBytes(
    fileName: fileName,
    bytes: bytes,
    mimeType: fileName.endsWith('.zip')
        ? 'application/zip'
        : 'application/octet-stream',
  );
  if (saved == null || !context.mounted) return;
}

/// Prompts the user for the password of a `.ctbundle` file.
Future<String?> promptBundlePassword(BuildContext context) =>
    showDialog<String>(
      context: context,
      builder: (ctx) => const _UnlockBundleDialog(),
    );

class _ExportPasswordDialog extends StatefulWidget {
  const _ExportPasswordDialog();

  @override
  State<_ExportPasswordDialog> createState() => _ExportPasswordDialogState();
}

class _ExportPasswordDialogState extends State<_ExportPasswordDialog> {
  bool _protect = false;
  final _pass = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _pass.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_protect) {
      Navigator.of(context).pop('');
      return;
    }
    if (_pass.text.length < ProtectedBundleCodec.minPasswordLength) {
      setState(() => _error = 'Mật khẩu tối thiểu 8 ký tự.');
      return;
    }
    if (_pass.text != _confirm.text) {
      setState(() => _error = 'Mật khẩu nhập lại không khớp.');
      return;
    }
    Navigator.of(context).pop(_pass.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Xuất gói bằng chứng'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _protect,
            onChanged: (v) => setState(() {
              _protect = v ?? false;
              _error = null;
            }),
            title: const Text('Đặt mật khẩu bảo vệ gói (.ctbundle)'),
            subtitle: const Text(
              'Mã hóa AES-256-GCM toàn bộ gói nhưng giữ nguyên mã hash PDF khi mở khóa.',
            ),
          ),
          if (_protect) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _pass,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Mật khẩu (tối thiểu 8 ký tự)',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _confirm,
              obscureText: true,
              decoration: InputDecoration(
                labelText: 'Nhập lại mật khẩu',
                errorText: _error,
              ),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(null),
        child: const Text('Hủy'),
      ),
      FilledButton(
        onPressed: _submit,
        child: Text(_protect ? 'Mã hóa & tải về' : 'Tải gói ZIP'),
      ),
    ],
  );
}

class _UnlockBundleDialog extends StatefulWidget {
  const _UnlockBundleDialog();

  @override
  State<_UnlockBundleDialog> createState() => _UnlockBundleDialogState();
}

class _UnlockBundleDialogState extends State<_UnlockBundleDialog> {
  final _pass = TextEditingController();

  @override
  void dispose() {
    _pass.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Gói có mật khẩu bảo vệ'),
    content: TextField(
      controller: _pass,
      obscureText: true,
      autofocus: true,
      decoration: const InputDecoration(labelText: 'Nhập mật khẩu để mở gói'),
      onSubmitted: (_) => Navigator.of(context).pop(_pass.text),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(null),
        child: const Text('Hủy'),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(_pass.text),
        child: const Text('Mở khóa & kiểm chứng'),
      ),
    ],
  );
}
