import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// What the server tells one person about a vote on a game night.
@immutable
sealed class VoteNotice {
  VoteNotice._(Json json)
    : id = json['id'] as String,
      serverId = json['server_id'] as String,
      serverName = json['server_name'] as String,
      messageId = json['message_id'] as String,
      channelId = json['channel_id'] as String,
      channelName = json['channel_name'] as String;

  /// Null for a kind that this version of the app does not know.
  static VoteNotice? read(Json json) => switch (json['kind']) {
    'won' => VoteWon._(json),
    'tie' => VoteTied._(json),
    _ => null,
  };

  /// The same one can arrive more than once.
  final String id;
  final String serverId;
  final String serverName;

  /// The message with the vote, and its text channel.
  final String messageId;
  final String channelId;
  final String channelName;

  /// Nothing is left to do from then on.
  DateTime get until;

  bool isIn(String channelId) => this.channelId == channelId;
}

/// An event came from a vote that the person took part in.
class VoteWon extends VoteNotice {
  VoteWon._(super.json)
    : eventId = json['event_id'] as String,
      game = json['game'] as String,
      startsAt = DateTime.parse(json['starts_at'] as String).toLocal(),
      voiceChannelId = json['voice_channel_id'] as String,
      voiceChannelName = json['voice_channel_name'] as String,
      super._();

  final String eventId;
  final String game;
  final DateTime startsAt;
  final String voiceChannelId;
  final String voiceChannelName;

  @override
  DateTime get until => startsAt;

  @override
  bool isIn(String channelId) =>
      super.isIn(channelId) || voiceChannelId == channelId;
}

/// The person has to decide between what has the most votes.
class VoteTied extends VoteNotice {
  VoteTied._(super.json)
    : until = DateTime.parse(json['decide_by'] as String).toLocal(),
      super._();

  @override
  final DateTime until;
}
