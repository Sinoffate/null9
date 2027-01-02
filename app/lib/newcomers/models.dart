import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// Lets someone in who waits for a moderator, or refuses them.
const letInMembers = 'let_in_members';

/// The most characters of each text that the server takes.
const mostInRules = 4000;
const mostInQuestion = 200;
const mostInAnswer = 300;

/// For how long someone who was refused can't ask again, and a request waits for an answer.
const daysAfterRefusal = 7;
const daysToWait = 14;

/// How far someone is on their way into a server.
enum JoinStep {
  /// They are a member.
  isIn('in'),
  rules('rules'),
  ask('ask'),
  waiting('waiting'),
  refused('refused');

  const JoinStep(this.id);
  final String id;

  /// A server from before this lets everyone in at once.
  static JoinStep read(Object? id) =>
      id == null ? isIn : values.firstWhere((step) => step.id == id);
}

/// What using an invite led to.
typedef UsedInvite = ({String serverId, JoinStep step});

DateTime? _timeIn(Object? text) =>
    text is String ? DateTime.parse(text).toLocal() : null;

/// A server that this person is on their way into.
@immutable
class Joining {
  const Joining({
    required this.serverId,
    required this.serverName,
    required this.step,
    this.rulesId = '',
    this.rules = '',
    this.question = '',
    this.until,
  });

  Joining.fromJson(Json json)
    : serverId = json['server_id'] as String,
      serverName = json['server_name'] as String,
      step = JoinStep.read(json['step']),
      rulesId = (json['rules'] as Json?)?['id'] as String? ?? '',
      rules = (json['rules'] as Json?)?['text'] as String? ?? '',
      question = json['question'] as String? ?? '',
      until = _timeIn(json['until']);

  final String serverId;
  final String serverName;
  final JoinStep step;

  /// Which words these are. Accepting others than the newest does not count.
  final String rulesId;

  /// Empty unless it is their turn, like [question].
  final String rules;
  final String question;

  /// When a request is deleted, or when someone who was refused can ask again.
  final DateTime? until;
}

/// Someone who asked to be let in.
@immutable
class WaitingPerson {
  const WaitingPerson({
    required this.id,
    required this.name,
    required this.username,
    required this.askedAt,
    this.picture,
    this.question = '',
    this.answer = '',
    this.roleId,
    this.invitedBy,
  });

  WaitingPerson.fromJson(Json json)
    : id = json['user_id'] as String,
      name = json['display_name'] as String,
      username = json['username'] as String,
      picture = json['picture'] as String?,
      askedAt = _timeIn(json['asked_at'])!,
      question = json['question'] as String? ?? '',
      answer = json['answer'] as String? ?? '',
      roleId = json['role_id'] as String?,
      invitedBy = json['invited_by'] as String?;

  final String id;
  final String name;
  final String username;
  final String? picture;
  final DateTime askedAt;

  /// As it was when they answered.
  final String question;
  final String answer;

  /// The role that their invite gives them.
  final String? roleId;

  /// Null also for someone who may not see the invite.
  final String? invitedBy;
}

/// Those who wait, the longest first. The server names 100 of them at most.
@immutable
class WaitingPeople {
  const WaitingPeople({this.count = 0, this.people = const []});

  WaitingPeople.fromJson(Json json)
    : count = json['count'] as int,
      people = listOf(json['people'], WaitingPerson.fromJson);

  final int count;
  final List<WaitingPerson> people;
}

/// What a server asks of people who join, with the words of it.
@immutable
class NewcomerChecks {
  const NewcomerChecks({
    this.hasRules = false,
    this.rules = '',
    this.needsApproval = false,
    this.question = '',
    this.waitMinutes,
    this.waiting,
  });

  NewcomerChecks.fromJson(Json json)
    : hasRules = json['has_rules'] as bool,
      rules = json['rules'] as String? ?? '',
      needsApproval = json['needs_approval'] as bool,
      question = json['question'] as String? ?? '',
      waitMinutes = json['wait_minutes'] as int?,
      waiting = json['waiting'] as int?;

  /// The words can be there as a draft while a check is off.
  final bool hasRules;
  final String rules;
  final bool needsApproval;
  final String question;

  /// For how long new members only read. Null if they can write at once.
  final int? waitMinutes;

  /// How many wait for a moderator now. Null for someone who can't let them in.
  final int? waiting;

  Json toJson() => {
    'has_rules': hasRules,
    'rules': rules,
    'needs_approval': needsApproval,
    'question': question,
    'wait_minutes': waitMinutes,
  };

  /// Whether the two ask the same of people.
  bool asksAs(NewcomerChecks other) => mapEquals(toJson(), other.toJson());
}
