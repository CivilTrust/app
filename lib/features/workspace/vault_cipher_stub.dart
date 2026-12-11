import 'package:cryptography/cryptography.dart';

/// Web: WebCrypto is already asynchronous and native-speed.
AesGcm createVaultCipher() => AesGcm.with256bits();
