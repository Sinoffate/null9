import 'package:flutter/foundation.dart';

enum StepKind {
  ban('Ban', 'bans', 'banned'),
  pick('Pick', 'picks', 'picked');

  const StepKind(this.title, this.does, this.did);

  /// Such as "Pick", on a button.
  final String title;

  /// Such as "picks", as in "Team 1 picks".
  final String does;
  final String did;

  StepKind get other => this == ban ? pick : ban;

  /// Null for a kind that this version of the app does not know.
  static StepKind? read(Object? name) =>
      values.where((kind) => kind.name == name).firstOrNull;
}

/// One step of an order, before the coin says which team begins.
@immutable
class OrderStep {
  const OrderStep(this.kind, {required this.isFirstTeam});

  final StepKind kind;

  /// Whether it is for the team that begins.
  final bool isFirstTeam;

  OrderStep get _forOtherTeam => OrderStep(kind, isFirstTeam: !isFirstTeam);

  Map<String, Object?> toJson() => {
    'what': kind.name,
    'team': isFirstTeam ? 'begins' : 'follows',
  };

  @override
  bool operator ==(Object other) =>
      other is OrderStep &&
      other.kind == kind &&
      other.isFirstTeam == isFirstTeam;

  @override
  int get hashCode => Object.hash(kind, isFirstTeam);
}

/// For how many maps the app has a ready order.
const readyMaps = [1, 3, 5];

/// Who bans and picks when.
@immutable
class PlayOrder {
  const PlayOrder(this.steps, {required this.hasLast});

  /// The usual order for so many maps. It uses up all [names] but the last one, if there are
  /// enough of them: the more names, the more bans come first.
  factory PlayOrder.ready(int maps, {required int names}) {
    const bansAtEnd = 2;
    final picks = maps - 1;
    final atEnd = maps == 3 ? bansAtEnd : 0;
    final fewestAtStart = maps == 1 ? 1 : 2;
    final atStart = names - 1 - picks - atEnd;
    final kinds = [
      for (var i = 0; i < atStart || i < fewestAtStart; i++) StepKind.ban,
      for (var i = 0; i < picks; i++) StepKind.pick,
      for (var i = 0; i < atEnd; i++) StepKind.ban,
    ];
    return PlayOrder([
      for (final (at, kind) in kinds.indexed)
        OrderStep(kind, isFirstTeam: at.isEven),
    ], hasLast: true);
  }

  final List<OrderStep> steps;

  /// Whether the one name that is left at the end is played too.
  final bool hasLast;

  /// How many are played.
  int get maps =>
      steps.where((step) => step.kind == StepKind.pick).length +
      (hasLast ? 1 : 0);

  int get _needs => steps.length + (hasLast ? 1 : 0);

  /// Why it can't be played with so many names, and what helps. Null if it can.
  ({String what, String help})? problemWith(int names) {
    if (names == 0) {
      return (
        what: 'There are no names yet.',
        help: 'Type maps or characters, one on each line.',
      );
    }
    if (steps.isEmpty) {
      return (
        what: 'The order has no steps.',
        help: 'Add some under “Change the order”.',
      );
    }
    if (maps == 0) {
      return (
        what: 'Nothing is picked in this order.',
        help: 'Add a pick under “Change the order”.',
      );
    }
    final missing = _needs - names;
    if (missing == 0 || missing < 0 && !hasLast) return null;
    final what =
        '${mapsInWords(maps)} with this order ${maps == 1 ? 'needs' : 'need'} '
        '$_needs names. There ${names == 1 ? 'is' : 'are'} $names.';
    return (
      what: what,
      help: missing > 0
          ? 'Add ${_few(missing)}, or leave out bans under “Change the order”.'
          : 'Leave out ${_few(-missing)}, or add '
                '${missing == -1 ? 'a ban' : 'bans'} under “Change the order”.',
    );
  }

  /// Such as "Ban, ban, 4 picks in turn, and the last one."
  String get inWords {
    final parts = <String>[];
    for (var from = 0; from < steps.length;) {
      final kind = steps[from].kind;
      var to = from + 1;
      var isInTurn = true;
      while (to < steps.length && steps[to].kind == kind) {
        isInTurn &= steps[to].isFirstTeam != steps[to - 1].isFirstTeam;
        to++;
      }
      final count = to - from;
      parts.addAll(
        count > 2
            ? ['$count ${kind.name}s${isInTurn ? ' in turn' : ''}']
            : List.filled(count, kind.name),
      );
      from = to;
    }
    if (hasLast) parts.add(parts.isEmpty ? 'the last one' : 'and the last one');
    final words = parts.join(', ');
    if (words.isEmpty) return 'No steps yet.';
    return '${words[0].toUpperCase()}${words.substring(1)}.';
  }

  PlayOrder withLast(bool hasLast) => PlayOrder(steps, hasLast: hasLast);

  /// With one more ban, for the team that is next.
  PlayOrder add() => _with([
    ...steps,
    OrderStep(
      StepKind.ban,
      isFirstTeam: steps.isEmpty || !steps.last.isFirstTeam,
    ),
  ]);

  PlayOrder removeAt(int at) => _with([...steps]..removeAt(at));

  PlayOrder move(int from, int to) {
    final moved = [...steps];
    return _with(moved..insert(to, moved.removeAt(from)));
  }

  PlayOrder turnKind(int at) => _with(
    [...steps]
      ..[at] = OrderStep(
        steps[at].kind.other,
        isFirstTeam: steps[at].isFirstTeam,
      ),
  );

  PlayOrder turnTeam(int at) =>
      _with([...steps]..[at] = steps[at]._forOtherTeam);

  /// Whoever has the first step is the team that begins, so the two change places if a
  /// change gave it to the other one.
  PlayOrder _with(List<OrderStep> steps) => PlayOrder(
    steps.isEmpty || steps.first.isFirstTeam
        ? steps
        : [for (final step in steps) step._forOtherTeam],
    hasLast: hasLast,
  );

  List<Object?> toJson() => [for (final step in steps) step.toJson()];
}

String mapsInWords(int maps) => maps == 1 ? '1 map' : '$maps maps';

String _few(int count) => switch (count) {
  1 => 'one',
  2 => 'two',
  3 => 'three',
  _ => '$count',
};
