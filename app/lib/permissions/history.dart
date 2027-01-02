import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../reports/models.dart';
import 'models.dart';

/// Which events of someone's history to ask for.
enum HistoryKind {
  everything(null),

  /// Timeouts, removals and bans.
  actions('actions'),
  reports('reports');

  const HistoryKind(this.name);

  /// What the server calls it. Null for all of them.
  final String? name;
}

/// Something that moderators did about someone, or a report about them.
@immutable
class HistoryEvent {
  const HistoryEvent({
    required this.id,
    required this.kind,
    required this.createdAt,
    this.actorId,
    this.reason = '',
    this.minutes,
    this.until,
    this.report,
  });

  HistoryEvent.fromJson(Json json)
    : id = json['id'] as String,
      kind = json['kind'] as String,
      createdAt = _time(json['created_at'])!,
      actorId = json['actor_id'] as String?,
      reason = json['reason'] as String? ?? '',
      minutes = json['minutes'] as int?,
      until = _time(json['until']),
      report = switch (json['report']) {
        final Json report => HistoryReport.fromJson(report),
        _ => null,
      };

  static DateTime? _time(Object? time) =>
      time == null ? null : DateTime.parse(time as String).toLocal();

  final String id;

  /// As the server calls it. A newer one may have more kinds than this app knows.
  final String kind;
  final DateTime createdAt;

  /// Null for a report, and for someone who has deleted their account.
  final String? actorId;
  final String reason;
  final int? minutes;
  final DateTime? until;
  final HistoryReport? report;
}

/// Which report it is, and never what it says or who sent it.
@immutable
class HistoryReport {
  const HistoryReport({
    required this.code,
    required this.kind,
    this.reasons = const [],
    this.channelId,
    this.takenBy,
    this.outcome,
  });

  HistoryReport.fromJson(Json json)
    : code = json['code'] as String,
      kind = ReportKind.read(json['kind']),
      reasons = [
        for (final name in json['reasons'] as List)
          ReportReason.read(name) ?? ReportReason.other,
      ],
      channelId = json['channel_id'] as String?,
      takenBy = json['taken_by'] as String?,
      outcome = ReportOutcome.read(json['outcome']);

  final String code;
  final ReportKind kind;
  final List<ReportReason> reasons;
  final String? channelId;
  final String? takenBy;

  /// Null while it is open.
  final ReportOutcome? outcome;
}

/// What the server knows about someone who is a member now.
@immutable
class HistoryMember {
  const HistoryMember({
    required this.joinedAt,
    this.roleIds = const {},
    this.invitedBy,
  });

  HistoryMember.fromJson(Json json)
    : joinedAt = DateTime.parse(json['joined_at'] as String).toLocal(),
      roleIds = {...(json['role_ids'] as List).cast<String>()},
      invitedBy = json['invited_by'] as String?;

  final DateTime joinedAt;
  final Set<String> roleIds;

  /// Who made the invite that they used. Null if the reader may not know, or it was too long ago.
  final String? invitedBy;
}

@immutable
class HistoryPage {
  const HistoryPage({
    this.member,
    this.events = const [],
    this.hasMore = false,
    this.people = const {},
  });

  HistoryPage.fromJson(Json json)
    : member = switch (json['member']) {
        final Json member => HistoryMember.fromJson(member),
        _ => null,
      },
      events = listOf(json['events'], HistoryEvent.fromJson),
      hasMore = json['has_more'] as bool,
      people = {
        for (final person in listOf(json['people'], LogPerson.fromJson))
          person.id: person,
      };

  /// Null for someone who is not on the server now.
  final HistoryMember? member;

  /// The newest first.
  final List<HistoryEvent> events;
  final bool hasMore;

  /// Everyone that the events mention, also when they left the server.
  final Map<String, LogPerson> people;
}
