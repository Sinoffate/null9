import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import 'prediction.dart';

/// Where this device takes part: in the call of a channel, or beside a stream in it.
typedef PredictionPlace = ({String channelId, String? streamId});

/// A result that can still be taken back.
typedef WaitingResult = ({int answer, DateTime sentAt});

typedef _Found = ({String channelId, Prediction prediction});
typedef _Waiting = ({WaitingResult result, Timer timer});

/// The predictions that this device may see, in its call and on streams.
class Predictions extends ChangeNotifier {
  Predictions(this._api, {DateTime Function()? now})
    : now = now ?? DateTime.now;

  /// How long whoever asked can take back what they said happened. The server can't undo it,
  /// so it is told only then.
  static const undoTime = Duration(seconds: 10);

  final Null9Api _api;
  final DateTime Function() now;

  final _all = <String, _Found>{};
  Map<PredictionPlace, bool> _places = const {};

  /// How often there was news from each channel, to notice it while a list is on its way.
  final _news = <String, int>{};
  final _loading = <String>{};
  final _waiting = <String, _Waiting>{};
  bool _isDisposed = false;

  Prediction? inCall(String channelId) =>
      _newest((one) => one.prediction.isInCall && one.channelId == channelId);

  Prediction? onStream(String streamId) =>
      _newest((one) => one.prediction.streamId == streamId);

  /// One that ended stays until the next one or until someone puts it away.
  Prediction? _newest(bool Function(_Found one) isIt) {
    final found = _all.values.where(isIt);
    return (found.where((one) => one.prediction.result == null).lastOrNull ??
            found.lastOrNull)
        ?.prediction;
  }

  /// Says where this device takes part now, and whether the server knows that already.
  /// Everything from elsewhere goes.
  void follow(Map<PredictionPlace, bool> places) {
    final before = _places;
    _places = Map.of(places);
    final left = before.keys.where((place) => !places.containsKey(place));
    if (left.isNotEmpty) {
      final count = _all.length;
      _all.removeWhere((_, one) => !_isHere(one));
      if (_all.length != count) notifyListeners();
    }
    for (final MapEntry(key: place, value: isReady) in places.entries) {
      if (isReady && !(before[place] ?? false)) {
        unawaited(_load(place.channelId));
      }
    }
  }

  bool _isHere(_Found one) => _places.keys.any(
    (place) =>
        place.channelId == one.channelId &&
        (place.streamId == null
            ? one.prediction.isInCall
            : place.streamId == one.prediction.streamId),
  );

  /// Asks again, because something may have been missed.
  void reload() {
    for (final channelId in {
      for (final MapEntry(key: place, value: isReady) in _places.entries)
        if (isReady) place.channelId,
    }) {
      unawaited(_load(channelId));
    }
  }

  /// The same after a lost connection. The server may hear only a little later that this
  /// device is in the call again, or that it watches, and shows nothing before that.
  void reconnected() {
    reload();
    _again?.cancel();
    if (_places.isEmpty) return;
    _again = Timer(const Duration(seconds: 5), reload);
  }

  Timer? _again;

  Future<void> _load(String channelId) async {
    // The answer that is on its way may be from before.
    _news.update(channelId, (count) => count + 1, ifAbsent: () => 1);
    if (!_loading.add(channelId)) return;
    try {
      int before;
      List<Prediction>? found;
      do {
        before = _news[channelId]!;
        try {
          found = await _api.predictions(channelId);
        } on ApiException {
          // It comes again with the next connection, and news come by themselves.
          found = null;
        }
        if (_isDisposed) return;
        // Whoever asked meanwhile waits for this too, also if it failed.
      } while (_news[channelId] != before);
      if (found == null) return;
      _all.removeWhere(
        (_, one) => one.channelId == channelId && one.prediction.result == null,
      );
      for (final prediction in found) {
        _take(channelId, prediction);
      }
      notifyListeners();
    } finally {
      _loading.remove(channelId);
    }
  }

  void onNews(String channelId, Prediction prediction) {
    _news.update(channelId, (count) => count + 1, ifAbsent: () => 1);
    final before = _all[prediction.id]?.prediction.own;
    _take(channelId, prediction);
    notifyListeners();
    final own = prediction.own;
    final hasMovedPoints =
        own != null &&
        (prediction.result != null || own.points != before?.points);
    // The points are for the whole server, but the server tells only of the one that changed.
    final hasOthers = _all.values.any(
      (one) =>
          one.prediction.id != prediction.id && one.prediction.result == null,
    );
    if (hasMovedPoints && hasOthers) reload();
  }

  void _take(String channelId, Prediction prediction) {
    final found = (channelId: channelId, prediction: prediction);
    // It can be on its way while this device leaves.
    if (!_isHere(found)) return;
    // A new one takes the place of those that ended before.
    _all.removeWhere(
      (id, old) =>
          id != prediction.id &&
          old.prediction.result != null &&
          old.channelId == channelId &&
          (old.prediction.isInCall && prediction.isInCall ||
              old.prediction.streamId != null &&
                  old.prediction.streamId == prediction.streamId),
    );
    _all[prediction.id] = found;
    if (prediction.result != null) _stopWaiting(prediction.id);
  }

  /// Puts one away that ended.
  void putAway(Prediction prediction) {
    if (_all[prediction.id]?.prediction.result == null) return;
    _all.remove(prediction.id);
    notifyListeners();
  }

  // What the person does. Each answers with what went wrong, if anything did.

  Future<String?> ask(String channelId, NewPrediction asked) =>
      _try(() => _api.askPrediction(channelId, asked));

  Future<String?> guess(Prediction on, {required int answer, int points = 0}) =>
      _send(on, (channelId) async {
        try {
          await _api.guess(channelId, on.id, answer: answer, points: points);
        } on ApiException catch (error) {
          // It is closed, or the points are somewhere else by now.
          if (error.problem == ApiProblem.conflict) reload();
          rethrow;
        }
      });

  Future<String?> close(Prediction one) =>
      _send(one, (channelId) => _api.closePrediction(channelId, one.id));

  Future<String?> callOff(Prediction one) {
    _stopWaiting(one.id);
    notifyListeners();
    return _send(one, (channelId) => _api.callOffPrediction(channelId, one.id));
  }

  Future<String?> _send(
    Prediction one,
    Future<void> Function(String channelId) send,
  ) async {
    final channelId = _all[one.id]?.channelId;
    if (channelId == null) return 'That is over already.';
    return _try(() => send(channelId));
  }

  Future<String?> _try(Future<void> Function() send) async {
    try {
      await send();
      return null;
    } on ApiException catch (error) {
      return error.message;
    }
  }

  // The result

  /// What went wrong with the last result, by the id of the prediction.
  String? problemWith(Prediction one) => _problems[one.id];
  final _problems = <String, String>{};

  /// What the person said that happened, while it can be taken back.
  WaitingResult? waiting(Prediction one) => _waiting[one.id]?.result;

  /// Says what happened, after [undoTime].
  void settle(Prediction one, int answer) {
    final channelId = _all[one.id]?.channelId;
    if (channelId == null) return;
    _stopWaiting(one.id);
    _problems.remove(one.id);
    _waiting[one.id] = (
      result: (answer: answer, sentAt: now().add(undoTime)),
      timer: Timer(undoTime, () => unawaited(_settle(channelId, one, answer))),
    );
    notifyListeners();
  }

  /// Does nothing once the server was told.
  void undo(Prediction one) {
    if (!(_waiting[one.id]?.timer.isActive ?? false)) return;
    _stopWaiting(one.id);
    notifyListeners();
  }

  void _stopWaiting(String id) => _waiting.remove(id)?.timer.cancel();

  /// Also once the person has left the call.
  Future<void> _settle(String channelId, Prediction one, int answer) async {
    final problem = await _try(
      () => _api.settlePrediction(channelId, one.id, answer),
    );
    if (_isDisposed) return;
    _waiting.remove(one.id);
    if (problem != null) _problems[one.id] = problem;
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _again?.cancel();
    for (final waiting in _waiting.values) {
      waiting.timer.cancel();
    }
    super.dispose();
  }
}
