import 'dart:convert';

import 'package:civiltrust_app/core/encoding/encoding_utils.dart';
import 'package:civiltrust_app/features/sessions/session_cipher.dart';
import 'package:civiltrust_app/features/sessions/session_models.dart';
import 'package:civiltrust_app/features/workspace/agreement_vault.dart';
import 'package:civiltrust_app/features/workspace/vault_kdf.dart';
import 'package:civiltrust_app/features/workspace/vault_storage.dart';
import 'package:flutter_test/flutter_test.dart';

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  test(
    'Argon2id matches the RFC 9106 reference vector',
    () async {
      final key = await const Argon2idKdf(
        memory: 65536,
        iterations: 2,
        parallelism: 1,
      ).derive('password', utf8.encode('somesalt'));
      expect(
        _hex(key),
        '09316115d5cf24ed5a15a31a3ba326e5cf32edc24702987c02b6566f61913cf7',
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'new vaults are written as Argon2id and reopen',
    () async {
      final storage = MemoryVaultStorage();
      final vault = AgreementVault(storage);
      await vault.unlock('a long test passphrase');
      await vault.put('session', {'localId': 'session', 'token': 'TOKEN'});

      final header = jsonDecodeObject(storage.value!);
      expect(header['schema'], 'civiltrust-vault/2');
      final kdf = Map<String, dynamic>.from(header['kdf'] as Map);
      expect(kdf['id'], 'argon2id');
      expect(kdf['memory'], 19456);
      expect(kdf['iterations'], 2);
      expect(storage.value, isNot(contains('TOKEN')));

      vault.lock();
      final reopened = AgreementVault(storage);
      await reopened.unlock('a long test passphrase');
      expect(reopened.records.single['token'], 'TOKEN');
      reopened.dispose();
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'legacy PBKDF2 vaults still open and stay readable after a save',
    () async {
      const password = 'a long test passphrase';
      const salt = 'AAECAwQFBgcICQoLDA0ODw';
      final key = await const Pbkdf2Kdf().derive(
        password,
        base64UrlDecodeNoPadding(salt),
      );
      final box = await SessionCipher().encrypt({
        'revision': 1,
        'records': {
          'session': {'localId': 'session', 'token': 'LEGACY'},
        },
      }, key);

      final storage = MemoryVaultStorage()
        ..revision = 1
        ..value = jsonEncode({
          'schema': 'civiltrust-vault/1',
          'iterations': 600000,
          'salt': salt,
          'revision': 1,
          'box': box.toJson(),
        });

      final vault = AgreementVault(storage);
      await vault.unlock(password);
      expect(vault.records.single['token'], 'LEGACY');

      // Opening an old vault re-keys it with Argon2id on the spot.
      var header = jsonDecodeObject(storage.value!);
      expect(header['schema'], 'civiltrust-vault/2');
      expect(
        Map<String, dynamic>.from(header['kdf'] as Map)['id'],
        'argon2id',
      );

      await vault.put('second', {'localId': 'second', 'token': 'NEW'});
      header = jsonDecodeObject(storage.value!);
      expect(
        Map<String, dynamic>.from(header['kdf'] as Map)['id'],
        'argon2id',
      );

      vault.lock();
      final reopened = AgreementVault(storage);
      await reopened.unlock(password);
      expect(reopened.records.map((r) => r['token']).toSet(), {
        'LEGACY',
        'NEW',
      });
      reopened.dispose();
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
  test(
    'destroy wipes the vault so a new one can be created',
    () async {
      final storage = MemoryVaultStorage();
      final vault = AgreementVault(storage);
      await vault.unlock('a long test passphrase');
      await vault.put('session', {'localId': 'session', 'token': 'TOKEN'});

      await vault.destroy();
      expect(vault.unlocked, isFalse);
      expect(vault.records, isEmpty);
      expect(await storage.read(), isNull);

      final fresh = AgreementVault(storage);
      await fresh.unlock('another test passphrase');
      expect(fresh.records, isEmpty);
      expect(await storage.read(), isNotNull);
      fresh.dispose();
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
