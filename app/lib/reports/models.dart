import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../permissions/models.dart' show LogPerson;

/// What is wrong with something that is reported.
enum ReportReason {
  spam('spam', 'Spam or scam'),
  harassment('harassment', 'Harassment or hate'),
  threats('threats', 'Threats or violence'),
  privateInformation(
    'private_information',
    'Private information about someone',
  ),
  intimateImage('intimate_image', 'Intimate image shared without consent'),
  harmToChild('harm_to_child', 'Harm to a child'),
  other('other', 'Something else');

  const ReportReason(this.name, this.title);

  /// What the server calls it.
  final String name;
  final String title;

  /// Whether only whoever runs the server reads it, and never a moderator.
  bool get isForHost => this == intimateImage || this == harmToChild;

  /// Null for one that only a newer server knows.
  static ReportReason? read(Object? name) =>
      values.where((reason) => reason.name == name).firstOrNull;
}

enum ReportKind {
  message,
  file,
  person,
  privateMessage;

  static ReportKind read(Object? name) => switch (name) {
    'file' => file,
    'person' => person,
    'private_message' => privateMessage,
    _ => message,
  };
}

/// Who reads a report about someone, unless its reason is only for the host.
enum ReportReaders { moderators, above, host }

/// How far a report is, as whoever sent it sees it.
enum ReportProgress {
  sent('Sent. Nobody has looked at it yet.'),
  taken('Someone is looking at it.'),
  done('It was looked at. Thank you.');

  const ReportProgress(this.text);
  final String text;

  static ReportProgress read(Object? name) => switch (name) {
    'taken' => taken,
    'done' => done,
    _ => sent,
  };
}

/// What to report: a message, a file or a person.
@immutable
class NewReport {
  const NewReport.message(String id)
    : messageId = id,
      fileId = null,
      userId = null,
      channelId = null,
      isPrivate = false,
      excerpt = const [];

  const NewReport.file(String id)
    : messageId = null,
      fileId = id,
      userId = null,
      channelId = null,
      isPrivate = false,
      excerpt = const [];

  /// [channelId] is for something they said in the call there.
  const NewReport.person(String id, {this.channelId})
    : messageId = null,
      fileId = null,
      userId = id,
      isPrivate = false,
      excerpt = const [];

  /// What [id] wrote in private messages. [excerpt] are those that the person chose to show.
  const NewReport.privateMessages(String id, {this.excerpt = const []})
    : messageId = null,
      fileId = null,
      userId = id,
      channelId = null,
      isPrivate = true;

  /// The server takes no more texts at once, and no more characters in all of them.
  static const mostTexts = 20;
  static const mostCharacters = 16000;

  final String? messageId;
  final String? fileId;
  final String? userId;
  final String? channelId;
  final bool isPrivate;
  final List<String> excerpt;

  Json toJson(ReportReason reason, String words) => {
    'message_id': ?messageId,
    'file_id': ?fileId,
    'user_id': ?userId,
    'channel_id': ?channelId,
    if (isPrivate) 'from_private_messages': true,
    if (excerpt.isNotEmpty) 'excerpt': excerpt,
    'reason': reason.name,
    if (words.isNotEmpty) 'words': words,
  };
}

/// A report that this person sent.
@immutable
class SentReport {
  const SentReport({
    required this.code,
    required this.kind,
    this.channelId,
    required this.createdAt,
    this.progress = ReportProgress.sent,
    this.isNew = true,
  });

  SentReport.fromJson(Json json)
    : code = json['code'] as String,
      kind = ReportKind.read(json['kind']),
      channelId = json['channel_id'] as String?,
      createdAt = DateTime.parse(json['created_at'] as String).toLocal(),
      progress = ReportProgress.read(json['state']),
      isNew = json['is_new'] as bool? ?? true;

  final String code;
  final ReportKind kind;
  final String? channelId;
  final DateTime createdAt;
  final ReportProgress progress;

  /// False when they had already reported the same thing.
  final bool isNew;
}

/// What came of a report.
enum ReportOutcome {
  acted('acted', 'Acted on it'),
  noRuleBroken('no_rule_broken', 'No rule was broken'),
  notEnough('not_enough', 'Not enough to decide');

  const ReportOutcome(this.name, this.title);
  final String name;
  final String title;

  static ReportOutcome? read(Object? name) =>
      values.where((outcome) => outcome.name == name).firstOrNull;
}

/// A report as those who handle it see it. Nothing here says who sent it.
@immutable
class Report {
  const Report({
    required this.code,
    required this.kind,
    required this.createdAt,
    this.reasons = const [],
    this.words = const [],
    this.userId,
    this.channelId,
    this.messageId,
    this.body = '',
    this.sentAt,
    this.files = const [],
    this.excerpt = const [],
    this.isThere = false,
    this.isHidden = false,
    this.takenBy,
    this.closedAt,
    this.closedBy,
    this.outcome,
    this.note = '',
  });

  Report.fromJson(Json json)
    : code = json['code'] as String,
      kind = ReportKind.read(json['kind']),
      createdAt = DateTime.parse(json['created_at'] as String).toLocal(),
      reasons = [
        for (final name in json['reasons'] as List)
          ReportReason.read(name) ?? ReportReason.other,
      ],
      words = [...(json['words'] as List).cast<String>()],
      userId = json['user_id'] as String?,
      channelId = json['channel_id'] as String?,
      messageId = json['message_id'] as String?,
      body = json['body'] as String? ?? '',
      sentAt = _timeOrNull(json['sent_at']),
      files = listOf(json['files'], SharedFile.fromJson),
      excerpt = [...(json['excerpt'] as List).cast<String>()],
      isThere = json['is_there'] as bool,
      isHidden = json['is_hidden'] as bool,
      takenBy = json['taken_by'] as String?,
      closedAt = _timeOrNull(json['closed_at']),
      closedBy = json['closed_by'] as String?,
      outcome = ReportOutcome.read(json['outcome']),
      note = json['note'] as String? ?? '';

  static DateTime? _timeOrNull(Object? time) =>
      time == null ? null : DateTime.parse(time as String).toLocal();

  final String code;
  final ReportKind kind;
  final DateTime createdAt;
  final List<ReportReason> reasons;

  /// What the people who reported it added. Untrusted, as everything they or the reported
  /// person wrote.
  final List<String> words;

  /// Whom it is about. Null once they deleted their account.
  final String? userId;
  final String? channelId;
  final String? messageId;

  /// The copy from when it was reported.
  final String body;
  final DateTime? sentAt;
  final List<SharedFile> files;

  /// Private messages, which the server can't check.
  final List<String> excerpt;

  /// Whether the message can still be read in its channel.
  final bool isThere;
  final bool isHidden;
  final String? takenBy;
  final DateTime? closedAt;
  final String? closedBy;
  final ReportOutcome? outcome;
  final String note;

  bool get isClosed => closedAt != null;

  String get title => {for (final reason in reasons) reason.title}.join(', ');
}

@immutable
class ReportPage {
  const ReportPage({
    this.reports = const [],
    this.hasMore = false,
    this.newOnes = 0,
    this.people = const {},
  });

  ReportPage.fromJson(Json json)
    : reports = listOf(json['reports'], Report.fromJson),
      hasMore = json['has_more'] as bool,
      newOnes = json['new'] as int,
      people = {
        for (final person in listOf(json['people'], LogPerson.fromJson))
          person.id: person,
      };

  final List<Report> reports;
  final bool hasMore;

  /// How many open ones nobody has taken yet, on every page together.
  final int newOnes;

  /// Everyone that the reports mention, also when they left the server.
  final Map<String, LogPerson> people;
}
