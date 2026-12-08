import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:web3dart/web3dart.dart' as web3;

import '../../core/encoding/encoding_utils.dart';
import 'signed_commitment_token.dart';

class RegistryRpcException implements Exception {
  const RegistryRpcException(this.message);
  final String message;

  @override
  String toString() => message;
}

class OnChainAgreementVerification {
  const OnChainAgreementVerification({
    required this.isValid,
    required this.anchoredAt,
    required this.batchSize,
  });

  final bool isValid;
  final int anchoredAt;
  final int batchSize;
}

class OnChainBatchInfo {
  const OnChainBatchInfo({
    required this.merkleRoot,
    required this.anchoredAt,
    required this.totalAgreements,
  });

  final String merkleRoot;
  final int anchoredAt;
  final int totalAgreements;
}

/// Read-only JSON-RPC client for CivilTrustRegistry (`eth_chainId` + `eth_call`).
/// Never holds private keys or sends transactions.
class RegistryRpcClient {
  RegistryRpcClient({
    required this.rpcUrl,
    required this.registryContract,
    required this.expectedChainId,
    http.Client? client,
    this.timeout = const Duration(seconds: 10),
  }) : _client = client ?? http.Client();

  final String rpcUrl;
  final String registryContract;
  final int expectedChainId;
  final http.Client _client;
  final Duration timeout;

  static final web3.ContractAbi _abi = web3.ContractAbi.fromJson(
    jsonEncode([
      {
        'type': 'function',
        'name': 'verifyAgreement',
        'stateMutability': 'view',
        'inputs': [
          {'name': 'dateKey', 'type': 'uint256'},
          {'name': 'agreementHash', 'type': 'bytes32'},
          {'name': 'merkleProof', 'type': 'bytes32[]'},
        ],
        'outputs': [
          {'name': 'isValid', 'type': 'bool'},
          {'name': 'anchoredAt', 'type': 'uint64'},
          {'name': 'batchSize', 'type': 'uint32'},
        ],
      },
      {
        'type': 'function',
        'name': 'verifyReceipt',
        'stateMutability': 'view',
        'inputs': [
          {'name': 'agreementHash', 'type': 'bytes32'},
          {'name': 'dateKey', 'type': 'uint256'},
          {'name': 'timestamp', 'type': 'uint64'},
          {'name': 'nonce', 'type': 'bytes32'},
          {'name': 'signature', 'type': 'bytes'},
        ],
        'outputs': [
          {'name': 'isValid', 'type': 'bool'},
        ],
      },
      {
        'type': 'function',
        'name': 'batches',
        'stateMutability': 'view',
        'inputs': [
          {'name': 'dateKey', 'type': 'uint256'},
        ],
        'outputs': [
          {'name': 'merkleRoot', 'type': 'bytes32'},
          {'name': 'anchoredAt', 'type': 'uint64'},
          {'name': 'totalAgreements', 'type': 'uint32'},
        ],
      },
    ]),
    'CivilTrustRegistry',
  );

  web3.ContractFunction _fn(String name) =>
      _abi.functions.singleWhere((f) => f.name == name);

  Future<int> chainId() async {
    final result = await _rpc('eth_chainId', const []);
    if (result is! String || !result.startsWith('0x')) {
      throw const RegistryRpcException('RPC trả về chainId không hợp lệ.');
    }
    return int.parse(result.substring(2), radix: 16);
  }

  Future<void> ensureChainId() async {
    final actual = await chainId();
    if (actual != expectedChainId) {
      throw RegistryRpcException(
        'Sai chain ID: RPC trả $actual, cấu hình yêu cầu $expectedChainId.',
      );
    }
  }

  Future<OnChainAgreementVerification> verifyAgreement({
    required int dateKey,
    required String agreementHash,
    required List<String> merkleProof,
  }) async {
    await ensureChainId();
    final fn = _fn('verifyAgreement');
    final calldata = fn.encodeCall([
      BigInt.from(dateKey),
      hexToBytes(agreementHash),
      merkleProof.map(hexToBytes).toList(),
    ]);
    final decoded = fn.decodeReturnValues(await _ethCall(calldata));
    return OnChainAgreementVerification(
      isValid: decoded[0] as bool,
      anchoredAt: (decoded[1] as BigInt).toInt(),
      batchSize: (decoded[2] as BigInt).toInt(),
    );
  }

  Future<bool> verifyReceipt(SignedCommitmentToken sct) async {
    await ensureChainId();
    final fn = _fn('verifyReceipt');
    final calldata = fn.encodeCall([
      hexToBytes(sct.message.agreementHash),
      BigInt.from(sct.message.dateKey),
      BigInt.from(sct.message.timestamp),
      hexToBytes(sct.message.nonce),
      hexToBytes(sct.signature),
    ]);
    final decoded = fn.decodeReturnValues(await _ethCall(calldata));
    return decoded[0] as bool;
  }

  Future<OnChainBatchInfo> getBatch(int dateKey) async {
    await ensureChainId();
    final fn = _fn('batches');
    final calldata = fn.encodeCall([BigInt.from(dateKey)]);
    final decoded = fn.decodeReturnValues(await _ethCall(calldata));
    return OnChainBatchInfo(
      merkleRoot: bytesToHex(decoded[0] as Uint8List),
      anchoredAt: (decoded[1] as BigInt).toInt(),
      totalAgreements: (decoded[2] as BigInt).toInt(),
    );
  }

  Future<String> _ethCall(Uint8List data) async {
    final result = await _rpc('eth_call', [
      {'to': registryContract, 'data': bytesToHex(data)},
      'latest',
    ]);
    if (result is! String || !result.startsWith('0x')) {
      throw const RegistryRpcException('RPC eth_call trả dữ liệu không hợp lệ.');
    }
    return result;
  }

  Future<Object?> _rpc(String method, List<Object?> params) async {
    late final http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse(rpcUrl),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({
              'jsonrpc': '2.0',
              'id': 1,
              'method': method,
              'params': params,
            }),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const RegistryRpcException('Kết nối RPC quá thời gian.');
    } on http.ClientException catch (error) {
      throw RegistryRpcException('Lỗi mạng RPC: $error');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw RegistryRpcException('RPC HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const RegistryRpcException('Phản hồi JSON-RPC không hợp lệ.');
    }
    if (decoded['error'] != null) {
      final err = decoded['error'];
      final msg = err is Map ? err['message']?.toString() : err.toString();
      throw RegistryRpcException('Lỗi RPC: ${msg ?? 'unknown'}');
    }
    return decoded['result'];
  }
}
