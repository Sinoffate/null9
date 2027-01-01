import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import 'bingo.dart';

/// What the app can ask the server for in one round of bingo. Each throws an [ApiException]
/// if it did not work out.
abstract interface class BingoServer {
  Future<void> getCard();

  /// Marks things and takes marks back, on the cards of this [deal].
  Future<void> mark({
    required int deal,
    required Set<int> set,
    required Set<int> clear,
  });

  /// Shows a full line to everyone.
  Future<void> call();

  /// Says whether the line of this person counts, which has to be the first one.
  Future<void> judge(String person, {required bool counts});
  Future<void> becomeJudge();
  Future<void> dealAgain();

  /// Ends it for everyone.
  Future<void> close();
}

/// Something that happened in the round, until the person goes on.
@immutable
sealed class BingoNews {
  const BingoNews();
}

final class Won extends BingoNews {
  const Won(this.person);

  final String person;

  @override
  bool operator ==(Object other) => other is Won && other.person == person;

  @override
  int get hashCode => Object.hash(Won, person);
}

/// The line of this person does not count.
final class NotYet extends BingoNews {
  const NotYet(this.person);

  final String person;

  @override
  bool operator ==(Object other) => other is NotYet && other.person == person;

  @override
  int get hashCode => Object.hash(NotYet, person);
}

/// Its viewers no longer play, and the call goes on.
final class StreamEnded extends BingoNews {
  const StreamEnded();
}

/// One person's part in a round of bingo. It lives as long as the round, so that marks made
/// without a connection are still there on another page.
class BingoPlay extends ChangeNotifier {
  BingoPlay(this._server, {required this.me, required this._game}) {
    _countDown();
  }

  static const _retryAfter = Duration(seconds: 3);

  final BingoServer _server;

  /// The id of this person.
  final String me;

  Bingo _game;

  /// As the server said it last.
  Bingo get game => _game;

  /// What this person wants, by the place of the thing, until the server says the same.
  final _wanted = <int, bool>{};

  /// Of these, what the server took already.
  final _taken = <int, bool>{};
  bool _isMarking = false;
  bool _isAsking = false;
  bool _isDisposed = false;
  Timer? _retry, _second;

  BingoNews? _news;
  BingoNews? get news => _news;

  int? _keptSeconds;

  /// While the judge is gone, the seconds until someone else can take over.
  int? get keptSeconds => _keptSeconds;

  String? _problem;

  /// Why the last thing did not work out.
  String? get problem => _problem;

  /// Whether an answer is still awaited, other than for marks.
  bool get isBusy => _isAsking;

  bool _isConnected = true;
  bool get isConnected => _isConnected;
  set isConnected(bool isConnected) {
    if (isConnected == _isConnected) return;
    _isConnected = isConnected;
    if (isConnected) _forgetTaken();
    notifyListeners();
    unawaited(_sendMarks());
  }

  /// Everything that is marked on the card, by the place of the thing.
  Set<int> get marked => {
    ...?_game.card?.marked.where((thing) => _wanted[thing] ?? true),
    for (final MapEntry(key: thing, value: isMarked) in _wanted.entries)
      if (isMarked) thing,
  };

  /// What is in a full line.
  Set<int> get full => _game.card?.fullFields(marked) ?? const {};

  /// How many people marked a thing, with this one.
  int marksOf(int thing) {
    final known = _game.card?.marked.contains(thing) ?? false;
    final change = switch (_wanted[thing]) {
      final wanted? when wanted != known => wanted ? 1 : -1,
      _ => 0,
    };
    return max(0, _game.things[thing].marks + change);
  }

  bool get canCall =>
      _isConnected &&
      !_isAsking &&
      !_hasUnsent &&
      (_game.card?.hasLine ?? false);

  bool get _hasUnsent => _wanted.length > _taken.length;

  /// Takes over what the server says now.
  void update(Bingo game) {
    final before = _game;
    _game = game;
    if (game.id != before.id || game.deal != before.deal) {
      _wanted.clear();
      _taken.clear();
      _news = null;
      _problem = null;
    } else {
      _forgetKnown();
      _news = _newsSince(before) ?? _news;
      if (game.called.length > before.called.length) _news = null;
    }
    _countDown();
    notifyListeners();
  }

  BingoNews? _newsSince(Bingo before) {
    if (_game.winners.length > before.winners.length) {
      return Won(_game.winners.last);
    }
    final first = before.called.firstOrNull?.by;
    if (first != null && _game.called.every((called) => called.by != first)) {
      return NotYet(first);
    }
    if (before.streamId != null &&
        _game.streamId == null &&
        _game.startedBy == me) {
      return const StreamEnded();
    }
    return null;
  }

  void dismissNews() {
    _news = null;
    notifyListeners();
  }

  /// Marks a thing on the card, or takes the mark back.
  void toggle(int thing) {
    _wanted[thing] = !marked.contains(thing);
    _taken.remove(thing);
    _news = null;
    _problem = null;
    notifyListeners();
    unawaited(_sendMarks());
  }

  Future<void> getCard() => _ask(_server.getCard);
  Future<void> call() => _ask(_server.call);
  Future<void> judge(String person, {required bool counts}) =>
      _ask(() => _server.judge(person, counts: counts));
  Future<void> becomeJudge() => _ask(_server.becomeJudge);
  Future<void> dealAgain() => _ask(_server.dealAgain);
  Future<void> close() => _ask(_server.close);

  /// One at a time, so that a second press does nothing.
  Future<void> _ask(Future<void> Function() request) async {
    if (_isAsking || _isDisposed) return;
    _isAsking = true;
    _problem = null;
    notifyListeners();
    try {
      await request();
    } on ApiException catch (e) {
      _problem = e.message;
    } finally {
      _isAsking = false;
      if (!_isDisposed) notifyListeners();
    }
  }

  /// Sends what the server does not have yet, all at once.
  Future<void> _sendMarks() async {
    if (_isMarking || _isDisposed || !_isConnected || !_hasUnsent) return;
    _retry?.cancel();
    _isMarking = true;
    final (id, deal) = (_game.id, _game.deal);
    final sent = {
      for (final MapEntry(:key, :value) in _wanted.entries)
        if (!_taken.containsKey(key)) key: value,
    };
    Set<int> having(bool value) => {
      for (final entry in sent.entries)
        if (entry.value == value) entry.key,
    };
    ApiException? failure;
    try {
      await _server.mark(deal: deal, set: having(true), clear: having(false));
    } on ApiException catch (e) {
      failure = e;
    } finally {
      _isMarking = false;
    }
    if (_isDisposed) return;
    if (_game.id == id && _game.deal == deal) {
      if (failure != null && failure.isPassing) {
        _retry = Timer(_retryAfter, () => unawaited(_sendMarks()));
        return;
      }
      for (final MapEntry(key: thing, value: isMarked) in sent.entries) {
        // The person may have changed their mind meanwhile.
        if (_wanted[thing] != isMarked) continue;
        if (failure == null) {
          _taken[thing] = isMarked;
        } else {
          _wanted.remove(thing);
        }
      }
      _problem = failure?.message ?? _problem;
      _forgetKnown();
      notifyListeners();
    }
    unawaited(_sendMarks());
  }

  /// Drops what the server took and says itself by now.
  void _forgetKnown() {
    final known = _game.card?.marked ?? const <int>{};
    _taken.removeWhere((thing, isMarked) {
      if (known.contains(thing) != isMarked) return false;
      _wanted.remove(thing);
      return true;
    });
  }

  /// After a lost connection the round is loaded again, and what it says counts.
  void _forgetTaken() {
    _taken.keys.forEach(_wanted.remove);
    _taken.clear();
  }

  void _countDown() {
    _second?.cancel();
    _keptSeconds = _game.keptSeconds;
    if (_keptSeconds == null) return;
    _second = Timer.periodic(const Duration(seconds: 1), (timer) {
      _keptSeconds = max(0, _keptSeconds! - 1);
      if (_keptSeconds == 0) timer.cancel();
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _isDisposed = true;
    _retry?.cancel();
    _second?.cancel();
    super.dispose();
  }
}
