import 'dart:convert';
import 'dart:io';

import 'package:civiltrust_app/features/identity/icao_pkd_parser.dart';

/// Extracts deduplicated CSCA certificates from the repo-root ICAO PKD LDIF
/// and UN CSCA Master List `.ml` into `assets/trust_anchors/csca_master_list.json`.
///
/// Run from `app/`:
///   dart run tool/extract_csca_trust_anchors.dart
Future<void> main(List<String> args) async {
  final ldifFile = File('../icaopkd-002-complete-545.ldif');
  final mlFile = File('../ICAO_ML_20261013112327.ml');
  final outFile = File('assets/trust_anchors/csca_master_list.json');

  final byFingerprint = <String, CscaCertificateInfo>{};
  final sources = <String>[];

  if (ldifFile.existsSync()) {
    final text = await ldifFile.readAsString();
    final certs = IcaoMasterListParser.parseLdif(text);
    for (final c in certs) {
      byFingerprint.putIfAbsent(c.sha256Fingerprint, () => c);
    }
    sources.add('icaopkd-002-complete-545.ldif (${certs.length} unique certs)');
    stdout.writeln(
      'Parsed ${ldifFile.path}: ${certs.length} unique CSCA certificates.',
    );
  } else {
    stderr.writeln('Warning: ${ldifFile.path} not found.');
  }

  if (mlFile.existsSync()) {
    final bytes = await mlFile.readAsBytes();
    final certs = IcaoMasterListParser.parseMasterListCms(
      bytes,
      sourceDn: 'ICAO_ML_20261013112327.ml',
    );
    for (final c in certs) {
      byFingerprint.putIfAbsent(c.sha256Fingerprint, () => c);
    }
    sources.add('ICAO_ML_20261013112327.ml (${certs.length} certs)');
    stdout.writeln(
      'Parsed ${mlFile.path}: ${certs.length} CSCA certificates.',
    );
  }

  if (byFingerprint.isEmpty) {
    stderr.writeln('Error: no CSCA certificates extracted.');
    exitCode = 1;
    return;
  }

  final sorted = byFingerprint.values.toList()
    ..sort((a, b) {
      final byCountry = a.country.compareTo(b.country);
      if (byCountry != 0) return byCountry;
      return a.sha256Fingerprint.compareTo(b.sha256Fingerprint);
    });

  final store = CscaTrustStore(
    version: 'icao-pkd-v545+un-ml-20261013',
    generatedAt: DateTime.now().toUtc(),
    sources: sources,
    certificates: sorted,
  );

  await outFile.parent.create(recursive: true);
  await outFile.writeAsString(jsonEncode(store.toJson()));

  stdout.writeln(
    'Wrote ${outFile.path}: ${store.certificates.length} certificates across '
    '${store.countries.length} countries.',
  );
  stdout.writeln(
    'Vietnam CSCA certificates: ${store.vietnamCertificates.length} '
    '(hasVietnamEPassportCsca=${store.hasVietnamEPassportCsca})',
  );
  for (final vn in store.vietnamCertificates) {
    stdout.writeln(
      '  - [${vn.keyAlgorithm}] ${vn.subjectDn} '
      '(${vn.notBefore.toIso8601String().substring(0, 10)}..${vn.notAfter.toIso8601String().substring(0, 10)})',
    );
  }
}
