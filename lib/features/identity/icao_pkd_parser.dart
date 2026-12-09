import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' as pc;

/// Compact representation of an ICAO PKD CSCA X.509 certificate extracted from
/// an LDIF or `.ml` Master List.
class CscaCertificateInfo {
  const CscaCertificateInfo({
    required this.country,
    required this.subjectDn,
    required this.issuerDn,
    required this.serialHex,
    required this.notBefore,
    required this.notAfter,
    required this.sha256Fingerprint,
    required this.keyAlgorithm,
    required this.derBase64,
    this.sourceMasterListDn,
  });

  factory CscaCertificateInfo.fromJson(Map<String, dynamic> json) =>
      CscaCertificateInfo(
        country: json['country'] as String? ?? '',
        subjectDn: json['subjectDn'] as String,
        issuerDn: json['issuerDn'] as String,
        serialHex: json['serialHex'] as String,
        notBefore: DateTime.parse(json['notBefore'] as String).toUtc(),
        notAfter: DateTime.parse(json['notAfter'] as String).toUtc(),
        sha256Fingerprint: json['sha256Fingerprint'] as String,
        keyAlgorithm: json['keyAlgorithm'] as String,
        derBase64: json['derBase64'] as String,
        sourceMasterListDn: json['sourceMasterListDn'] as String?,
      );

  final String country;
  final String subjectDn;
  final String issuerDn;
  final String serialHex;
  final DateTime notBefore;
  final DateTime notAfter;
  final String sha256Fingerprint;
  final String keyAlgorithm;
  final String derBase64;
  final String? sourceMasterListDn;

  Uint8List get derBytes => base64Decode(derBase64);

  bool isValidAt(DateTime instant) {
    final utc = instant.toUtc();
    return !utc.isBefore(notBefore) && !utc.isAfter(notAfter);
  }

  Map<String, Object?> toJson() => {
    'country': country,
    'subjectDn': subjectDn,
    'issuerDn': issuerDn,
    'serialHex': serialHex,
    'notBefore': notBefore.toUtc().toIso8601String(),
    'notAfter': notAfter.toUtc().toIso8601String(),
    'sha256Fingerprint': sha256Fingerprint,
    'keyAlgorithm': keyAlgorithm,
    'derBase64': derBase64,
    if (sourceMasterListDn != null) 'sourceMasterListDn': sourceMasterListDn,
  };
}

/// Collection of deduplicated CSCA trust anchors for offline Passive
/// Authentication of ePassports and ICAO 9303 documents.
class CscaTrustStore {
  CscaTrustStore({
    required this.version,
    required this.generatedAt,
    required List<CscaCertificateInfo> certificates,
    this.sources = const [],
  }) : certificates = List.unmodifiable(certificates);

  factory CscaTrustStore.fromJson(Map<String, dynamic> json) => CscaTrustStore(
    version: json['version'] as String? ?? 'unknown',
    generatedAt: DateTime.parse(json['generatedAt'] as String).toUtc(),
    sources: List<String>.from(json['sources'] as List? ?? const []),
    certificates: [
      for (final item in (json['certificates'] as List? ?? const []))
        CscaCertificateInfo.fromJson(Map<String, dynamic>.from(item as Map)),
    ],
  );

  final String version;
  final DateTime generatedAt;
  final List<String> sources;
  final List<CscaCertificateInfo> certificates;

  Set<String> get countries => {
    for (final c in certificates)
      if (c.country.isNotEmpty) c.country.toUpperCase(),
  };

  List<CscaCertificateInfo> byCountry(String countryCode) {
    final upper = countryCode.trim().toUpperCase();
    return certificates
        .where((c) => c.country.toUpperCase() == upper)
        .toList(growable: false);
  }

  List<CscaCertificateInfo> get vietnamCertificates => byCountry('VN');

  bool get hasVietnamEPassportCsca => vietnamCertificates.any(
    (c) =>
        c.subjectDn.toLowerCase().contains('epassport') ||
        c.subjectDn.toLowerCase().contains('vietnam'),
  );

  List<CscaCertificateInfo> findBySubjectDn(String dn) {
    final normalized = _normalizeDn(dn);
    return certificates
        .where((c) => _normalizeDn(c.subjectDn) == normalized)
        .toList(growable: false);
  }

  Map<String, Object?> toJson() => {
    'version': version,
    'generatedAt': generatedAt.toUtc().toIso8601String(),
    'sources': sources,
    'countryCount': countries.length,
    'certificateCount': certificates.length,
    'certificates': [for (final c in certificates) c.toJson()],
  };

  static String _normalizeDn(String dn) => dn
      .split(',')
      .map((part) => part.trim().toLowerCase())
      .where((part) => part.isNotEmpty)
      .toList()
      .join(',');
}

/// Pure-Dart parser for ICAO PKD LDIF (`icaopkd-002-complete-*.ldif`) and
/// CMS SignedData Master List (`.ml`) files.
class IcaoMasterListParser {
  static const _oidSignedData = '1.2.840.113549.1.7.2';
  static const _oidMasterList = '2.23.136.1.1.2';

  static final _oidNames = <String, String>{
    '2.5.4.3': 'CN',
    '2.5.4.5': 'SERIALNUMBER',
    '2.5.4.6': 'C',
    '2.5.4.7': 'L',
    '2.5.4.8': 'ST',
    '2.5.4.10': 'O',
    '2.5.4.11': 'OU',
    '1.2.840.113549.1.9.1': 'E',
  };

  static final _keyAlgNames = <String, String>{
    '1.2.840.113549.1.1.1': 'RSA',
    '1.2.840.113549.1.1.10': 'RSA-PSS',
    '1.2.840.10045.2.1': 'ECDSA',
  };

  /// Parses an ICAO PKD LDIF string and extracts all unique CSCA certificates.
  static List<CscaCertificateInfo> parseLdif(String ldifContent) {
    final unfolded = _unfoldLdifLines(ldifContent);
    final byFingerprint = <String, CscaCertificateInfo>{};

    String? currentDn;
    for (final line in unfolded) {
      if (line.trim().isEmpty) {
        currentDn = null;
        continue;
      }
      if (line.startsWith('#')) continue;

      if (line.startsWith('dn: ')) {
        currentDn = line.substring(4).trim();
        continue;
      }
      if (line.startsWith('dn:: ')) {
        try {
          currentDn = utf8.decode(base64Decode(line.substring(5).trim()));
        } catch (_) {
          currentDn = null;
        }
        continue;
      }

      const mlPrefix = 'pkdMasterListContent;binary:: ';
      if (line.startsWith(mlPrefix)) {
        final b64 = line.substring(mlPrefix.length).trim();
        try {
          final cmsBytes = base64Decode(b64);
          final certs = parseMasterListCms(cmsBytes, sourceDn: currentDn);
          for (final cert in certs) {
            byFingerprint.putIfAbsent(cert.sha256Fingerprint, () => cert);
          }
        } catch (_) {
          // Skip malformed master list entries without aborting the whole LDIF.
        }
      }
    }

    return byFingerprint.values.toList(growable: false);
  }

  /// Parses a DER-encoded CMS SignedData Master List (`.ml` or LDIF payload).
  static List<CscaCertificateInfo> parseMasterListCms(
    Uint8List cmsBytes, {
    String? sourceDn,
  }) {
    final contentInfo = DerNode.parse(cmsBytes);
    if (contentInfo.children.length < 2) {
      throw const FormatException('Invalid CMS ContentInfo');
    }
    final contentType = contentInfo.children[0].decodeOid();
    if (contentType != _oidSignedData) {
      throw FormatException('Expected SignedData OID, got $contentType');
    }

    final signedDataWrapper = contentInfo.children[1];
    final signedData = signedDataWrapper.children.first;
    // SignedData ::= SEQUENCE { version, digestAlgorithms, encapContentInfo, ... }
    if (signedData.children.length < 3) {
      throw const FormatException('Invalid CMS SignedData');
    }
    final encapContentInfo = signedData.children[2];
    if (encapContentInfo.children.length < 2) {
      throw const FormatException('Missing encapsulated Master List content');
    }
    final eContentType = encapContentInfo.children[0].decodeOid();
    if (eContentType != _oidMasterList) {
      throw FormatException(
        'Expected CSCA MasterList OID ($_oidMasterList), got $eContentType',
      );
    }

    // [0] EXPLICIT OCTET STRING
    final eContentWrapper = encapContentInfo.children[1];
    final octetNode = eContentWrapper.children.first;
    final masterListSeq = DerNode.parse(octetNode.contentBytes);
    if (masterListSeq.children.length < 2) {
      throw const FormatException('Invalid CscaMasterList ASN.1 sequence');
    }
    final certSet = masterListSeq.children[1];
    final results = <CscaCertificateInfo>[];
    for (final certNode in certSet.children) {
      try {
        results.add(
          parseX509Certificate(certNode.encodedBytes, sourceDn: sourceDn),
        );
      } catch (_) {
        // Ignore individual unparseable certificate.
      }
    }
    return results;
  }

  /// Parses a single DER-encoded X.509 certificate.
  static CscaCertificateInfo parseX509Certificate(
    Uint8List derBytes, {
    String? sourceDn,
  }) {
    final cert = DerNode.parse(derBytes);
    if (cert.children.isEmpty) {
      throw const FormatException('Empty X.509 Certificate');
    }
    final tbs = cert.children[0];
    var idx = 0;
    // Optional [0] EXPLICIT Version
    if (tbs.children[idx].tagClass == 2 && tbs.children[idx].tagNumber == 0) {
      idx++;
    }
    final serialNode = tbs.children[idx++];
    idx++; // signature AlgorithmIdentifier
    final issuerNode = tbs.children[idx++];
    final validityNode = tbs.children[idx++];
    final subjectNode = tbs.children[idx++];
    final spkiNode = tbs.children[idx];

    final issuerMap = _parseName(issuerNode);
    final subjectMap = _parseName(subjectNode);
    final country = (subjectMap['C'] ?? issuerMap['C'] ?? '').toUpperCase();

    final notBefore = validityNode.children[0].decodeTime();
    final notAfter = validityNode.children[1].decodeTime();

    final spkiAlgOid = spkiNode.children[0].children[0].decodeOid();
    final keyAlgorithm = _keyAlgNames[spkiAlgOid] ?? spkiAlgOid;

    final digest = pc.SHA256Digest().process(derBytes);
    final fingerprint = _toHex(digest);

    return CscaCertificateInfo(
      country: country,
      subjectDn: _formatName(subjectMap),
      issuerDn: _formatName(issuerMap),
      serialHex: _toHex(serialNode.contentBytes),
      notBefore: notBefore,
      notAfter: notAfter,
      sha256Fingerprint: fingerprint,
      keyAlgorithm: keyAlgorithm,
      derBase64: base64Encode(derBytes),
      sourceMasterListDn: sourceDn,
    );
  }

  static List<String> _unfoldLdifLines(String input) {
    final rawLines = const LineSplitter().convert(input);
    final out = <String>[];
    for (final line in rawLines) {
      if (line.startsWith(' ') && out.isNotEmpty) {
        out[out.length - 1] = '${out.last}${line.substring(1)}';
      } else {
        out.add(line);
      }
    }
    return out;
  }

  static Map<String, String> _parseName(DerNode nameSeq) {
    final result = <String, String>{};
    for (final rdnSet in nameSeq.children) {
      for (final atvSeq in rdnSet.children) {
        if (atvSeq.children.length < 2) continue;
        final oid = atvSeq.children[0].decodeOid();
        final label = _oidNames[oid] ?? oid;
        final value = atvSeq.children[1].decodeString();
        result[label] = value;
      }
    }
    return result;
  }

  static String _formatName(Map<String, String> name) =>
      name.entries.map((e) => '${e.key}=${e.value}').join(', ');

  static String _toHex(Uint8List bytes) {
    final buf = StringBuffer();
    for (final b in bytes) {
      buf.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }
}

/// Minimal DER/ASN.1 TLV parser for X.509 certificates, CMS SignedData, and
/// ICAO 9303 EF.SOD / EF.DG1 structures.
class DerNode {
  DerNode({
    required this.tagClass,
    required this.isConstructed,
    required this.tagNumber,
    required this.contentBytes,
    required this.encodedBytes,
    required this.children,
  });

  final int tagClass; // 0=universal, 1=application, 2=context, 3=private
  final bool isConstructed;
  final int tagNumber;
  final Uint8List contentBytes;
  final Uint8List encodedBytes;
  final List<DerNode> children;

  static DerNode parse(Uint8List bytes) => _parseAt(bytes, 0).node;

  static ({DerNode node, int nextOffset}) _parseAt(Uint8List bytes, int offset) {
    if (offset >= bytes.length) {
      throw const FormatException('Unexpected end of DER data');
    }
    final start = offset;
    final firstByte = bytes[offset++];
    final tagClass = (firstByte >> 6) & 0x03;
    final isConstructed = (firstByte & 0x20) != 0;
    var tagNumber = firstByte & 0x1F;
    if (tagNumber == 0x1F) {
      tagNumber = 0;
      while (true) {
        if (offset >= bytes.length) {
          throw const FormatException('Truncated DER high-tag-number');
        }
        final b = bytes[offset++];
        tagNumber = (tagNumber << 7) | (b & 0x7F);
        if ((b & 0x80) == 0) break;
      }
    }

    if (offset >= bytes.length) {
      throw const FormatException('Truncated DER length');
    }
    final lenByte = bytes[offset++];
    int length;
    if ((lenByte & 0x80) == 0) {
      length = lenByte;
    } else {
      final numBytes = lenByte & 0x7F;
      if (numBytes == 0 || numBytes > 4 || offset + numBytes > bytes.length) {
        throw const FormatException('Unsupported or truncated DER length');
      }
      length = 0;
      for (var i = 0; i < numBytes; i++) {
        length = (length << 8) | bytes[offset++];
      }
    }

    if (offset + length > bytes.length) {
      throw const FormatException('DER content exceeds buffer');
    }
    final contentBytes = Uint8List.sublistView(bytes, offset, offset + length);
    final end = offset + length;
    final encodedBytes = Uint8List.sublistView(bytes, start, end);

    final children = <DerNode>[];
    if (isConstructed) {
      var childOffset = 0;
      while (childOffset < contentBytes.length) {
        final parsed = _parseAt(contentBytes, childOffset);
        children.add(parsed.node);
        childOffset = parsed.nextOffset;
      }
    }

    return (
      node: DerNode(
        tagClass: tagClass,
        isConstructed: isConstructed,
        tagNumber: tagNumber,
        contentBytes: contentBytes,
        encodedBytes: encodedBytes,
        children: children,
      ),
      nextOffset: end,
    );
  }

  String decodeOid() {
    if (contentBytes.isEmpty) return '';
    final first = contentBytes[0];
    final parts = <int>[first ~/ 40, first % 40];
    var value = 0;
    for (var i = 1; i < contentBytes.length; i++) {
      final b = contentBytes[i];
      value = (value << 7) | (b & 0x7F);
      if ((b & 0x80) == 0) {
        parts.add(value);
        value = 0;
      }
    }
    return parts.join('.');
  }

  String decodeString() {
    try {
      return utf8.decode(contentBytes);
    } catch (_) {
      return latin1.decode(contentBytes);
    }
  }

  DateTime decodeTime() {
    final raw = ascii.decode(contentBytes);
    // UTCTime: YYMMDDHHMMSSZ, GeneralizedTime: YYYYMMDDHHMMSSZ
    if (tagNumber == 23 && raw.length >= 12) {
      final yy = int.parse(raw.substring(0, 2));
      final year = yy >= 50 ? 1900 + yy : 2000 + yy;
      return DateTime.utc(
        year,
        int.parse(raw.substring(2, 4)),
        int.parse(raw.substring(4, 6)),
        int.parse(raw.substring(6, 8)),
        int.parse(raw.substring(8, 10)),
        int.parse(raw.substring(10, 12)),
      );
    }
    if (raw.length >= 14) {
      return DateTime.utc(
        int.parse(raw.substring(0, 4)),
        int.parse(raw.substring(4, 6)),
        int.parse(raw.substring(6, 8)),
        int.parse(raw.substring(8, 10)),
        int.parse(raw.substring(10, 12)),
        int.parse(raw.substring(12, 14)),
      );
    }
    throw FormatException('Unsupported ASN.1 time: $raw');
  }
}
