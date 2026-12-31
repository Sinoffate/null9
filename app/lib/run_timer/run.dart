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

  /// Null for anything that this app did not write.
  static Run? fromJson(String id, Object? json) {
    if (json
        case {
          'name': final String name,
          'splits': final List<Object?> splits,
          'bests': final List<Object?> bests,
        }
        when splits.length <= maxSplits &&
            bests.length == max(1, splits.length) &&
            splits.every((split) => split is String) &&
            bests.every((best) => best is int?)) {
      final known = bests.whereType<int>().toList();
      for (var i = 0; i < known.length; i++) {
        if (known[i] < (i == 0 ? 0 : known[i - 1])) return null;
      }
      return Run(
        id: id,
        name: name,
        splits: splits.cast(),
        bests: [
          for (final best in bests.cast<int?>())
            best == null ? null : Duration(milliseconds: best),
        ],
      );
    }
    return null;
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

  /// This run after someone reached [times], which can end early.
  Run withTimes(List<Duration> times) => _having(splits, [
    for (final (i, best) in bests.indexed)
      i < times.length && (best == null || times[i] < best) ? times[i] : best,
  ]);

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
