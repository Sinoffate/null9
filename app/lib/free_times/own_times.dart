import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import 'free_times.dart';

/// What everyone said to one question, and what this person marks before it is saved.
class OwnTimes extends ChangeNotifier {
  OwnTimes(this._api, this.messageId, {required this.ownId});

  final Null9Api _api;
  final String messageId;
  final String ownId;
  static const _pause = Duration(seconds: 10);

  /// With all answers. Null until they have loaded.
  FreeTimes? times;

  /// Why they could not be loaded the last time.
  String? problem;

  /// Whether somebody deleted the question.
  bool isGone = false;

  /// What the person marked. Empty until [times] are here.
  Marks marks = const [];

  /// What the server has of that.
  Marks _saved = const [];

  bool isSaving = false;

  /// Why the marks could not be saved. If that may pass, it is tried again.
  String? saveProblem;
  Timer? _again;
  bool _isDisposed = false;

  /// Counts the answers of the server that count, so that an older one can tell that it
  /// does not.
  int _asked = 0;

  bool get hasChanges => !areSame(marks, _saved);

  /// Whether this person's answer is on the server.
  bool get isAnswered => times?.version != null;

  Future<void> load() async {
    final asked = ++_asked;
    try {
      final fresh = await _api.freeTimes(messageId);
      if (_isDisposed || asked != _asked) return;
      _take(fresh, before: _saved);
      problem = null;
    } on ApiException catch (error) {
      if (_isDisposed || asked != _asked) return;
      problem = error.message;
    }
    notifyListeners();
  }

  /// Takes in what the server has now. The person's changes since [before] stay.
  void _take(FreeTimes fresh, {required Marks before}) {
    final own =
        fresh.answers.where((one) => one.id == ownId).firstOrNull?.marks ??
        noMarks(fresh.days);
    marks = times == null ? own : withChanges(own, before: before, now: marks);
    _saved = own;
    times = fresh;
  }

  void mark(Marks changed) {
    marks = changed;
    notifyListeners();
  }

  /// Saves [marks]. Answers whether that worked.
  Future<bool> save() => _send(() => marks);

  /// Deletes this person's answer.
  Future<bool> takeBack() {
    marks = noMarks(times!.days);
    return _send(() => null);
  }

  Future<bool> _send(Marks? Function() what) async {
    if (isSaving) return false;
    _again?.cancel();
    isSaving = true;
    saveProblem = null;
    notifyListeners();
    try {
      for (var tries = 1; ; tries++) {
        // An answer from before this one no longer counts.
        final asked = ++_asked;
        final sent = what();
        try {
          final fresh = await _api.answerFreeTimes(
            messageId,
            sent,
            insteadOf: times!.version,
          );
          if (_isDisposed) return true;
          _take(fresh, before: sent ?? noMarks(fresh.days));
          // Something can have changed while this was on its way.
          if (asked != _asked) unawaited(load());
          return true;
        } on ApiException catch (error) {
          if (error.problem != ApiProblem.answerChanged || tries == 3) rethrow;
          final fresh = await _api.freeTimes(messageId);
          if (_isDisposed) return false;
          _take(fresh, before: _saved);
        }
      }
    } on ApiException catch (error) {
      if (_isDisposed) return false;
      saveProblem = error.message;
      if (error.isPassing) {
        _again = Timer(_pause, () => unawaited(_send(what)));
      }
      return false;
    } finally {
      isSaving = false;
      notifyListeners();
    }
  }

  void _hear(Message? message) {
    if (message == null) {
      unawaited(load());
    } else if (message.id == messageId) {
      if (message.isDeleted) {
        isGone = true;
        notifyListeners();
      } else {
        unawaited(load());
      }
    }
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _again?.cancel();
    super.dispose();
  }
}

/// The [OwnTimes] that are on screen, and those with marks that are not saved yet.
class OwnTimesBook {
  OwnTimesBook(
    this._api, {
    required this.ownId,
    required Stream<Message?> changes,
  }) {
    _changes = changes.listen((message) {
      // The others load when they are opened again.
      for (final id in [..._shown.keys]) {
        _open[id]!._hear(message);
      }
    });
  }

  final Null9Api _api;
  final String ownId;
  final _open = <String, OwnTimes>{};

  /// How many windows show each.
  final _shown = <String, int>{};
  late final StreamSubscription<Message?> _changes;
  bool _isDisposed = false;

  /// To give back with [close].
  OwnTimes open(String messageId) {
    var own = _open[messageId];
    if (own == null) {
      own = _open[messageId] = OwnTimes(_api, messageId, ownId: ownId);
      own.addListener(() => _forgetIfDone(messageId));
    }
    _shown[messageId] = (_shown[messageId] ?? 0) + 1;
    unawaited(own.load());
    return own;
  }

  void close(OwnTimes own) {
    // A window can close after the person signed out.
    if (_isDisposed) return;
    final left = _shown[own.messageId]! - 1;
    if (left > 0) {
      _shown[own.messageId] = left;
    } else {
      _shown.remove(own.messageId);
      _forgetIfDone(own.messageId);
    }
  }

  /// What is not saved yet stays, also when nobody looks at it.
  void _forgetIfDone(String messageId) {
    final own = _open[messageId];
    if (_isDisposed || own == null || _shown.containsKey(messageId)) return;
    if (own.hasChanges || own.isSaving) return;
    _open.remove(messageId);
    // It may be telling its listeners right now.
    scheduleMicrotask(own.dispose);
  }

  void dispose() {
    _isDisposed = true;
    unawaited(_changes.cancel());
    for (final own in _open.values) {
      own.dispose();
    }
  }
}
