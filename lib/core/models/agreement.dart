import 'dart:convert';
import 'dart:typed_data';

import 'party_signature.dart';

enum AgreementState {
  draft,
  contentFrozen,
  partyASigned,
  partyBSigned,
  awaitingReceipt,
  paymentDisputed,
  paymentConfirmed,
  finalized,
  committedPendingAnchor,
  batched,
  bothSigned,
  changesRequested,
  declined,
  cancelRequested,
  cancelled,
  abandoned,
}

class AgreementAttachment {
  const AgreementAttachment({
    required this.id,
    required this.mime,
    required this.bytesBase64,
    required this.hash,
    this.caption = '',
  });

  factory AgreementAttachment.fromJson(Map<String, dynamic> json) =>
      AgreementAttachment(
        id: json['id'] as String,
        mime: json['mime'] as String,
        bytesBase64: json['bytes'] as String,
        hash: json['hash'] as String,
        caption: json['caption'] as String? ?? '',
      );

  final String id;
  final String mime;
  final String bytesBase64;
  final String hash;
  final String caption;

  Uint8List get bytes => base64Decode(bytesBase64);

  Map<String, Object?> toJson() => {
    'id': id,
    'mime': mime,
    'bytes': bytesBase64,
    'hash': hash,
    if (caption.isNotEmpty) 'caption': caption,
  };
}

class AgreementDraft {
  const AgreementDraft({
    required this.id,
    required this.title,
    required this.terms,
    required this.amountVnd,
    required this.createdAt,
    this.templateId = 'custom-v1',
    this.fields = const {},
    this.attachments = const [],
  });

  factory AgreementDraft.fromJson(Map<String, dynamic> json) => AgreementDraft(
    id: json['id'] as String,
    title: json['title'] as String,
    terms: json['terms'] as String,
    amountVnd: json['amountVnd'] as int,
    createdAt: DateTime.parse(json['createdAt'] as String),
    templateId: json['templateId'] as String? ?? 'custom-v1',
    fields: json['fields'] == null
        ? const {}
        : Map<String, String>.from(json['fields'] as Map),
    attachments: json['attachments'] == null
        ? const []
        : [
            for (final item in (json['attachments'] as List))
              AgreementAttachment.fromJson(
                Map<String, dynamic>.from(item as Map),
              ),
          ],
  );

  final String id;
  final String title;
  final String terms;
  final int amountVnd;
  final DateTime createdAt;
  final String templateId;
  final Map<String, String> fields;
  final List<AgreementAttachment> attachments;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'terms': terms,
    'amountVnd': amountVnd,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'templateId': templateId,
    'fields': fields,
    if (attachments.isNotEmpty)
      'attachments': [for (final a in attachments) a.toJson()],
  };
}

class PaymentReceipt {
  const PaymentReceipt({
    required this.confirmedByPartyA,
    required this.confirmedAt,
    required this.reference,
  });

  factory PaymentReceipt.fromJson(Map<String, dynamic> json) => PaymentReceipt(
    confirmedByPartyA: json['confirmedByPartyA'] as bool,
    confirmedAt: DateTime.parse(json['confirmedAt'] as String),
    reference: json['reference'] as String,
  );

  final bool confirmedByPartyA;
  final DateTime confirmedAt;
  final String reference;

  Map<String, Object?> toJson() => {
    'confirmedByPartyA': confirmedByPartyA,
    'confirmedAt': confirmedAt.toUtc().toIso8601String(),
    'reference': reference,
  };
}

class SigningSession {
  const SigningSession({
    required this.draft,
    required this.state,
    this.frozenDigest,
    this.partyA,
    this.partyB,
    this.payment,
    this.events = const [],
    this.transfer,
    this.response,
    this.pastTransfers = const [],
    this.pastResponses = const [],
  });

  factory SigningSession.fromJson(Map<String, dynamic> json) => SigningSession(
    draft: AgreementDraft.fromJson(
      Map<String, dynamic>.from(json['draft'] as Map),
    ),
    state: json['state'] == 'paymentPending'
        ? AgreementState.awaitingReceipt
        : AgreementState.values.byName(json['state'] as String),
    frozenDigest: json['frozenDigest'] as String?,
    partyA: json['partyA'] == null
        ? null
        : PartySignature.fromJson(
            Map<String, dynamic>.from(json['partyA'] as Map),
          ),
    partyB: json['partyB'] == null
        ? null
        : PartySignature.fromJson(
            Map<String, dynamic>.from(json['partyB'] as Map),
          ),
    payment: json['payment'] == null
        ? null
        : PaymentReceipt.fromJson(
            Map<String, dynamic>.from(json['payment'] as Map),
          ),
    transfer: json['transfer'] == null
        ? null
        : Map<String, dynamic>.from(json['transfer'] as Map),
    response: json['response'] == null
        ? null
        : Map<String, dynamic>.from(json['response'] as Map),
    pastTransfers: (json['pastTransfers'] as List? ?? [])
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList(),
    pastResponses: (json['pastResponses'] as List? ?? [])
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList(),
    events: (json['events'] as List? ?? [])
        .map((event) => Map<String, dynamic>.from(event as Map))
        .toList(),
  );

  final AgreementDraft draft;
  final AgreementState state;
  final String? frozenDigest;
  final PartySignature? partyA;
  final PartySignature? partyB;
  final PaymentReceipt? payment;
  final Map<String, dynamic>? transfer;
  final Map<String, dynamic>? response;
  final List<Map<String, dynamic>> pastTransfers;
  final List<Map<String, dynamic>> pastResponses;
  final List<Map<String, dynamic>> events;

  SigningSession copyWith({
    AgreementState? state,
    String? frozenDigest,
    PartySignature? partyA,
    PartySignature? partyB,
    PaymentReceipt? payment,
    List<Map<String, dynamic>>? events,
    Map<String, dynamic>? transfer,
    Map<String, dynamic>? response,
    List<Map<String, dynamic>>? pastTransfers,
    List<Map<String, dynamic>>? pastResponses,
  }) => SigningSession(
    draft: draft,
    state: state ?? this.state,
    frozenDigest: frozenDigest ?? this.frozenDigest,
    partyA: partyA ?? this.partyA,
    partyB: partyB ?? this.partyB,
    payment: payment ?? this.payment,
    events: events ?? this.events,
    transfer: transfer ?? this.transfer,
    response: response ?? this.response,
    pastTransfers: pastTransfers ?? this.pastTransfers,
    pastResponses: pastResponses ?? this.pastResponses,
  );

  Map<String, Object?> toJson() => {
    'draft': draft.toJson(),
    'state': state.name,
    'frozenDigest': frozenDigest,
    'partyA': partyA?.toJson(),
    'partyB': partyB?.toJson(),
    'payment': payment?.toJson(),
    if (events.isNotEmpty) 'events': events,
    if (transfer != null) 'transfer': transfer,
    if (response != null) 'response': response,
    if (pastTransfers.isNotEmpty) 'pastTransfers': pastTransfers,
    if (pastResponses.isNotEmpty) 'pastResponses': pastResponses,
  };
}
