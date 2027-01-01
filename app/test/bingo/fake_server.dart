import 'dart:async';

import 'package:null9/api/null9_api.dart';
import 'package:null9/bingo/bingo_play.dart';

/// Writes down what the app asks for.
class FakeBingoServer implements BingoServer {
  final asked = <String>[];

  /// What the next requests fail with.
  ApiException? failure;

  /// While it is there, answers wait for it.
  Completer<void>? holds;

  Future<void> _ask(String what) async {
    asked.add(what);
    await holds?.future;
    if (failure case final failure?) throw failure;
  }

  @override
  Future<void> getCard() => _ask('card');

  @override
  Future<void> mark({
    required int deal,
    required Set<int> set,
    required Set<int> clear,
  }) => _ask(
    'mark $deal ${(set.toList()..sort()).join(',')}'
    '/${(clear.toList()..sort()).join(',')}',
  );

  @override
  Future<void> call() => _ask('call');

  @override
  Future<void> judge(String person, {required bool counts}) =>
      _ask('judge $person $counts');

  @override
  Future<void> becomeJudge() => _ask('become judge');

  @override
  Future<void> dealAgain() => _ask('deal');

  @override
  Future<void> close() => _ask('close');
}
