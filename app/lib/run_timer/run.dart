import 'dart:math';

import 'package:flutter/foundation.dart';

/// Something that a person runs against the clock, with their best times. It stays on this
/// device.
@immutable
class Run {
  /// [bests] is in the order of [splits], with one time for a run without splits.
  Run({
    required this.id,
    required this.name,
    this.splits = const [],
    List<Duration?>? bests,
  }) : bests = bests ?? List.filled(max(1, splits.length), null),
       assert(splits.length <= maxSplits),
       assert(bests == null || bests.length == max(1, splits.length));

  /// Null for anything that this app did not write. Times that can't be right are left out,
  /// so that a person keeps their splits.
  static Run? fromJson(String id, Object? json) => switch (json) {
    {'name': final String name, 'splits': final List<Object?> splits}
        when splits.length <= maxSplits &&
            splits.every((split) => split is String) =>
      Run(
        id: id,
        name: name,
        splits: splits.cast(),
        bests: _readBests(json['bests'], max(1, splits.length)),
      ),
    _ => null,
  };

  static List<Duration?>? _readBests(Object? json, int count) {
    if (json is! List<Object?> ||
        json.length != count ||
        json.any((best) => best is! int?)) {
      return null;
    }
    var before = 0;
    for (final best in json.whereType<int>()) {
      if (best < before) return null;
      before = best;
    }
    return [
      for (final best in json.cast<int?>())
        best == null ? null : Duration(milliseconds: best),
    ];
  }

  static const maxSplits = 50;

  final String id;
  final String name;

  /// Their names, in their order. With none it is a plain stopwatch.
  final List<String> splits;

  /// The earliest that the person was ever done with each split, counted from the start.
  /// They can come from different runs. The last one is the time of the whole run.
  final List<Duration?> bests;

  Duration? get best => bests.last;
  bool get canAddSplit => splits.length < maxSplits;

  Run rename(String name) =>
      Run(id: id, name: name, splits: splits, bests: bests);

  Run renameSplit(int index, String name) =>
      _having([...splits]..[index] = name, bests);

  Run addSplit(String name) =>
      _having([...splits, name], [...bests, if (splits.isNotEmpty) null]);

  Run removeSplit(int index) => _having(
    [...splits]..removeAt(index),
    splits.length == 1 ? bests : ([...bests]..removeAt(index)),
  );

  /// Puts a split at the place [to]. Between the two places, other splits are done by then
  /// than before, so those times count no more.
  Run moveSplit(int from, int to) {
    final moved = [...splits];
    moved.insert(to, moved.removeAt(from));
    return _having(
      moved,
      [...bests]..fillRange(min(from, to), max(from, to), null),
    );
  }

  /// This run after someone reached [times], which can end early. Whoever was done with a
  /// later split was done with this one by then too, so no time is after a later one.
  Run withTimes(List<Duration> times) {
    final better = [...bests];
    Duration? later;
    for (var i = better.length - 1; i >= 0; i--) {
      if (i < times.length) better[i] = _earlier(better[i], times[i]);
      final best = better[i];
      if (best != null) later = better[i] = _earlier(later, best);
    }
    return _having(splits, better);
  }

  static Duration _earlier(Duration? a, Duration b) =>
      a != null && a < b ? a : b;

  Run _having(List<String> splits, List<Duration?> bests) =>
      Run(id: id, name: name, splits: splits, bests: bests);

  Map<String, Object?> toJson() => {
    'name': name,
    'splits': splits,
    'bests': [for (final best in bests) best?.inMilliseconds],
  };

  @override
  bool operator ==(Object other) =>
      other is Run &&
      other.id == id &&
      other.name == name &&
      listEquals(other.splits, splits) &&
      listEquals(other.bests, bests);
  @override
  int get hashCode =>
      Object.hash(id, name, Object.hashAll(splits), Object.hashAll(bests));
}
