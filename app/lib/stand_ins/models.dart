import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// Someone who owns a server, owned it, or stands in for its owner.
typedef StandInPerson = ({String id, String username, String displayName});

StandInPerson _person(Object? json) => switch (json) {
  final Json json => (
    id: json['id'] as String,
    username: json['username'] as String,
    displayName: json['display_name'] as String,
  ),
  _ => throw const FormatException('Nobody'),
};

/// Who owned a server before, for everyone there to read.
@immutable
class OwnerChange {
  const OwnerChange({
    required this.oldOwner,
    required this.newOwner,
    this.byHost = false,
  });

  OwnerChange.fromJson(Json json)
    : oldOwner = _person(json['old_owner']),
      newOwner = _person(json['new_owner']),
      byHost = json['by_host'] as bool;

  final StandInPerson oldOwner;
  final StandInPerson newOwner;

  /// Whether whoever runs the machine did it there. Then there is no way back.
  final bool byHost;
}

/// What this person is in a [StandIn].
enum StandInPart {
  owner('owner'),

  /// Also while they have not answered yet.
  standIn('stand_in'),
  administrator('administrator');

  const StandInPart(this._name);

  final String _name;
}

enum StandInPhase {
  /// They have not said yes yet.
  asked,
  waiting,

  /// The last days before the server gets another owner.
  stepping,
}

/// How the last try to step in ended.
enum StandInEnd {
  ownerIsBack('owner_is_back'),
  calledOff('called_off'),

  /// After a restored backup, or on another machine.
  startedAnew('started_anew');

  const StandInEnd(this._name);

  final String _name;
}

/// Who gets a server if its owner is away for a long time.
@immutable
class StandIn {
  const StandIn({
    required this.serverId,
    required this.serverName,
    required this.owner,
    required this.person,
    required this.part,
    required this.phase,
    this.days,
    this.daysLeft,
    this.canStepIn = false,
    this.ended,
    this.isNews = false,
    this.asksAgain = false,
  });

  StandIn.fromJson(Json json)
    : serverId = json['server_id'] as String,
      serverName = json['server_name'] as String,
      owner = _person(json['owner']),
      person = _person(json['stand_in']),
      part = StandInPart.values.firstWhere(
        (part) => part._name == json['part'],
        orElse: () => throw const FormatException('Another part'),
      ),
      phase = StandInPhase.values.byName(json['phase'] as String),
      days = json['days'] as int?,
      daysLeft = json['days_left'] as int?,
      canStepIn = json['can_step_in'] as bool? ?? false,
      ended = StandInEnd.values
          .where((end) => end._name == json['ended'])
          .firstOrNull,
      isNews = json['is_news'] as bool,
      asksAgain = json['ask_again'] as bool? ?? false;

  final String serverId;
  final String serverName;
  final StandInPerson owner;

  /// The stand-in, or whoever was asked.
  final StandInPerson person;

  final StandInPart part;
  final StandInPhase phase;

  /// How long the owner has to be away. Only the owner reads it.
  final int? days;

  /// Until the question ends, or the server gets another owner. Null while it waits.
  final int? daysLeft;

  /// Only the stand-in reads it.
  final bool canStepIn;
  final StandInEnd? ended;

  /// Whether this person has not read [ended] yet.
  final bool isNews;

  /// Whether to ask the owner if this is still right.
  final bool asksAgain;
}

/// A server that its old owner can take back.
@immutable
class WayBack {
  const WayBack({
    required this.serverId,
    required this.serverName,
    required this.oldOwner,
    required this.newOwner,
    required this.daysLeft,
    this.isNews = false,
  });

  WayBack.fromJson(Json json)
    : serverId = json['server_id'] as String,
      serverName = json['server_name'] as String,
      oldOwner = _person(json['old_owner']),
      newOwner = _person(json['new_owner']),
      daysLeft = json['days_left'] as int,
      isNews = json['is_news'] as bool;

  final String serverId;
  final String serverName;
  final StandInPerson oldOwner;
  final StandInPerson newOwner;
  final int daysLeft;
  final bool isNews;
}

/// Everything about stand-ins that concerns this person, on all their servers.
@immutable
class StandInList {
  const StandInList({this.standIns = const [], this.waysBack = const []});

  StandInList.fromJson(Json json)
    : standIns = listOf(json['stand_ins'], StandIn.fromJson),
      waysBack = listOf(json['ways_back'], WayBack.fromJson);

  final List<StandIn> standIns;
  final List<WayBack> waysBack;
}

/// A device that is signed in to this person's account.
@immutable
class SignedInDevice {
  const SignedInDevice({
    required this.id,
    required this.name,
    this.isThis = false,
    this.saysHere = true,
  });

  SignedInDevice.fromJson(Json json)
    : id = json['id'] as String,
      name = json['device_name'] as String,
      isThis = json['current'] == true,
      // An older server doesn't know.
      saysHere = json['says_here'] as bool? ?? true;

  final String id;
  final String name;
  final bool isThis;

  /// Whether its app ever said that someone uses it.
  final bool saysHere;
}
