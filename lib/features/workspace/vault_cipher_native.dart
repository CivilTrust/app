import 'package:cryptography/cryptography.dart';
import 'package:cryptography_flutter/cryptography_flutter.dart';

/// Vault blob encryption, moved off the UI isolate with `compute` so a
/// multi-megabyte vault does not freeze the app while it is saved/opened.
AesGcm createVaultCipher() => BackgroundAesGcm.with256bits();
