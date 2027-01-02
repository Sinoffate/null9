import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import 'direct_messages.dart';

/// A game key that someone won, or that this person gave away.
///
/// Its key is a secret. Show it only where the person asks for it, and never put it into a
/// notification, a list, a log or anything that goes to the server.
@immutable
class GiftedKey {
  const GiftedKey({
    required this.giveawayId,
    required this.game,
    required this.channel,
    this.key,
  });

  /// The message in the channel that gave it away.
  final String giveawayId;
  final String game;

  /// What the channel was called for the giver.
  final String channel;

  /// Null for whoever gave it away, because their devices don't keep it.
  final String? key;
}

/// How far a key is on its way to a winner.
enum GiftState {
  /// Nothing was sent.
  none,

  /// The winner has a device that this person never compared codes with. They can say that
  /// it goes there all the same.
  asks,

  /// Comparing codes is the only way, because the person had verified someone there before.
  needsCodes,

  /// It waits on this device.
  waiting,

  /// The server has it, sealed. The winner's device has not answered.
  sent,

  /// It can't go to this person. Nobody is told why.
  refused,

  /// The winner's device says that it has the key.
  arrived,
}

/// Game keys in private messages, and where those stay that were not given away yet.
/// "Giving away a key" in `docs/direct-messages.md` has the rules.
///
/// Each call throws an [ApiException] if it did not work.
abstract interface class DirectGifts {
  /// What [keep] got last, from the sealed file of this device.
  Future<String?> kept();
  Future<void> keep(String? text);

  /// Sends [gift] to [userId], who won it. [messageId] is a new id, and the same one each
  /// time that this is tried again. It goes by itself only to devices that this person
  /// verified. With [anyway], which only the person can cause, it goes to all others too that
  /// the winner has now.
  Future<GiftState> give(
    String userId, {
    required String messageId,
    required GiftedKey gift,
    bool anyway = false,
  });

  Future<GiftState> look(String userId, String messageId);

  /// Takes back one that still waits here. Answers false if it may have left already.
  Future<bool> takeBack(String userId, String messageId);

  /// The message with the key that came for a giveaway, or null if none did.
  Future<({DirectChat chat, String messageId})?> find(String giveawayId);
}
