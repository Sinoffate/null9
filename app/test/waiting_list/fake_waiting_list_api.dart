import 'dart:async';

import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/waiting_list/models.dart';
import 'package:null9/waiting_list/waiting_list_api.dart';

import '../fake_null9_api.dart';

/// Notes each request in the log of the whole fake. A test says what comes of it.
class FakeWaitingListApi implements WaitingListApi {
  FakeWaitingListApi(this._server);

  final FakeNull9Api _server;

  /// What the server would answer, by channel.
  final lists = <String, Json>{};

  /// Thrown by every press while it is set.
  ApiException? failure;

  /// How often the list can't be loaded.
  int missingAnswers = 0;

  /// Holds back the next answer to a question for the list.
  Completer<void>? holdShow;

  void _note(String what) {
    _server.check('waiting $what');
    if (failure case final failure?) throw failure;
  }

  @override
  Future<WaitingList?> show(String channelId) async {
    _server.check('waiting show $channelId');
    if (missingAnswers > 0) {
      missingAnswers--;
      throw ApiException.offline;
    }
    final list = lists[channelId];
    final hold = holdShow;
    holdShow = null;
    await hold?.future;
    return list == null ? null : WaitingList.fromJson(list);
  }

  @override
  Future<WaitingList> start(
    String channelId, {
    required int seats,
    required int change,
  }) async {
    _note('start $channelId $seats $change');
    return WaitingList.fromJson(
      waitingJson(playing: ['ann'], seats: seats, change: change),
    );
  }

  @override
  Future<void> resize(
    String channelId, {
    required String step,
    required int seats,
    required int change,
  }) async => _note('resize $channelId $step $seats $change');

  @override
  Future<void> end(String channelId) async => _note('end $channelId');

  @override
  Future<void> join(String channelId) async => _note('join $channelId');

  @override
  Future<void> leave(String channelId) async => _note('leave $channelId');

  @override
  Future<void> sayIn(String channelId) async => _note('in $channelId');

  @override
  Future<void> sitOut(String channelId, {required bool on}) async =>
      _note('sit out $channelId $on');

  @override
  Future<void> endRound(String channelId, {required String step}) async =>
      _note('round over $channelId $step');

  @override
  Future<void> takeBack(String channelId, {required String step}) async =>
      _note('take back $channelId $step');

  @override
  Future<void> replace(
    String channelId,
    String userId, {
    required String step,
  }) async => _note('replace $channelId $userId $step');
}

/// A list as the server sends it. Someone with a "?" has not answered, and someone with a "-"
/// sits out. "tess 3" has played three rounds in a row.
Json waitingJson({
  List<String> playing = const [],
  List<String> waiting = const [],
  List<String> next = const [],
  int seats = 5,
  int change = 1,
  String step = 'step-1',
  (String, String)? last,
  bool canTakeBack = true,
}) => {
  'revision': 1,
  'step': step,
  'round': 1,
  'seats': seats,
  'change': change,
  'playing': [
    for (final one in playing)
      {
        'user_id': one.split(' ').first.replaceAll('?', ''),
        'rounds': int.tryParse(one.split(' ').last) ?? 0,
        'answered': !one.contains('?'),
      },
  ],
  'waiting': [
    for (final one in waiting)
      {'user_id': one.replaceAll('-', ''), 'sits_out': one.contains('-')},
  ],
  'next': next,
  'last_step': last == null ? null : {'kind': last.$1, 'user_id': last.$2},
  'can_take_back': last != null && canTakeBack,
};

Json waitingNews(
  Json? list, {
  String channel = 'workshop',
  bool isTurn = false,
}) => {
  'type': 'waiting_list_changed',
  'channel_id': channel,
  'waiting_list': list,
  if (isTurn) 'your_turn': true,
};
