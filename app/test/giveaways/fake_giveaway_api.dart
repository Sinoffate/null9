import 'package:null9/api/models.dart';
import 'package:null9/giveaways/giveaway.dart';
import 'package:null9/giveaways/giveaway_api.dart';

import '../fake_null9_api.dart';

/// Keeps what people give away as the server does, which never learns a key.
class FakeGiveawayApi implements GiveawayApi {
  FakeGiveawayApi(this._server);

  final FakeNull9Api _server;

  /// By the id of the message.
  final Map<String, Giveaway> all = {};

  /// Who wins next. The server would choose by chance.
  List<Winner> next = [];

  /// The ids of those that passed on theirs.
  final passed = <String>[];

  /// Someone gives something away.
  Message post(String by, Giveaway giveaway, {String channelId = 'netcode'}) =>
      _server.post(channelId, giveaway.game, by: by, giveaway: giveaway);

  Message set(
    String messageId, {
    GiveawayState? state,
    int? entered,
    bool? isIn,
    List<Winner>? winners,
    bool? hasKey,
    DateTime? endsAt,
  }) {
    final old = all[messageId]!;
    final won = winners ?? old.winners;
    all[messageId] = Giveaway(
      game: old.game,
      endsAt: endsAt ?? old.endsAt,
      keys: old.keys,
      byHand: old.byHand,
      state: state ?? old.state,
      entered: entered ?? old.entered,
      isIn: isIn ?? old.isIn,
      winners: won,
      left: old.keys - won.length,
      hasWon: won.any((one) => one.id == _server.account.id),
      hasKey: hasKey ?? old.hasKey,
    );
    return _server.changed(messageId);
  }

  Message draw(String messageId) {
    final old = all[messageId]!;
    final drawn = next.take(old.keys - old.winners.length).toList();
    next = next.skip(drawn.length).toList();
    return set(
      messageId,
      state: GiveawayState.drawn,
      winners: [...old.winners, ...drawn],
    );
  }

  @override
  Future<List<OwnGiveaway>> mine(String serverId) async {
    _server.check('giveaways of $serverId');
    return [
      for (final message in _server.posted.reversed)
        if (message.authorId == _server.account.id && !message.isDeleted)
          if (all[message.id] case final giveaway?)
            OwnGiveaway(
              messageId: message.id,
              channelId: message.channelId,
              nonce: message.nonce,
              giveaway: giveaway,
            ),
    ];
  }

  @override
  Future<Message> enter(String messageId, {required bool isIn}) async {
    _server.check('enter $messageId $isIn');
    final old = all[messageId]!;
    return set(
      messageId,
      isIn: isIn,
      entered: old.entered + (isIn ? 1 : 0) - (old.isIn ? 1 : 0),
    );
  }

  @override
  Future<Message> drawNow(String messageId) async {
    _server.check('draw $messageId');
    return draw(messageId);
  }

  @override
  Future<Message> end(String messageId) async {
    _server.check('end $messageId');
    return set(
      messageId,
      state: all[messageId]!.isOpen
          ? GiveawayState.calledOff
          : GiveawayState.ended,
    );
  }

  @override
  Future<Message> again(String messageId, {required int minutes}) async {
    _server.check('again $messageId $minutes');
    return set(messageId, state: GiveawayState.open);
  }

  @override
  Future<Message> drawInstead(String messageId, String userId) async {
    _server.check('draw $messageId instead of $userId');
    passed.add(userId);
    set(
      messageId,
      winners: [
        for (final one in all[messageId]!.winners)
          if (one.id != userId) one,
      ],
    );
    return draw(messageId);
  }

  @override
  Future<void> seen(String messageId, {required bool hasKey}) async =>
      _server.check('seen $messageId $hasKey');
}
