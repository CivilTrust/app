import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../core/encoding/encoding_utils.dart';
import '../sessions/session_cipher.dart';
import '../sessions/session_models.dart';
import 'vault_cipher_factory.dart';
import 'vault_kdf.dart';
import 'vault_storage.dart';
import 'workflow_event.dart';

/// Encrypts the vault payload on a background isolate (canonical JSON +
/// UTF-8 encoding included).
Future<Map<String, Object?>> _encryptVault(Map<String, Object?> args) async {
  final box = await SessionCipher().encrypt(
    {
      'revision': args['revision'] as int,
      'records': args['records'] as Map<String, dynamic>,
    },
    (args['key'] as List).cast<int>(),
  );
  return box.toJson();
}

class AgreementVault extends ChangeNotifier {
  AgreementVault(this.storage);
  final VaultStorage storage;

  /// New vaults are written as `civiltrust-vault/2` (Argon2id). Files written
  /// by earlier builds use `civiltrust-vault/1` (PBKDF2) and stay readable.
  static const schema = 'civiltrust-vault/2';
  static const legacySchema = 'civiltrust-vault/1';
  static const legacyIterations = 600000;
  static const currentKdf = Argon2idKdf();
  static const maxBytes = 64 * 1024 * 1024;

  final _cipher = SessionCipher(cipher: createVaultCipher());
  List<int>? _key;
  String? _salt;
  VaultKdf _kdf = currentKdf;
  int _revision = 0;
  Map<String, dynamic> _records = {};
  Future<void> _queue = Future.value();
  Map<String, dynamic>? _viewSource;
  List<Map<String, dynamic>>? _view;

  bool get unlocked => _key != null;

  /// Bumped on every successful save; lets callers memoise derived views.
  int get revision => _revision;

  /// Read-only snapshot of every record. Decoded once per revision; callers
  /// must not mutate the returned maps (use [recordById] for a private copy).
  List<Map<String, dynamic>> get records {
    final cached = _view;
    if (cached != null && identical(_viewSource, _records)) return cached;
    _viewSource = _records;
    return _view = List.unmodifiable([
      for (final record in _records.values)
        deepCopyJson(record) as Map<String, dynamic>,
    ]);
  }

  /// Private copy of a single record, without copying the whole vault.
  Map<String, dynamic>? recordById(String id) {
    final record = _records[id];
    if (record == null) return null;
    return deepCopyJson(record) as Map<String, dynamic>;
  }

  Future<bool> get exists async => await storage.read() != null;

  Future<void> unlock(String password) async {
    if (password.length < 12 || password.length > 256) {
      throw const FormatException(
        'Dùng mật khẩu kho từ 12 đến 256 ký tự. Không có chức năng quên mật khẩu.',
      );
    }
    final source = await storage.read();
    late String salt;
    Map<String, dynamic>? decoded;
    VaultKdf kdf = currentKdf;
    if (source == null) {
      final random = Random.secure();
      salt = base64UrlNoPadding(List.generate(16, (_) => random.nextInt(256)));
    } else {
      final parsed = _parse(source);
      decoded = parsed.json;
      kdf = parsed.kdf;
      salt = decoded['salt'] as String;
    }
    final key = List<int>.of(
      await kdf.derive(password, base64UrlDecodeNoPadding(salt)),
    );
    Map<String, dynamic> records = {};
    try {
      if (decoded != null) {
        final content = await _cipher.decrypt(
          EncryptedEnvelope.fromJson(
            Map<String, dynamic>.from(decoded['box'] as Map),
          ),
          key,
        );
        records = Map<String, dynamic>.from(content['records'] as Map);
        if (content['revision'] != decoded['revision']) {
          throw const FormatException('Vault revision mismatch');
        }
      }
    } catch (_) {
      key.fillRange(0, key.length, 0);
      throw const FormatException('Sai mật khẩu hoặc gói kho đã hỏng.');
    }
    lock();
    _key = key;
    _salt = salt;
    _kdf = kdf;
    _revision = decoded?['revision'] as int? ?? 0;
    _records = records;
    if (source == null) {
      try {
        await _save(records);
      } catch (_) {
        lock();
        rethrow;
      }
    } else if (_kdf is Pbkdf2Kdf) {
      // One-time upgrade: the password is known here, so re-key with Argon2id
      // and rewrite the file. A failed rewrite leaves the vault usable.
      await _upgradeKdf(password);
    }
    notifyListeners();
  }

  Future<void> _upgradeKdf(String password) async {
    final random = Random.secure();
    final salt = base64UrlNoPadding(
      List.generate(16, (_) => random.nextInt(256)),
    );
    final List<int> key;
    try {
      key = List<int>.of(
        await currentKdf.derive(password, base64UrlDecodeNoPadding(salt)),
      );
    } catch (_) {
      return; // Keep the working key rather than failing the unlock.
    }
    _key?.fillRange(0, _key!.length, 0);
    _key = key;
    _salt = salt;
    _kdf = currentKdf;
    try {
      await _save(_records);
    } catch (_) {
      // Stays readable in memory; the next successful save writes Argon2id.
    }
  }

  ({Map<String, dynamic> json, VaultKdf kdf}) _parse(String source) {
    if (source.length > maxBytes) {
      throw const FormatException('Gói kho quá lớn.');
    }
    final json = jsonDecodeObject(source);
    final salt = json['salt'];
    if (salt is! String ||
        base64UrlDecodeNoPadding(salt).length != 16 ||
        json['revision'] is! int ||
        (json['revision'] as int) < 1 ||
        json['box'] is! Map) {
      throw const FormatException('Định dạng kho không được hỗ trợ.');
    }
    final kdf = switch (json['schema']) {
      legacySchema => _legacyKdf(json),
      schema => _currentKdf(json),
      _ => throw const FormatException('Định dạng kho không được hỗ trợ.'),
    };
    return (json: json, kdf: kdf);
  }

  VaultKdf _legacyKdf(Map<String, dynamic> json) {
    if (json['iterations'] != legacyIterations) {
      throw const FormatException('Định dạng kho không được hỗ trợ.');
    }
    return const Pbkdf2Kdf();
  }

  VaultKdf _currentKdf(Map<String, dynamic> json) {
    final kdf = json['kdf'];
    if (kdf is! Map) {
      throw const FormatException('Định dạng kho không được hỗ trợ.');
    }
    return VaultKdf.fromJson(Map<String, dynamic>.from(kdf));
  }

  Future<void> _save(Map<String, dynamic> next) async {
    final key = _key;
    if (key == null) throw StateError('Hãy mở khóa kho trước.');
    final expected = _revision;
    // Canonical JSON + UTF-8 of the whole vault is the expensive part of a
    // save; keeping it on the UI isolate stalled every autosave once the vault
    // held a few MB of evidence archives.
    final box = await compute(_encryptVault, <String, Object?>{
      'revision': expected + 1,
      'records': next,
      'key': key,
    });
    if (!identical(key, _key)) {
      throw StateError('Kho đã khóa; chưa lưu thay đổi.');
    }
    final payload = jsonEncode({
      'schema': schema,
      'kdf': _kdf.toJson(),
      'salt': _salt,
      'revision': expected + 1,
      'box': box,
    });
    if (payload.length > maxBytes) {
      throw StateError(
        'Kho vượt giới hạn demo; xuất gói khôi phục và kiểm tra dung lượng.',
      );
    }
    await storage.write(payload, expected);
    if (!identical(key, _key)) return;
    _revision++;
    _records = next;
    notifyListeners();
  }

  Future<void> put(String id, Map<String, dynamic> record) {
    final requestedKey = _key;
    final done = _queue.then((_) async {
      if (requestedKey == null || !identical(requestedKey, _key)) {
        throw StateError('Kho đã khóa/đổi phiên mở; thay đổi chưa được lưu.');
      }
      await _save({..._records, id: deepCopyJson(record)});
    });
    _queue = done.catchError((_) {});
    return done;
  }

  Future<String> exportEncrypted() async {
    if (!unlocked) throw StateError('Hãy mở khóa kho trước.');
    await _queue;
    return (await storage.read())!;
  }

  Future<void> importEncrypted(String source, String password) async {
    _parse(source);
    // Decrypt into an isolated vault first; never replace the current vault on failure.
    final temporary = MemoryVaultStorage()..value = source;
    final candidate = AgreementVault(temporary);
    try {
      await candidate.unlock(password);
      if (!unlocked) {
        throw StateError('Mở khóa/tạo kho hiện tại trước khi nhập.');
      }
      for (final record in candidate.records) {
        final id = record['localId'] as String;
        // Existing records win: importing an old backup cannot roll them back.
        if (!_records.containsKey(id)) {
          await put(id, record);
        } else {
          final current = Map<String, dynamic>.from(_records[id] as Map);
          // Recover a missing action key without rolling back the newer snapshot.
          if (current['readOnly'] == true &&
              record['actionSeed'] is String &&
              current['key'] == record['key'] &&
              current['token'] == record['token'] &&
              current['role'] == record['role']) {
            final restored = await WorkflowKey(
              base64UrlDecodeNoPadding(record['actionSeed'] as String),
            ).publicKey;
            if ((current['registeredKeys'] as Map?)?[current['role']] ==
                restored) {
              await put(id, {
                ...current,
                'actionSeed': record['actionSeed'],
                'readOnly': false,
              });
            }
          }
        }
      }
    } finally {
      candidate.lock();
      candidate.dispose();
    }
  }

  /// Deletes the encrypted vault so the user can start over after forgetting
  /// the password. Irreversible; the caller must confirm twice.
  Future<void> destroy() async {
    await _queue;
    await storage.delete();
    lock();
  }

  void lock() {
    _key?.fillRange(0, _key!.length, 0);
    _key = null;
    _records = {};
    _salt = null;
    _revision = 0;
    _view = null;
    _viewSource = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _key?.fillRange(0, _key!.length, 0);
    _key = null;
    _records = {};
    super.dispose();
  }
}
