import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';

/// The counters of the channels that need them, kept up to date live.
class Counters extends ChangeNotifier {
  Counters(this._api);

  final Null9Api _api;

  final Map<String, List<Counter>> _known = {};

  /// How many places need the counters of a channel.
  final Map<String, int> _shown = {};
  final Set<String> _failed = {};
  final Set<String> _loading = {};
  final Set<String> _stale = {};

  /// Channels whose counters came live, or were lost, during a load. Its answer is older.
  final Set<String> _overtaken = {};
  final Map<String, Timer> _later = {};
  final Set<String> _hiddenOn = {};
  bool _isDisposed = false;

  static const _pause = Duration(seconds: 5);

  /// In the order in which they were added. Null until the server said so.
  List<Counter>? of(String channelId) => _known[channelId];

  /// The counter with [id], in any channel that is known.
  Counter? find(String id) => _known.values
      .expand((counters) => counters)
      .where((counter) => counter.id == id)
      .firstOrNull;

  /// Whether the last try did not work out.
  bool hasFailed(String channelId) => _failed.contains(channelId);

  /// Loads the counters of a channel, and keeps them up to date until [hide].
  void show(String channelId) {
    _shown[channelId] = (_shown[channelId] ?? 0) + 1;
    if (!_known.containsKey(channelId) || _stale.contains(channelId)) {
      unawaited(_load(channelId));
    }
  }

  void hide(String channelId) {
    final left = _shown[channelId]! - 1;
    if (left > 0) {
      _shown[channelId] = left;
      return;
    }
    _shown.remove(channelId);
    _later.remove(channelId)?.cancel();
  }

  /// Takes in what the server said live, which is the whole list.
  void apply(String channelId, List<Counter> counters) {
    _known[channelId] = counters;
    _failed.remove(channelId);
    _later.remove(channelId)?.cancel();
    if (_loading.contains(channelId)) _overtaken.add(channelId);
    notifyListeners();
  }

  /// To call when a change in these channels may have been missed.
  void miss(Iterable<String> channelIds) {
    for (final channelId in channelIds) {
      _stale.add(channelId);
      if (_shown.containsKey(channelId)) unawaited(_load(channelId));
    }
  }

  /// Drops the counters of channels that the person can't see any more.
  void forget(Set<String> channelIds) {
    var isChanged = false;
    for (final channelId in channelIds) {
      _later.remove(channelId)?.cancel();
      _stale.remove(channelId);
      if (_loading.contains(channelId)) _overtaken.add(channelId);
      isChanged |= _known.remove(channelId) != null;
    }
    if (isChanged && !_isDisposed) notifyListeners();
  }

  /// Changes a counter. The new number comes live, so that it never goes back to an older
  /// one when several people count at once.
  Future<void> count(String counterId, CounterStep step) =>
      _api.count(counterId, step);

  /// Whether the person hid the counter of a stream on this device.
  bool isHiddenOn(String streamId) => _hiddenOn.contains(streamId);

  void setHiddenOn(String streamId, {required bool isHidden}) {
    if (isHidden ? _hiddenOn.add(streamId) : _hiddenOn.remove(streamId)) {
      notifyListeners();
    }
  }

  /// The counter to draw over [stream], if any.
  Counter? onStream(Message stream) =>
      isHiddenOn(stream.id) ? null : putOn(stream);

  /// The same, whether or not this person hid it.
  Counter? putOn(Message stream) {
    final shown = stream.streamCounter;
    if (shown == null || stream.streamEndedAt != null) return null;
    return of(stream.channelId)
        ?.where((counter) => counter.id == shown.counterId)
        .firstOrNull;
  }

  Future<void> _load(String channelId) async {
    _later.remove(channelId)?.cancel();
    // The one that is running starts over, as its answer may be from before.
    if (!_loading.add(channelId)) return;
    var triesAgain = false;
    do {
      _stale.remove(channelId);
      _overtaken.remove(channelId);
      try {
        final counters = await _api.counters(channelId);
        if (_isDisposed) return;
        if (_overtaken.contains(channelId)) continue;
        _known[channelId] = counters;
        _failed.remove(channelId);
      } on ApiException catch (error) {
        if (_isDisposed) return;
        if (_overtaken.contains(channelId)) continue;
        triesAgain = error.problem != ApiProblem.notFound;
        if (!triesAgain) _known.remove(channelId);
        // What is known may be old now.
        _stale.add(channelId);
        _failed.add(channelId);
        break;
      } finally {
        if (!_isDisposed) notifyListeners();
      }
    } while (_stale.contains(channelId) && _shown.containsKey(channelId));
    _loading.remove(channelId);
    _overtaken.remove(channelId);
    if (triesAgain && _shown.containsKey(channelId)) {
      _later[channelId] = Timer(_pause, () => _load(channelId));
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    for (final timer in _later.values) {
      timer.cancel();
    }
    super.dispose();
  }
}
