import 'dart:convert';

import 'package:cryptography/cryptography.dart' as crypto;
import 'package:cryptography/dart.dart' show DartArgon2id;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pointycastle/export.dart';

/// Password-based key derivation for the device vault.
///
/// New vaults use Argon2id (memory-hard, RFC 9106). The legacy
/// `civiltrust-vault/1` header keeps PBKDF2-HMAC-SHA256 readable so an
/// existing device vault is never lost.
abstract class VaultKdf {
  const VaultKdf();

  String get id;

  Map<String, Object?> toJson();

  Future<List<int>> derive(String password, List<int> salt);

  static VaultKdf fromJson(Map<String, dynamic> json) {
    if (json['id'] == Pbkdf2Kdf.idName) {
      final iterations = json['iterations'];
      final bits = json['bits'];
      if (iterations is! int ||
          bits is! int ||
          iterations < 1 ||
          iterations > 2000000 ||
          bits < 128 ||
          bits > 512) {
        throw const FormatException('Tham số PBKDF2 không hợp lệ.');
      }
      return Pbkdf2Kdf(iterations: iterations, bits: bits);
    }
    if (json['id'] == Argon2idKdf.idName) {
      final memory = json['memory'];
      final iterations = json['iterations'];
      final parallelism = json['parallelism'];
      final hashLength = json['hashLength'];
      if (memory is! int ||
          iterations is! int ||
          parallelism is! int ||
          hashLength is! int) {
        throw const FormatException('Tham số Argon2id không hợp lệ.');
      }
      return Argon2idKdf(
        memory: memory,
        iterations: iterations,
        parallelism: parallelism,
        hashLength: hashLength,
      )..validateParameters();
    }
    throw const FormatException('Hàm suy dẫn khóa không được hỗ trợ.');
  }
}

/// Argon2id with OWASP's minimum profile: 19 MiB, t=2, p=1.
class Argon2idKdf extends VaultKdf {
  const Argon2idKdf({
    this.memory = 19456,
    this.iterations = 2,
    this.parallelism = 1,
    this.hashLength = 32,
  });

  static const idName = 'argon2id';

  /// Memory cost in 1 KiB blocks.
  final int memory;
  final int iterations;
  final int parallelism;
  final int hashLength;

  @override
  String get id => idName;

  @override
  Map<String, Object?> toJson() => {
    'id': idName,
    'memory': memory,
    'iterations': iterations,
    'parallelism': parallelism,
    'hashLength': hashLength,
  };

  @override
  Future<List<int>> derive(String password, List<int> salt) {
    validateParameters();
    return compute(_argon2idInBackground, <Object>[
      password,
      Uint8List.fromList(salt),
      memory,
      iterations,
      parallelism,
      hashLength,
    ]);
  }

  void validateParameters() {
    if (memory < 8192 ||
        memory > 1048576 ||
        iterations < 1 ||
        iterations > 16 ||
        parallelism < 1 ||
        parallelism > 16 ||
        hashLength != 32) {
      throw const FormatException('Tham số Argon2id không hợp lệ.');
    }
  }
}

/// Legacy only: `civiltrust-vault/1` files opened on this device.
class Pbkdf2Kdf extends VaultKdf {
  const Pbkdf2Kdf({this.iterations = 600000, this.bits = 256});

  static const idName = 'pbkdf2-hmac-sha256';

  final int iterations;
  final int bits;

  @override
  String get id => idName;

  @override
  Map<String, Object?> toJson() => {
    'id': idName,
    'iterations': iterations,
    'bits': bits,
  };

  @override
  Future<List<int>> derive(String password, List<int> salt) async {
    final keyLengthBytes = (bits + 7) ~/ 8;
    if (kIsWeb) {
      final key = await crypto.Pbkdf2(
        macAlgorithm: crypto.Hmac.sha256(),
        iterations: iterations,
        bits: bits,
      ).deriveKey(
        secretKey: crypto.SecretKey(utf8.encode(password)),
        nonce: salt,
      );
      return key.extractBytes();
    }

    if (await _platformKdfAvailable()) {
      try {
        final key = await _channel.invokeMethod<Uint8List>('pbkdf2HmacSha256', {
          'password': Uint8List.fromList(utf8.encode(password)),
          'salt': Uint8List.fromList(salt),
          'iterations': iterations,
          'keyLengthBytes': keyLengthBytes,
        });
        if (key != null && key.length == keyLengthBytes) return key;
      } catch (_) {
        _platformKdfSupported = false;
      }
    }

    return compute(_pbkdf2InBackground, <Object>[
      Uint8List.fromList(utf8.encode(password)),
      Uint8List.fromList(salt),
      iterations,
      bits,
    ]);
  }
}

Future<List<int>> _argon2idInBackground(List<Object> args) async {
  final key = await DartArgon2id(
    memory: args[2] as int,
    iterations: args[3] as int,
    parallelism: args[4] as int,
    hashLength: args[5] as int,
    maxIsolates: 1,
  ).deriveKey(
    secretKey: crypto.SecretKey(utf8.encode(args[0] as String)),
    nonce: args[1] as Uint8List,
  );
  return key.extractBytes();
}

List<int> _pbkdf2InBackground(List<Object> args) {
  final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
    ..init(
      Pbkdf2Parameters(
        args[1] as Uint8List,
        args[2] as int,
        ((args[3] as int) + 7) ~/ 8,
      ),
    );
  return derivator.process(args[0] as Uint8List);
}

const _channel = MethodChannel('civiltrust/vault-kdf');

// PBKDF2-HMAC-SHA256("password", "salt", 1, 32).
const _selfTestPassword = 'password';
const _selfTestSalt = 'salt';
const _selfTestExpected =
    '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b';

bool? _platformKdfSupported;

Future<bool> _platformKdfAvailable() async {
  final cached = _platformKdfSupported;
  if (cached != null) return cached;
  _platformKdfSupported = false;
  if (defaultTargetPlatform != TargetPlatform.android) return false;
  try {
    final key = await _channel.invokeMethod<Uint8List>('pbkdf2HmacSha256', {
      'password': Uint8List.fromList(utf8.encode(_selfTestPassword)),
      'salt': Uint8List.fromList(utf8.encode(_selfTestSalt)),
      'iterations': 1,
      'keyLengthBytes': 32,
    });
    _platformKdfSupported =
        key != null && key.length == 32 && _hex(key) == _selfTestExpected;
  } catch (_) {
    _platformKdfSupported = false;
  }
  return _platformKdfSupported ?? false;
}

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
