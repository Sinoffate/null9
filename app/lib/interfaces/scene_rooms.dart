import 'package:flutter/widgets.dart';

import '../api/models.dart';
import '../recording/recording_parts.dart';
import 'interface_host.dart';
import 'scene_people.dart';

/// What the one button of a voice channel does. [InterfaceHost.join] is behind [canJoin]
/// alone.
enum RoomDoor {
  joining,
  inside,
  canJoin,

  /// Looks at the usual page of the channel, which says why nobody can join now.
  shut;

  static RoomDoor of(InterfaceHost host, Channel room) {
    final session = host.session;
    if (session.isJoining(room)) return joining;
    if (room.id == session.callChannel?.id) return inside;
    return session.canJoin(room) ? canJoin : shut;
  }

  VoidCallback? actionOn(InterfaceHost host, Channel room) => switch (this) {
    joining => null,
    inside || shut => () => host.open(room),
    canJoin => () => host.join(room),
  };

  /// For a screen reader.
  String spoken(Channel room) => switch (this) {
    joining => 'Joining ${room.name}',
    inside => 'You are in ${room.name}. Open the call',
    canJoin => 'Join ${room.name}',
    shut => 'Look at ${room.name}, without joining',
  };
}

/// How many are in the call in [room].
String countInWords(InterfaceHost host, Channel room) {
  final count = host.session.callersIn(room.id).length;
  if (count < 2 && room.id == host.session.callChannel?.id) return 'Only you';
  return switch (count) {
    0 => 'Empty',
    1 => '1 person',
    _ => '$count people',
  };
}

/// Who records the call in [room], which people must know before they join. Null if nobody
/// does.
String? recordersInWords(
  InterfaceHost host,
  Channel room,
  List<SceneCaller> callers,
) {
  final names = [
    for (final caller in callers)
      if (caller.isRecording) caller.isMe ? 'You' : caller.nameInWords,
  ];
  if (names.isEmpty) return null;
  final are = names.length == 1 && names.first != 'You' ? 'is' : 'are';
  final isMine = room.id == host.session.callChannel?.id;
  return '${namesInWords(names)} $are recording this call.'
      '${isMine ? '' : ' You join muted.'}';
}
