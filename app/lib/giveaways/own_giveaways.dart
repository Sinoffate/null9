import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../api/live_updates.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../direct/direct_gifts.dart';
import '../direct/direct_messages.dart';
import '../direct/direct_parts.dart';
import '../direct/line_sync.dart' show isRefusal;
import '../random_id.dart';
import '../state/session.dart';
import '../state/timeline.dart';
import 'giveaway.dart';

/// A key that this device keeps until its winner has it.
class KeptKey {
  KeptKey(String this.key);

  KeptKey._read(Json json)
    : key = json['key'] as String?,
      winner = switch (json['winner']) {
        [final String id, final String name] => (id: id, name: name),
        _ => null,
      },
      _messageId = json['message_id'] as String? ?? randomId(),
      isByHand = json['by_hand'] as bool? ?? false,
      isTold = json['told'] as bool? ?? false,
      _wasSent = json['sent'] as bool? ?? false {
    if (key == null) state = GiftState.arrived;
  }

  /// Null once the winner's device said that it has it.
  String? key;

  /// Who gets it. Null before the draw, and for a key that is left.
  Winner? winner;

  /// The id of the private message, which stays the same each time that it is tried again.
  String _messageId = randomId();

  /// Whether the giver chose to hand it over in their own way.
  bool isByHand = false;

  /// Whether the giver saw that it arrived.
  bool isTold = false;

  /// Whether the message left this device.
  bool _wasSent = false;

  /// How far it is. Not kept, because the private messages know it.
  GiftState state = GiftState.none;

  /// Whether the giver wants to decide later. Until the app starts again.
  bool isPutOff = false;

  /// Whether only the giver can go on.
  bool get asks =>
      key != null &&
      !isByHand &&
      (state == GiftState.asks || state == GiftState.needsCodes);

  bool get failed => key != null && !isByHand && state == GiftState.refused;

  void _release() {
    winner = null;
    _messageId = randomId();
    isByHand = false;
    isPutOff = false;
    _wasSent = false;
    state = GiftState.none;
  }

  Json _write() => {
    'key': key,
    if (winner case final winner?) 'winner': [winner.id, winner.name],
    'message_id': _messageId,
    'by_hand': isByHand,
    'told': isTold,
    'sent': _wasSent,
  };
}

/// What this person gives away from this device, with its keys.
class KeptGiveaway {
  KeptGiveaway._({
    required this._nonce,
    required this.serverId,
    required this.channelName,
    required this.game,
    required this.keys,
  });

  KeptGiveaway._read(Json json)
    : _nonce = json['nonce'] as String,
      serverId = json['server_id'] as String,
      channelName = json['channel'] as String,
      game = json['game'] as String,
      messageId = json['message_id'] as String?,
      keys = listOf(json['keys'], KeptKey._read);

  /// The one of the message, which the app knows before the server has it.
  final String _nonce;
  final String serverId;
  final String channelName;
  final String game;

  /// Null until the server has the card.
  String? messageId;
  final List<KeptKey> keys;

  /// What the server said last.
  Giveaway? giveaway;

  /// Whether the card is gone, so that nobody can win any more.
  bool isGone = false;

  /// Those that nobody won.
  List<KeptKey> get left => [
    for (final one in keys)
      if (one.key != null && one.winner == null) one,
  ];

  bool get hasKeys => keys.any((one) => one.key != null);

  /// Whether nothing happens with [left] by itself any more.
  bool get isOver =>
      isGone ||
      giveaway?.state == GiveawayState.calledOff ||
      giveaway?.state == GiveawayState.ended;

  Json _write() => {
    'nonce': _nonce,
    'server_id': serverId,
    'channel': channelName,
    'game': game,
    'message_id': ?messageId,
    'keys': [for (final key in keys) key._write()],
  };
}

/// Keeps the keys that this person gives away on this device, and sends each one to whoever
/// the server drew. The server gets none of them.
///
/// "Giving away a key" in `docs/direct-messages.md` has the rules. What changes tells the
/// listeners.
class OwnGiveaways extends ChangeNotifier {
  OwnGiveaways(this._session) {
    _listening = [
      _session.giveawayNews.listen((news) {
        if (news is LiveGiveawaysChanged) unawaited(refresh());
      }),
    ];
    _session.liveStatus.addListener(_onStatus);
  }

  final Session _session;
  late final List<StreamSubscription<void>> _listening;
  DirectMessages? _direct;
  List<KeptGiveaway> _all = [];

  /// Whether [_all] is what the sealed file has.
  bool _isRead = false;
  bool _isDisposed = false;
  bool _wasConnected = false;

  /// Cards that are being sent, which the server may not have yet.
  final Set<String> _posting = {};

  /// The oldest first.
  List<KeptGiveaway> get all => List.unmodifiable(_all);

  KeptGiveaway? of(String messageId) =>
      _all.where((one) => one.messageId == messageId).firstOrNull;

  /// Runs one change after another, so that no two write the same file.
  Future<void> _last = Future.value();

  Future<T> _inTurn<T>(Future<T> Function() work) {
    final result = _last.then((_) => work());
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// Changes with everything here, for what keeps something made from it.
  int get version => _version;
  int _version = 0;

  void _tell() {
    _version++;
    if (!_isDisposed) notifyListeners();
  }

  void _onStatus() {
    final isConnected = _session.liveStatus.value.isConnected;
    final wasConnected = _wasConnected;
    _wasConnected = isConnected;
    if (isConnected && !wasConnected) unawaited(refresh());
  }

  DirectGifts? get _gifts => _session.readyDirect?.gifts;

  /// Follows the private messages that the app has now.
  void _follow() {
    final direct = _isDisposed || !_session.triesLater ? null : _session.direct;
    if (direct == _direct) return;
    _direct?.removeListener(_onDirect);
    _direct = direct;
    _all = [];
    _isRead = false;
    direct?.addListener(_onDirect);
  }

  bool _looks = false;
  bool _looksAgain = false;

  /// Something changed in the private messages, perhaps an answer of a winner.
  void _onDirect() {
    if (_looks) {
      _looksAgain = true;
      return;
    }
    if (_gifts == null) return;
    if (!_isRead) {
      _looks = true;
      unawaited(refresh().whenComplete(_looked));
    } else if (_all.any((one) => one.keys.any(_isOnItsWay))) {
      _looks = true;
      unawaited(_inTurn(_lookAtAll).whenComplete(_looked));
    }
  }

  void _looked() {
    _looks = false;
    if (!_looksAgain || _isDisposed) return;
    _looksAgain = false;
    _onDirect();
  }

  static bool _isOnItsWay(KeptKey one) =>
      one.key != null && one.winner != null && !one.isByHand;

  Future<bool> _read() async {
    _follow();
    final gifts = _gifts;
    if (gifts == null) return false;
    if (_isRead) return true;
    final text = await gifts.kept();
    if (_isDisposed) return false;
    _all = text == null
        ? []
        : [
            for (final one in (jsonDecode(text) as List).cast<Json>())
              KeptGiveaway._read(one),
          ];
    _isRead = true;
    return true;
  }

  Future<void> _save() async {
    final gifts = _gifts;
    if (gifts == null) throw ApiException.offline;
    await gifts.keep(
      _all.isEmpty ? null : jsonEncode([for (final one in _all) one._write()]),
    );
    _tell();
  }

  /// Asks the server who won, and sends what has to go.
  Future<void> refresh() => _inTurn(() async {
    try {
      if (!await _read() || _all.isEmpty) return;
      for (final serverId in {for (final one in _all) one.serverId}) {
        try {
          _take(serverId, await _session.api.giveaways.mine(serverId));
        } on ApiException catch (error) {
          if (!isRefusal(error)) rethrow;
          // The person left that server. The keys are still theirs.
          _take(serverId, const []);
        }
        if (_isDisposed) return;
      }
      await _save();
      for (final one in [..._all]) {
        await _deliver(one);
      }
    } on ApiException {
      // The next connection looks again.
    }
  });

  void _take(String serverId, List<OwnGiveaway> there) {
    final gone = <KeptGiveaway>[];
    for (final one in _all.where((one) => one.serverId == serverId)) {
      final found = there
          .where((other) => other.nonce == one._nonce)
          .firstOrNull;
      if (found != null) {
        one
          ..messageId = found.messageId
          ..giveaway = found.giveaway
          ..isGone = false;
      } else if (one.messageId != null) {
        one.isGone = true;
        // There is nothing left to say about it.
        if (!one.hasKeys) gone.add(one);
      } else if (!_posting.contains(one._nonce)) {
        // The server never got the card, and the person was told.
        gone.add(one);
      }
    }
    _all.removeWhere(gone.contains);
  }

  /// Gives a key to each winner, and sends those that are not with them.
  Future<void> _deliver(KeptGiveaway one) async {
    final winners = one.giveaway?.winners ?? const <Winner>[];
    var isNew = false;
    // Someone else was drawn, and the answer got lost on its way here.
    for (final key in one.keys.where(_isOnItsWay)) {
      if (key._wasSent || _hasWon(one, key)) continue;
      if (await _gifts?.takeBack(key.winner!.id, key._messageId) ?? false) {
        key._release();
        isNew = true;
      }
    }
    for (final winner in winners) {
      if (one.keys.any((key) => key.winner?.id == winner.id)) continue;
      final free = one.left.firstOrNull;
      if (free == null) break;
      free
        .._release()
        ..winner = winner;
      isNew = true;
    }
    // Before anything leaves, or a crash would give the same winner another key.
    if (isNew) await _save();
    for (final key in one.keys.where(_isOnItsWay).toList()) {
      await _send(one, key);
    }
  }

  static bool _hasWon(KeptGiveaway one, KeptKey key) =>
      one.giveaway?.winners.any((winner) => winner.id == key.winner?.id) ??
      false;

  Future<void> _send(
    KeptGiveaway one,
    KeptKey key, {
    bool anyway = false,
  }) async {
    final gifts = _gifts;
    if (gifts == null) throw ApiException.offline;
    final winner = key.winner!.id;
    try {
      _note(
        key,
        key._wasSent
            ? await gifts.look(winner, key._messageId)
            : await gifts.give(
                winner,
                messageId: key._messageId,
                gift: GiftedKey(
                  giveawayId: one.messageId!,
                  game: one.game,
                  channel: one.channelName,
                  key: key.key,
                ),
                anyway: anyway,
              ),
      );
    } on ApiException {
      // It may wait there now.
      if (!key._wasSent) _note(key, await gifts.look(winner, key._messageId));
      rethrow;
    } finally {
      await _save();
    }
  }

  static void _note(KeptKey key, GiftState state) {
    switch (state) {
      case GiftState.arrived:
        // Only now, because until then it could still be lost.
        key
          ..key = null
          ..isTold = false
          ..isPutOff = false
          ..state = state;
      case GiftState.sent:
        key
          .._wasSent = true
          ..state = state;
      case GiftState.none when key._wasSent:
        // The giver deleted the conversation on this device.
        key.state = GiftState.sent;
      case _:
        key.state = state;
    }
  }

  /// Looks how far everything is, without asking the server.
  Future<void> _lookAtAll() async {
    try {
      for (final one in _all) {
        for (final key in one.keys.where(_isOnItsWay).toList()) {
          final gifts = _gifts;
          if (gifts == null) return;
          final winner = key.winner!.id;
          final before = (key.key, key.state, key._wasSent);
          if (key.asks && _isVerified(winner)) {
            // The person compared codes just now.
            await _send(one, key);
            continue;
          }
          final state = await gifts.look(winner, key._messageId);
          // What was never given stays as it is.
          if (state == GiftState.none && !key._wasSent) continue;
          _note(key, state);
          if (before != (key.key, key.state, key._wasSent)) await _save();
        }
      }
    } on ApiException {
      // The next change or connection looks again.
    }
  }

  bool _isVerified(String userId) {
    final chat = _chatWith(userId);
    final devices = chat?.devices.where((one) => one.userId == userId);
    return devices != null &&
        devices.isNotEmpty &&
        devices.every((one) => one.trust == DirectTrust.verified);
  }

  DirectChat? _chatWith(String userId) => _session.readyDirect?.chats
      .where((chat) => !chat.isGroup && chat.others.firstOrNull?.id == userId)
      .firstOrNull;

  /// What the server knows already about things that this person won.
  final Map<String, bool> _seen = {};

  /// This person saw that they won, and with [hasKey] the key is on this device.
  void saw(String messageId, {required bool hasKey}) {
    final known = _seen[messageId];
    if (known == hasKey || known == true) return;
    _seen[messageId] = hasKey;
    unawaited(() async {
      try {
        await _session.api.giveaways.seen(messageId, hasKey: hasKey);
      } on ApiException {
        // The next look says it again.
        _seen.remove(messageId);
      }
    }());
  }

  // What the person does.

  /// Sends the card that [timeline] has a draft of. Its keys go into the sealed file first.
  /// Throws an [ApiException] if that fails, and then keeps the draft.
  Future<void> begin(Timeline timeline) async {
    final draft = timeline.draftGiveaway;
    final nonce = draft.nonce;
    final channel = _session.loadedChannel(timeline.channelId);
    final serverId = _session.serverOfChannel(timeline.channelId);
    if (channel == null || serverId == null) throw ApiException.offline;
    if (draft.byHand) {
      await timeline.sendGiveaway();
      return;
    }
    _posting.add(nonce);
    try {
      await _inTurn(() async {
        if (!await _read()) throw ApiException.offline;
        _all
          ..removeWhere((one) => one._nonce == nonce)
          ..add(
            KeptGiveaway._(
              nonce: nonce,
              serverId: serverId,
              channelName: channel.name,
              game: draft.game.trim(),
              keys: [for (final key in draft.written) KeptKey(key)],
            ),
          );
        await _save();
      });
      final sent = await timeline.sendGiveaway();
      await _inTurn(() async {
        for (final one in _all.where((one) => one._nonce == nonce)) {
          one
            ..messageId = sent.id
            ..giveaway = sent.giveaway;
        }
        await _save();
      });
    } on ApiException catch (error) {
      if (isRefusal(error)) {
        await _inTurn(() async {
          _all.removeWhere(
            (one) => one._nonce == nonce && one.messageId == null,
          );
          await _save();
        });
      }
      rethrow;
    } finally {
      _posting.remove(nonce);
    }
  }

  /// The person wants it to go to devices that they never compared codes with.
  Future<void> sendAnyway(KeptGiveaway one, KeptKey key) =>
      _inTurn(() => _send(one, key, anyway: true));

  void putOff(KeptKey key) {
    key.isPutOff = true;
    _tell();
  }

  /// The person hands it over in their own way. Nothing sends it any more.
  Future<void> handOver(KeptKey key) => _inTurn(() async {
    await _takeBack(key);
    key
      ..isByHand = true
      .._wasSent = false;
    await _save();
  });

  Future<void> _takeBack(KeptKey key) async {
    final gifts = _gifts;
    if (gifts == null) throw ApiException.offline;
    if (await gifts.takeBack(key.winner!.id, key._messageId)) return;
    throw const ApiException(
      ApiProblem.conflict,
      'The key is on its way already, and may arrive at any time.',
    );
  }

  /// Draws someone else, because the key can't be sent.
  Future<void> drawAgain(KeptGiveaway one, KeptKey key) => _inTurn(() async {
    await _takeBack(key);
    await _session.giveawayChange(
      _session.api.giveaways.drawInstead(one.messageId!, key.winner!.id),
    );
    key._release();
    await _save();
  }).whenComplete(() => unawaited(refresh()));

  /// The winner says that their key does not work. [next] goes to them in its place, or to
  /// someone else whom the server draws.
  Future<void> replace(
    KeptGiveaway one,
    KeptKey key,
    String next, {
    required bool drawsAgain,
  }) => _inTurn(() async {
    // One that never left is replaced too.
    if (key.key != null && !key._wasSent && !key.isByHand) await _takeBack(key);
    if (drawsAgain && _hasWon(one, key)) {
      await _session.giveawayChange(
        _session.api.giveaways.drawInstead(one.messageId!, key.winner!.id),
      );
    }
    final winner = key.winner;
    final added = KeptKey(next);
    if (!drawsAgain) added.winner = winner;
    one.keys[one.keys.indexOf(key)] = added;
    await _save();
  }).whenComplete(() => unawaited(refresh()));

  /// The person saw that it arrived.
  Future<void> told(KeptKey key) => _inTurn(() async {
    key.isTold = true;
    await _save();
  });

  /// Deletes a key from this device that nobody gets any more, or that the giver handed over.
  Future<void> forget(KeptGiveaway one, KeptKey key) => _inTurn(() async {
    if (key.winner != null) {
      // Otherwise the same winner would get the next one.
      key
        ..key = null
        ..isTold = true;
      return _save();
    }
    one.keys.remove(key);
    if (one.keys.isEmpty) _all.remove(one);
    await _save();
  });

  @override
  void dispose() {
    _isDisposed = true;
    for (final subscription in _listening) {
      unawaited(subscription.cancel());
    }
    _session.liveStatus.removeListener(_onStatus);
    _direct?.removeListener(_onDirect);
    super.dispose();
  }
}
