abstract interface class VaultStorage {
  Future<String?> read();

  /// Must atomically reject stale revisions across tabs/processes.
  Future<void> write(String encrypted, int expectedRevision);

  /// Removes the stored ciphertext. Only used by an explicit vault reset.
  Future<void> delete();
}

class VaultConflict implements Exception {
  const VaultConflict();
  @override
  String toString() =>
      'Kho đã thay đổi ở tab khác. Hãy khóa và mở lại trước khi tiếp tục.';
}

class MemoryVaultStorage implements VaultStorage {
  String? value;
  int revision = 0;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String encrypted, int expectedRevision) async {
    if (revision != expectedRevision) throw const VaultConflict();
    value = encrypted;
    revision++;
  }
  @override
  Future<void> delete() async {
    value = null;
    revision = 0;
  }
}
