import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// How many keys one card can give away.
const mostKeys = 5;

/// What the server takes as the name of a game.
const longestGame = 100;

/// Longer ones don't fit the private message.
const longestKey = 200;

enum GiveawayState {
  open,

  /// The server drew. Keys can be left.
  drawn,

  /// Ended by the giver before the draw.
  calledOff,

  /// Ended by the giver after it.
  ended,
}

typedef Winner = ({String id, String name});

/// A game key, or a gift without one, that someone gives away in a channel. The server draws
/// who gets it, and never learns the key.
@immutable
class Giveaway {
  const Giveaway({
    required this.game,
    required this.endsAt,
    this.keys = 1,
    this.byHand = false,
    this.state = GiveawayState.open,
    this.entered = 0,
    this.isIn = false,
    this.winners = const [],
    this.left = 1,
    this.hasWon = false,
    this.hasKey = false,
  });

  Giveaway.fromJson(Json json)
    : game = json['game'] as String,
      endsAt = DateTime.parse(json['ends_at'] as String).toLocal(),
      keys = json['keys'] as int,
      byHand = json['by_hand'] as bool,
      state = switch (json['state']) {
        'open' => GiveawayState.open,
        'drawn' => GiveawayState.drawn,
        'called_off' => GiveawayState.calledOff,
        _ => GiveawayState.ended,
      },
      entered = json['entered'] as int,
      isIn = json['mine'] as bool,
      winners = [
        for (final one in (json['winners'] as List).cast<Json>())
          (id: one['user_id'] as String, name: one['name'] as String),
      ],
      left = json['left'] as int,
      hasWon = json['won'] != null,
      hasKey = switch (json['won']) {
        {'got': final bool got} => got,
        _ => false,
      };

  /// As the giver typed it, so never trusted.
  final String game;
  final DateTime endsAt;
  final int keys;

  /// Whether the giver hands it over in their own way, because there is no key.
  final bool byHand;
  final GiveawayState state;

  /// How many people are in. The server says to nobody who they are.
  final int entered;

  /// Whether this person is.
  final bool isIn;

  /// The first to be drawn comes first.
  final List<Winner> winners;

  /// Keys that nobody won.
  final int left;

  /// Whether this person won.
  final bool hasWon;

  /// Whether an app of this winner has the key.
  final bool hasKey;

  bool get isOpen => state == GiveawayState.open;
}

/// One to begin. The keys are not in it, because the server must not get them.
typedef NewGiveaway = ({int keys, bool byHand, int minutes});

/// One that this person gives away.
@immutable
class OwnGiveaway {
  const OwnGiveaway({
    required this.messageId,
    required this.channelId,
    required this.nonce,
    required this.giveaway,
  });

  OwnGiveaway.fromJson(Json json)
    : messageId = json['message_id'] as String,
      channelId = json['channel_id'] as String,
      nonce = json['nonce'] as String,
      giveaway = Giveaway.fromJson(json['giveaway'] as Json);

  final String messageId;
  final String channelId;

  /// The one of its message. The app kept the keys under it before the message was sent.
  final String nonce;
  final Giveaway giveaway;
}

/// Something that this person won, for a notification. It names neither the game nor the key.
@immutable
class WonNotice {
  const WonNotice({
    required this.messageId,
    required this.channelId,
    required this.channelName,
    required this.serverName,
  });

  /// From the quiet connection of a phone.
  WonNotice.fromJson(Json json)
    : messageId = json['message_id'] as String,
      channelId = json['channel_id'] as String,
      channelName = json['channel_name'] as String,
      serverName = json['server_name'] as String;

  final String messageId;
  final String channelId;
  final String channelName;
  final String serverName;
}
