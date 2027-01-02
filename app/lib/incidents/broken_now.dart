import '../api/models.dart';

/// The heading of what is broken now, above the other channels.
const brokenHeading = 'Broken now';

/// Something that is broken now, with the channels for it. [voice] is null when someone
/// deleted it, or when the person can't see it.
typedef BrokenNow = ({Channel text, Channel? voice});

/// What is broken now on [server], the oldest first.
List<BrokenNow> brokenOn(ServerDetails server) => [
  for (final channel in server.channels)
    if (channel.incident case final incident? when !incident.isOver)
      (
        text: channel,
        voice: server.channels
            .where((one) => one.id == incident.voiceChannelId)
            .firstOrNull,
      ),
]..sort((a, b) => a.text.incident!.beganAt.compareTo(b.text.incident!.beganAt));
