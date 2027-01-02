import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// The most characters that a line about what broke, or a typed entry, can have.
const longestLine = 200;

DateTime _time(Object? json) => DateTime.parse(json! as String).toLocal();

/// Something that broke, with the channels where people sort it out.
@immutable
class Incident {
  const Incident({
    required this.id,
    required this.channelId,
    this.voiceChannelId,
    required this.beganAt,
    this.endedAt,
    this.inCharge,
    this.inChargeName,
    this.isNew = false,
  });

  Incident.fromJson(Json json)
    : id = json['id'] as String,
      channelId = json['channel_id'] as String,
      voiceChannelId = json['voice_channel_id'] as String?,
      beganAt = _time(json['began_at']),
      endedAt = json['ended_at'] == null ? null : _time(json['ended_at']),
      inCharge = json['in_charge'] as String?,
      inChargeName = json['in_charge_name'] as String?,
      isNew = json['is_new'] as bool? ?? false;

  final String id;

  /// The text channel, which has the timeline.
  final String channelId;

  /// Null when there is none any more, or when this person can't see it.
  final String? voiceChannelId;
  final DateTime beganAt;

  /// Null while it is broken.
  final DateTime? endedAt;

  /// Null for nobody, such as after they left the server.
  final String? inCharge;
  final String? inChargeName;

  /// Whether this person was told of it and has not looked yet.
  final bool isNew;

  bool get isOver => endedAt != null;

  /// The same once the person knows of it.
  Incident get asSeen => Incident(
    id: id,
    channelId: channelId,
    voiceChannelId: voiceChannelId,
    beganAt: beganAt,
    endedAt: endedAt,
    inCharge: inCharge,
    inChargeName: inChargeName,
  );

  @override
  bool operator ==(Object other) =>
      other is Incident &&
      other.id == id &&
      other.channelId == channelId &&
      other.voiceChannelId == voiceChannelId &&
      other.beganAt == beganAt &&
      other.endedAt == endedAt &&
      other.inCharge == inCharge &&
      other.inChargeName == inChargeName &&
      other.isNew == isNew;

  @override
  int get hashCode => Object.hash(
    id,
    channelId,
    voiceChannelId,
    beganAt,
    endedAt,
    inCharge,
    inChargeName,
    isNew,
  );
}

/// What can stand in a timeline. All but the last two come from the server.
enum EntryKind {
  opened('opened'),
  takenOver('taken_over'),
  ended('ended'),
  openedAgain('opened_again'),
  message('message'),
  words('words');

  const EntryKind(this.code);
  final String code;

  bool get isAdded => this == message || this == words;
}

/// One line of a timeline.
@immutable
class TimelineEntry {
  const TimelineEntry({
    required this.id,
    required this.kind,
    required this.at,
    this.addedBy,
    this.addedByName,
    this.personName,
    this.message,
    this.words = '',
  });

  TimelineEntry.fromJson(Json json)
    : id = json['id'] as String,
      kind = EntryKind.values
          .where((kind) => kind.code == json['kind'])
          .firstOrNull,
      at = _time(json['at']),
      addedBy = json['added_by'] as String?,
      addedByName = json['added_by_name'] as String?,
      personName = json['person_name'] as String?,
      message = switch (json['message']) {
        final Json message => Message.fromJson(message),
        _ => null,
      },
      words = json['words'] as String? ?? '';

  final String id;

  /// Null for something that this version of the app does not know.
  final EntryKind? kind;
  final DateTime at;
  final String? addedBy;
  final String? addedByName;

  /// Who was put in charge when it was opened.
  final String? personName;

  /// As it is now, so it may be deleted.
  final Message? message;

  /// As untrusted as a message. Empty once the account of whoever typed it is gone.
  final String words;
}

/// Something that broke, with what happened in order.
typedef IncidentTimeline = ({Incident incident, List<TimelineEntry> entries});

/// Marks a message as the write-up of something that is over. Its text is in the message.
@immutable
class WriteUp {
  const WriteUp({
    required this.beganAt,
    required this.endedAt,
    this.incidentId,
  });

  WriteUp.fromJson(Json json)
    : beganAt = _time(json['began_at']),
      endedAt = _time(json['ended_at']),
      incidentId = json['incident_id'] as String?;

  final DateTime beganAt;
  final DateTime endedAt;

  /// Null for someone who can't see the timeline.
  final String? incidentId;

  Duration get took => endedAt.difference(beganAt);
}

/// Something that broke and that this person should know of, as a notification says it.
@immutable
class ToldIncident {
  const ToldIncident({
    required this.id,
    required this.serverId,
    required this.serverName,
    required this.channelId,
    required this.line,
    required this.byName,
  });

  /// From the quiet connection of a phone.
  ToldIncident.fromJson(Json json)
    : id = json['incident_id'] as String,
      serverId = json['server_id'] as String,
      serverName = json['server_name'] as String,
      channelId = json['channel_id'] as String,
      line = json['line'] as String,
      byName = json['opened_by_name'] as String;

  final String id;
  final String serverId;
  final String serverName;
  final String channelId;

  /// What is wrong, as someone typed it.
  final String line;

  final String byName;
}

/// All that others may read over someone's shoulder.
String brokeOn(ToldIncident incident) =>
    'Something broke on ${incident.serverName}';

String askedBy(ToldIncident incident) => '${incident.byName} asks for help.';
