import 'dart:convert';

import 'package:flutter/services.dart';

import 'icao_pkd_parser.dart';

/// Loads and caches the bundled ICAO PKD CSCA Master List trust anchors
/// extracted from `icaopkd-002-complete-545.ldif` and `ICAO_ML_20261013112327.ml`.
class CscaTrustStoreLoader {
  static const assetPath = 'assets/trust_anchors/csca_master_list.json';
  static CscaTrustStore? _cached;

  static Future<CscaTrustStore> load({AssetBundle? bundle}) async {
    if (_cached != null && bundle == null) return _cached!;
    final source = bundle ?? rootBundle;
    final raw = await source.loadString(assetPath);
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final store = CscaTrustStore.fromJson(decoded);
    if (bundle == null) _cached = store;
    return store;
  }

  static void clearCache() => _cached = null;
}
