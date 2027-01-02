import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// The most characters that the name of a list, a cost and an objection can have.
const longestListName = 60;
const longestCost = 100;
const longestObjection = 200;

/// The most people on a list, with those who were asked.
const mostOnList = 15;

/// A day without a time, so it is the same one everywhere.
DateTime _day(Object? json) => DateTime.parse(json! as String);

/// What everyone who was asked can see of a list of shared costs.
@immutable
class CostTitle {
  const CostTitle({
    required this.id,
    required this.channelId,
    required this.name,
    required this.currency,
    required this.people,
    this.askedByName,
  });

  CostTitle.fromJson(Json json)
    : id = json['id'] as String,
      channelId = json['channel_id'] as String,
      name = json['name'] as String,
      currency = json['currency'] as String,
      askedByName = json['asked_by_name'] as String?,
      people = {
        for (final person in (json['people'] as List).cast<Json>())
          person['user_id'] as String: person['name'] as String,
      };

  final String id;
  final String channelId;

  /// As untrusted as a message. Empty if the account of whoever wrote it is deleted.
  final String name;

  /// Three capital letters, such as EUR.
  final String currency;

  /// Who said yes, by their id, the first one first.
  final Map<String, String> people;

  /// Who asked this person, if they have not answered yet.
  final String? askedByName;

  /// Whether this person is on it. Otherwise they were only asked.
  bool has(String userId) => people.containsKey(userId);
}

/// Someone on a list, or someone who was asked.
@immutable
class CostPerson {
  const CostPerson({
    required this.id,
    required this.name,
    this.hasJoined = true,
    this.balance = 0,
    this.fromPeopleWhoLeft = 0,
  });

  CostPerson.fromJson(Json json)
    : id = json['user_id'] as String,
      name = json['name'] as String,
      hasJoined = json['joined'] as bool,
      balance = json['balance'] as int,
      fromPeopleWhoLeft = json['from_people_who_left'] as int;

  final String id;
  final String name;
  final bool hasJoined;

  /// What they get from the others, or owe them if it is below 0.
  final int balance;

  /// The same with people who left, in one sum.
  final int fromPeopleWhoLeft;
}

/// Money that someone should give to someone else, so that all is even.
@immutable
class CostTransfer {
  const CostTransfer({
    required this.from,
    required this.to,
    required this.amount,
  });

  CostTransfer.fromJson(Json json)
    : from = json['from'] as String,
      to = json['to'] as String,
      amount = json['amount'] as int;

  final String from;
  final String to;
  final int amount;
}

/// Money that someone gave back.
@immutable
class CostPayment {
  const CostPayment({
    required this.id,
    required this.from,
    required this.to,
    required this.amount,
    required this.day,
    required this.isReceived,
  });

  CostPayment.fromJson(Json json)
    : id = json['id'] as String,
      from = json['from'] as String,
      to = json['to'] as String,
      amount = json['amount'] as int,
      day = _day(json['day']),
      isReceived = json['received'] as bool;

  final String id;
  final String from;
  final String to;
  final int amount;
  final DateTime day;

  /// Whether whoever got it said so. It counts only then.
  final bool isReceived;
}

/// A list of shared costs as the people on it see it.
@immutable
class CostList {
  const CostList({
    required this.id,
    required this.channelId,
    required this.name,
    required this.currency,
    required this.runBy,
    required this.people,
    this.transfers = const [],
    this.waiting = const [],
  });

  CostList.fromJson(Json json)
    : id = json['id'] as String,
      channelId = json['channel_id'] as String,
      name = json['name'] as String,
      currency = json['currency'] as String,
      runBy = json['run_by'] as String,
      people = listOf(json['people'], CostPerson.fromJson),
      transfers = listOf(json['transfers'], CostTransfer.fromJson),
      waiting = listOf(json['waiting'], CostPayment.fromJson);

  final String id;
  final String channelId;

  /// As in [CostTitle].
  final String name;
  final String currency;

  /// Who can take others off and delete the list.
  final String runBy;

  /// Those who were only asked are last.
  final List<CostPerson> people;
  final List<CostTransfer> transfers;

  /// Payments that nobody confirmed yet.
  final List<CostPayment> waiting;

  List<CostPerson> get joined => [
    for (final person in people)
      if (person.hasJoined) person,
  ];

  CostPerson? person(String userId) =>
      people.where((person) => person.id == userId).firstOrNull;
}

/// Something that someone paid for several people.
@immutable
class CostEntry {
  const CostEntry({
    required this.id,
    required this.version,
    required this.what,
    required this.amount,
    required this.paidBy,
    required this.day,
    required this.shares,
    this.writtenBy,
    this.repeatsOn,
    this.wasChanged = false,
    this.objections = const {},
  });

  CostEntry.fromJson(Json json)
    : id = json['id'] as String,
      version = json['version'] as int,
      what = json['what'] as String,
      amount = json['amount'] as int,
      paidBy = json['paid_by'] as String,
      writtenBy = json['written_by'] as String?,
      day = _day(json['day']),
      repeatsOn = switch (json['repeats_on']) {
        null => null,
        final day => _day(day),
      },
      wasChanged = json['was_changed'] as bool,
      shares = {
        for (final share in (json['shares'] as List).cast<Json>())
          share['user_id'] as String: share['amount'] as int,
      },
      objections = {
        for (final one in (json['objections'] as List).cast<Json>())
          one['user_id'] as String: one['words'] as String,
      };

  final String id;

  /// Goes up with every change. The server refuses a change to an older one.
  final int version;

  /// As untrusted as a message. Empty if the account of whoever wrote it is deleted.
  final String what;
  final int amount;
  final String paidBy;

  /// Null if they are not on the list any more.
  final String? writtenBy;
  final DateTime day;

  /// The day of the next one, if it comes every month.
  final DateTime? repeatsOn;
  final bool wasChanged;

  /// The part of each person, by their id.
  final Map<String, int> shares;

  /// The words of everyone who says that this is not right, by their id. It doesn't count
  /// while there is one. The words can be empty.
  final Map<String, String> objections;

  bool get counts => objections.isEmpty;

  /// Whether this person may change and delete it.
  bool isOf(String userId) => writtenBy == userId || paidBy == userId;

  /// Whether this person may say that it is not right.
  bool concerns(String userId) =>
      paidBy == userId || shares.containsKey(userId);

  /// Whether everyone has the same part, apart from what is left over.
  bool get isEqual =>
      mapEquals(equalParts(amount, shares.keys.toList(), paidBy), shares);

  /// The same, as someone would write it down again.
  CostDraft draft({bool? isMonthly}) => CostDraft(
    what: what,
    amount: amount,
    paidBy: paidBy,
    parts: isEqual ? {for (final id in shares.keys) id: null} : shares,
    day: day,
    isMonthly: isMonthly ?? repeatsOn != null,
  );
}

/// A cost that someone is about to write down.
@immutable
class CostDraft {
  const CostDraft({
    required this.what,
    required this.amount,
    required this.paidBy,
    required this.parts,
    required this.day,
    this.isMonthly = false,
  });

  final String what;
  final int amount;
  final String paidBy;

  /// By the id of each person who shares it. Null for everyone in equal parts.
  final Map<String, int?> parts;
  final DateTime day;
  final bool isMonthly;

  Json toJson() => {
    'what': what,
    'amount': amount,
    'paid_by': paidBy,
    'shared_by': [
      for (final MapEntry(key: id, value: part) in parts.entries)
        {'user_id': id, 'amount': ?part},
    ],
    'day': DateTime.utc(
      day.year,
      day.month,
      day.day,
    ).toIso8601String().substring(0, 10),
    'monthly': isMonthly,
  };
}

/// Splits [amount] evenly between [people], as the server does. What is left over goes to
/// whoever paid. If they have no part in it, the first people take one unit more each.
Map<String, int> equalParts(int amount, List<String> people, String paidBy) {
  if (people.isEmpty) return const {};
  final each = amount ~/ people.length;
  final left = amount % people.length;
  final hasPayer = people.contains(paidBy);
  return {
    for (final (at, id) in people.indexed)
      id:
          each +
          (hasPayer
              ? (id == paidBy ? left : 0)
              : at < left
              ? 1
              : 0),
  };
}

/// Some of the costs of a list, those of the newest day first.
typedef CostEntries = ({List<CostEntry> entries, bool hasMore});

/// Some of the payments of a list, the newest first.
typedef CostPayments = ({List<CostPayment> payments, bool hasMore});
