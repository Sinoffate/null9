import '../../api/models.dart';

/// The channels of one [kind] that this person sees, in the order of the normal list.
List<Channel> channelsOf(ServerDetails? server, ChannelKind kind) => [
  if (server != null)
    for (final groupId in [null, for (final group in server.groups) group.id])
      ...server.rowsOf(kind, groupId).whereType<Channel>(),
];

/// As many of [channels] as there is [room] for: the [open] one, then those with something
/// new, then the rest. They keep their order among each other.
List<Channel> mostWanted(List<Channel> channels, int room, {String? open}) {
  if (channels.length <= room) return channels;
  int rank(Channel one) => one.id == open
      ? 0
      : one.mentions > 0
      ? 1
      : one.unread > 0
      ? 2
      : 3;
  final chosen = {
    for (var wanted = 0; wanted < 4; wanted++)
      for (final one in channels)
        if (rank(one) == wanted) one.id,
  }.take(room).toSet();
  return [
    for (final one in channels)
      if (chosen.contains(one.id)) one,
  ];
}
