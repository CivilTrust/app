import 'package:flutter/material.dart';

import '../../core/formatting/display_formatters.dart';
import '../../core/models/agreement.dart';
import '../../core/models/identity_profile.dart';
import '../../core/models/party_role.dart';
import '../../ui/app_theme.dart';
import '../agreements/contract_template_service.dart';
import 'workspace_overview.dart';
import 'workspace_service.dart';

/// One vault record reduced to what list rows show (Figma "Row" component).
class RecordSummary {
  const RecordSummary({
    required this.record,
    required this.overview,
    required this.title,
    this.session,
  });

  final Map<String, dynamic> record;
  final RecordOverview overview;
  final SigningSession? session;
  final String title;

  String get localId => record['localId'] as String;
  bool get isDraft => session == null;

  PartyRole get role => PartyRole.values.byName(
    (record['role'] ?? record['creatorRole'] ?? 'partyA') as String,
  );

  /// Secondary line: contract code and this device's role.
  String get subtitle => [
    if (session != null) agreementCode(session!.draft.id),
    session == null
        ? role.label
        : '${role.label} · ${role.businessLabel(session!.draft.templateId)}',
  ].join(' · ');

  int? get amountVnd {
    final value = session?.draft.amountVnd;
    return value == null || value <= 0 ? null : value;
  }

  /// Short right-hand status, e.g. "Đến lượt bạn", "Chờ Bên B ký".
  String get statusLabel => overview.disputed
      ? 'Đang tranh chấp'
      : switch (overview.bucket) {
          RecordBucket.action => 'Đến lượt bạn',
          RecordBucket.waiting =>
            overview.headline.length <= 26
                ? overview.headline
                : 'Đang chờ bên kia',
          RecordBucket.done => 'Hoàn tất',
          RecordBucket.draft => 'Bản nháp',
        };
}

RecordSummary? summarizeRecord(
  WorkspaceService service,
  Map<String, dynamic> record,
) {
  if (record['kind'] == 'form') {
    final templateId = record['templateId']?.toString() ?? 'deposit-v1';
    final template = ContractTemplateService.templates
        .where((t) => t.id == templateId)
        .firstOrNull;
    return RecordSummary(
      record: record,
      overview: const RecordOverview(
        bucket: RecordBucket.draft,
        headline: 'Bản nháp chưa gửi — tiếp tục điền và xem lại',
      ),
      title: template?.title ?? 'Hợp đồng đặt cọc',
    );
  }
  try {
    final session = service.session(record);
    return RecordSummary(
      record: record,
      overview: overviewOf(record, session),
      session: session,
      title: session.draft.title,
    );
  } catch (_) {
    return null;
  }
}

/// Visible contract records (not profiles or submitted drafts), most urgent
/// first. `null` entries are records that could not be read.
final _listCache = Expando<_SummaryCache>('recordSummaries');

class _SummaryCache {
  _SummaryCache(this.revision, this.items);
  final int revision;
  final List<({Map<String, dynamic> record, RecordSummary? summary})> items;
}

/// Parsing every session on every rebuild made the home/list pages stall while
/// any vault write triggered a rebuild. The view is memoised per vault
/// revision, which changes on every successful save.
List<({Map<String, dynamic> record, RecordSummary? summary})> listRecords(
  WorkspaceService service,
) {
  final vault = service.vault;
  if (!vault.unlocked) return const [];
  final cached = _listCache[service];
  if (cached != null && cached.revision == vault.revision) return cached.items;
  final items = [
    for (final record in vault.records)
      if (record['submittedSession'] == null && record['kind'] != 'profile')
        (record: record, summary: summarizeRecord(service, record)),
  ];
  int rank(RecordBucket? bucket) =>
      bucket == null ? 9 : RecordBucket.values.indexOf(bucket);
  items.sort(
    (a, b) =>
        rank(a.summary?.overview.bucket)
            .compareTo(rank(b.summary?.overview.bucket)),
  );
  _listCache[service] = _SummaryCache(vault.revision, items);
  return items;
}

/// Name saved with the self-declared profile, for the home greeting.
final _nameCache = Expando<_NameCache>('givenName');

class _NameCache {
  _NameCache(this.revision, this.value);
  final int revision;
  final String? value;
}

String? savedGivenName(WorkspaceService service) {
  final vault = service.vault;
  if (!vault.unlocked) return null;
  final cached = _nameCache[service];
  if (cached != null && cached.revision == vault.revision) return cached.value;
  for (final record in vault.records) {
    if (record['kind'] != 'profile' || record['profile'] is! Map) continue;
    try {
      final profile = IdentityProfile.fromJson(
        Map<String, dynamic>.from(record['profile'] as Map),
      );
      final parts = profile.fullName.trim().split(RegExp(r'\s+'));
      if (parts.isEmpty || parts.last.isEmpty) {
        _nameCache[service] = _NameCache(vault.revision, null);
        return null;
      }
      final last = parts.last.toLowerCase();
      final name = last[0].toUpperCase() + last.substring(1);
      _nameCache[service] = _NameCache(vault.revision, name);
      return name;
    } catch (_) {
      return null;
    }
  }
  return null;
}

/// Figma list row: title + subtitle on the left, mono amount + coloured
/// status on the right, hairline divider below.
class RecordRow extends StatelessWidget {
  const RecordRow({
    required this.summary,
    required this.onTap,
    this.hasUpdate = false,
    super.key,
  });

  final RecordSummary summary;
  final VoidCallback? onTap;
  final bool hasUpdate;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final statusColor = summary.overview.disputed
        ? palette.alertText
        : switch (summary.overview.bucket) {
            RecordBucket.action => palette.alertText,
            RecordBucket.done => palette.signalText,
            _ => palette.muted,
          };
    final amount = summary.amountVnd;
    return Semantics(
      button: true,
      label: '${summary.title}, ${summary.statusLabel}',
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 64),
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: palette.line)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      summary.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        height: 1.35,
                        color: palette.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      summary.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: palette.muted,
                      ),
                    ),
                    if (hasUpdate)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          'Có cập nhật mới từ bên kia',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: palette.alertText,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (amount != null)
                    Text(
                      DisplayFormatters.vnd(amount).replaceAll(' VNĐ', '₫'),
                      style: TextStyle(
                        fontFamily: AppFonts.mono,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: palette.ink,
                      ),
                    ),
                  const SizedBox(height: 2),
                  Text(
                    summary.statusLabel,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: statusColor,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
