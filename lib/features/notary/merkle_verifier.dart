import 'dart:typed_data';

import '../../core/crypto/hash_service.dart';
import '../../core/encoding/encoding_utils.dart';

/// Verifies Merkle inclusion proofs compatible with OpenZeppelin v5
/// `MerkleProof.verifyCalldata` and `CivilTrustRegistry.verifyAgreement`.
class MerkleVerifier {
  const MerkleVerifier([this._hash = const HashService()]);

  final HashService _hash;

  /// Leaf = keccak256(bytes.concat(keccak256(abi.encode(agreementHash)))).
  String hashAgreementLeaf(String agreementHash) {
    final inner = _hash.keccakBytes(_bytes32(agreementHash, 'agreementHash'));
    return bytesToHex(_hash.keccakBytes(inner));
  }

  /// OpenZeppelin commutative sorted-pair parent hash.
  String hashPair(String a, String b) {
    final leftBytes = _bytes32(a, 'a');
    final rightBytes = _bytes32(b, 'b');
    final leftVal = _toBigInt(leftBytes);
    final rightVal = _toBigInt(rightBytes);
    final combined = Uint8List(64);
    if (leftVal < rightVal) {
      combined.setRange(0, 32, leftBytes);
      combined.setRange(32, 64, rightBytes);
    } else {
      combined.setRange(0, 32, rightBytes);
      combined.setRange(32, 64, leftBytes);
    }
    return bytesToHex(_hash.keccakBytes(combined));
  }

  String computeRoot({
    required String agreementHash,
    required List<String> proof,
  }) {
    var current = hashAgreementLeaf(agreementHash);
    for (final sibling in proof) {
      current = hashPair(current, sibling);
    }
    return current;
  }

  bool verifyProof({
    required String agreementHash,
    required List<String> proof,
    required String root,
  }) {
    if (!_isBytes32(agreementHash) || !_isBytes32(root)) return false;
    if (_toBigInt(_bytes32(root, 'root')) == BigInt.zero) return false;
    for (final item in proof) {
      if (!_isBytes32(item)) return false;
    }
    return computeRoot(agreementHash: agreementHash, proof: proof).toLowerCase() ==
        root.toLowerCase();
  }

  static bool _isBytes32(String value) =>
      RegExp(r'^0x[0-9a-fA-F]{64}$').hasMatch(value);

  static Uint8List _bytes32(String value, String field) {
    if (!_isBytes32(value)) {
      throw FormatException('$field must be a 32-byte hex string');
    }
    return hexToBytes(value);
  }

  static BigInt _toBigInt(Uint8List bytes) =>
      BigInt.parse(bytesToHex(bytes, include0x: false), radix: 16);
}
