import 'dart:typed_data';

import '../api/null9_api.dart';
import '../call/keys/messages.dart';
import 'direct_gifts.dart';
import 'direct_messages.dart';
import 'line_sync.dart';
import 'synced_chat.dart';
import 'synced_direct.dart';

/// What a message says about a key. Only the winner's devices have the key itself.
GiftedKey? giftOf(WrittenText text) => switch (text.given) {
  final given? => GiftedKey(
    giveawayId: given.giveawayId,
    game: given.game,
    channel: given.channel,
    key: given.key,
  ),
  null => null,
};

/// The keys that go through the conversations of [SyncedDirect].
class SyncedGifts implements DirectGifts {
  SyncedGifts(this._direct);

  final SyncedDirect _direct;
  MessageStore get _store => _direct.store;

  static const _note = 'giveaways';

  @override
  Future<String?> kept() => _direct.act(() => _store.note(name: _note));

  @override
  Future<void> keep(String? text) =>
      _direct.act(() => _store.setNote(name: _note, text: text));

  SyncedChat _chatWith(String userId) => _direct.chatWith(userId) as SyncedChat;

  @override
  Future<GiftState> give(
    String userId, {
    required String messageId,
    required GiftedKey gift,
    bool anyway = false,
  }) => _direct.act(() async {
    final chat = _chatWith(userId);
    if (chat.line == null) {
      // Nobody is there yet who could be the right one.
      if (!anyway && !_direct.hasVerified(userId)) return GiftState.asks;
      try {
        await chat.begin();
      } on ApiException catch (error) {
        if (isRefusal(error)) return GiftState.refused;
        rethrow;
      }
    }
    final line = chat.line;
    if (line == null) throw ApiException.offline;
    if (line.isGone) return GiftState.refused;
    // The winner may have a new device.
    await _sync(line);
    if (line.isGone || chat.state == DirectState.closed) {
      return GiftState.refused;
    }
    final id = line.id;
    final theirs = await _devicesOf(id, userId);
    if (theirs.isEmpty) return GiftState.refused;
    final unsure = [
      for (final one in theirs)
        if (one.standing != DeviceStanding.verified) one,
    ];
    if (unsure.any((one) => one.standing == DeviceStanding.onlyCodes)) {
      return GiftState.needsCodes;
    }
    if (unsure.isNotEmpty && !anyway) return GiftState.asks;
    for (final one in unsure) {
      if (one.standing != DeviceStanding.unvouched) continue;
      await _store.sendAnyway(
        conversation: id,
        other: one.identity,
        deviceKey: one.deviceKey,
      );
    }
    final agreed = <Uint8List>[for (final one in unsure) one.deviceKey];
    if (await _waiting(id, messageId) case final waiting?) {
      if (waiting.isRefused) {
        await _store.giveAnyway(
          conversation: id,
          message: messageId,
          agreed: agreed,
        );
      }
    } else {
      await _store.give(
        conversation: id,
        message: messageId,
        given: GivenKey(
          giveawayId: gift.giveawayId,
          game: gift.game,
          channel: gift.channel,
          key: gift.key,
        ),
        agreed: agreed,
        now: nowMs(),
      );
    }
    line.trouble = null;
    await chat.refresh();
    await _sync(line);
    return _stateOf(chat, userId, messageId);
  });

  /// What can't be sent shows in the state of the message.
  static Future<void> _sync(LineSync line) async {
    try {
      await line.sync();
    } on ApiException catch (error) {
      if (!isRefusal(error)) rethrow;
    }
  }

  Future<List<ConversationMember>> _devicesOf(String id, String userId) async =>
      [
        for (final one in await _store.members(conversation: id))
          if (one.identity.startsWith('$userId:')) one,
      ];

  Future<WaitingMessage?> _waiting(String id, String messageId) async =>
      (await _store.outgoing(conversation: id))
          .where((one) => one.id == messageId)
          .firstOrNull;

  @override
  Future<GiftState> look(String userId, String messageId) =>
      _direct.act(() => _stateOf(_chatWith(userId), userId, messageId));

  Future<GiftState> _stateOf(
    SyncedChat chat,
    String userId,
    String messageId,
  ) async {
    final line = chat.line;
    final id = line?.id;
    if (line == null ||
        id == null ||
        await _store.conversation(conversation: id) == null) {
      return GiftState.none;
    }
    if (await _store.hasGot(conversation: id, message: messageId)) {
      return GiftState.arrived;
    }
    final waiting = await _waiting(id, messageId);
    if (waiting == null) {
      final sent = await _store.message(conversation: id, message: messageId);
      return sent == null ? GiftState.none : GiftState.sent;
    }
    if (line.isGone ||
        line.trouble != null ||
        chat.state == DirectState.closed) {
      return GiftState.refused;
    }
    final theirs = await _devicesOf(id, userId);
    if (theirs.any((one) => one.standing == DeviceStanding.onlyCodes)) {
      return GiftState.needsCodes;
    }
    if (waiting.isRefused) {
      // A device came in before the key could leave.
      return theirs.any((one) => one.standing != DeviceStanding.verified)
          ? GiftState.asks
          : GiftState.refused;
    }
    return theirs.any(SyncedChat.isUnknown)
        ? GiftState.asks
        : GiftState.waiting;
  }

  @override
  Future<bool> takeBack(String userId, String messageId) =>
      _direct.act(() async {
        final chat = _chatWith(userId);
        final id = chat.line?.id;
        if (id == null || await _store.conversation(conversation: id) == null) {
          return true;
        }
        if (await _waiting(id, messageId) == null) {
          return await _store.message(conversation: id, message: messageId) ==
              null;
        }
        try {
          await _store.discard(conversation: id, message: messageId);
        } on MessageError catch (error) {
          if (error != MessageError.onItsWay) rethrow;
          return false;
        }
        await chat.refresh();
        return true;
      });

  @override
  Future<({DirectChat chat, String messageId})?> find(String giveawayId) =>
      _direct.act(() async {
        final found = await _store.note(name: 'won:$giveawayId');
        if (found?.split(' ') case [final id, final messageId]) {
          final chat = _direct.chats.where((one) => one.id == id).firstOrNull;
          final message = chat == null
              ? null
              : await _store.message(conversation: id, message: messageId);
          // The giver may have deleted it since.
          if (chat != null && message?.text.given?.key != null) {
            return (chat: chat, messageId: messageId);
          }
        }
        return null;
      });

  /// Tells the giver of each key that came in [line] that this device has it. Not in a
  /// request, because writing there accepts it, which only the person may do.
  Future<void> sayGot(LineSync line) async {
    final server = line.server;
    if (server == null ||
        line.isGone ||
        server.kind != ConversationKind.pair ||
        server.state != 'open' ||
        await _store.number(conversation: line.id) == null) {
      return;
    }
    if (await _store.sayGot(conversation: line.id, now: nowMs())) {
      _direct.run(line.sync);
    }
  }
}
