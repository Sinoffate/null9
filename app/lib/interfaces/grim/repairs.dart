import 'dart:math';

import 'package:flutter/foundation.dart';

import 'grim_state.dart';

/// A small game that mends one part of the engine. It has no time limit and can't be lost.
sealed class Repair extends ChangeNotifier {
  Repair();

  factory Repair.of(
    GrimModule module,
    Random random, {
    required bool isStill,
  }) => switch (module) {
    GrimModule.organ => OrganTune(random),
    GrimModule.rite => BloodPipes(random),
    GrimModule.sending => RatHunt(random, isStill: isStill),
    GrimModule.gauges => PressureValve(),
    GrimModule.switches => FuseBox(random),
  };

  /// What the last thing did.
  String get note => _note;
  String _note = '';

  bool get isDone;

  void _say(String note) {
    _note = isDone ? 'It holds. For now.' : note;
    notifyListeners();
  }
}

/// Plays four pipes, to be pressed in the same order.
class OrganTune extends Repair {
  OrganTune(Random random) : tune = _tune(random);

  static const pipes = 5;
  static const names = ['I', 'II', 'III', 'IV', 'V'];

  /// Never the same pipe twice in a row, which would look like one.
  static List<int> _tune(Random random) {
    final tune = [random.nextInt(pipes)];
    while (tune.length < 4) {
      tune.add((tune.last + 1 + random.nextInt(pipes - 1)) % pipes);
    }
    return tune;
  }

  final List<int> tune;
  int _right = 0;

  /// Whether the organ plays, and not the person.
  bool get isPlaying => _isPlaying;
  bool _isPlaying = true;

  /// In words too, for whoever can't see the pipes.
  String get tuneInWords => tune.map((pipe) => names[pipe]).join(', ');

  @override
  bool get isDone => _right == tune.length;

  void listen() {
    _isPlaying = true;
    _right = 0;
    _say('Listen. Or look.');
  }

  void yourTurn() {
    _isPlaying = false;
    _say('Your turn. Pipe 1 of 4.');
  }

  /// Whether it was the right one. After a wrong one the tune plays again.
  bool press(int pipe) {
    if (_isPlaying || isDone) return true;
    if (tune[_right] != pipe) {
      _isPlaying = true;
      _say('Wrong pipe. The organ weeps. Again.');
      return false;
    }
    _right++;
    _say('Good. Pipe ${_right + 1} of 4.');
    return true;
  }
}

enum PipeKind {
  straight(10),
  bend(12),
  branch(14);

  const PipeKind(this.openings);

  /// One bit for each side that is open: up, right, down and left.
  final int openings;
}

/// Pipes to turn until blood flows from the top left to the bottom right.
class BloodPipes extends Repair {
  BloodPipes(Random random)
    : turns = [
        for (var at = 0; at < kinds.length; at++)
          at == 0 ? 1 : 1 + random.nextInt(3),
      ] {
    // Luck may not finish it.
    if (isDone) turns.last++;
  }

  static const across = 4, down = 3;
  static const kinds = [
    PipeKind.straight, PipeKind.bend, PipeKind.branch, PipeKind.bend, //
    PipeKind.bend, PipeKind.bend, PipeKind.bend, PipeKind.straight, //
    PipeKind.branch, PipeKind.straight, PipeKind.bend, PipeKind.straight, //
  ];

  /// Quarter turns to the right. They only grow, so that a pipe never turns back.
  final List<int> turns;

  int _open(int at) {
    var sides = kinds[at].openings;
    for (var turn = 0; turn < turns[at] % 4; turn++) {
      sides = (sides << 1 | sides >> 3) & 15;
    }
    return sides;
  }

  /// The pipes with blood in them.
  Set<int> get wet {
    final wet = <int>{};
    void flow(int at) {
      if (!wet.add(at)) return;
      final x = at % across, y = at ~/ across;
      for (final (side, isInside, next, back) in [
        (1, y > 0, at - across, 4),
        (2, x < across - 1, at + 1, 8),
        (4, y < down - 1, at + across, 1),
        (8, x > 0, at - 1, 2),
      ]) {
        if (isInside && _open(at) & side != 0 && _open(next) & back != 0) {
          flow(next);
        }
      }
    }

    if (_open(0) & 8 != 0) flow(0);
    return wet;
  }

  @override
  bool get isDone =>
      _open(kinds.length - 1) & 2 != 0 && wet.contains(kinds.length - 1);

  void turn(int at) {
    if (isDone) return;
    turns[at]++;
    final count = wet.length;
    _say(count == 0 ? 'Nothing flows.' : 'Blood in $count of the pipes.');
  }
}

/// Six rats to bonk, and a duck to leave alone.
class RatHunt extends Repair {
  RatHunt(this._random, {required this.isStill});

  static const holes = 9, rats = 6;

  final Random _random;

  /// The rats then stay where they are until they are bonked.
  final bool isStill;

  int get rat => _rat;
  int _rat = 4;

  /// Null while it sits elsewhere.
  int? get duck => _duck;
  int? _duck = 0;

  int get bonked => _bonked;
  int _bonked = 0;

  @override
  bool get isDone => _bonked == rats;

  void _move() {
    int other(int hole) => (hole + 1 + _random.nextInt(holes - 1)) % holes;
    _rat = other(_rat);
    _duck = _random.nextBool() ? other(_rat) : null;
  }

  void hop() {
    if (isDone) return;
    _move();
    notifyListeners();
  }

  void bonk(int hole) {
    if (isDone) return;
    if (hole == _duck) {
      _bonked = max(0, _bonked - 1);
      _duck = null;
      return _say('That was the duck. You lose a rat.');
    }
    if (hole != _rat) {
      return _say('You hit the hole. The hole did nothing wrong.');
    }
    _bonked++;
    if (!isDone) _move();
    _say('Bonk. ${rats - _bonked} to go.');
  }
}

/// A valve to turn three times while the needle is on the green.
class PressureValve extends Repair {
  static const _greens = [(0.56, 0.76), (0.14, 0.31), (0.40, 0.53)];

  /// How much of the tube counts as green on both sides of it.
  static const _mercy = 0.015;

  int get turned => _turned;
  int _turned = 0;

  /// Where the green is, from 0 to 1.
  (double, double) get green => _greens[min(_turned, 2)];

  @override
  bool get isDone => _turned == _greens.length;

  void turn(double needle) {
    if (isDone) return;
    final (from, to) = green;
    if (needle < from - _mercy || needle > to + _mercy) {
      return _say('It hissed at you. Wait for the green.');
    }
    _turned++;
    _say(_turned == 1 ? 'A long, sad hiss.' : 'Better. It only rattles now.');
  }
}

enum FuseSign { moon, eye, blade, tomb }

/// Four cords, each with a socket of the same sign.
class FuseBox extends Repair {
  FuseBox(Random random) : sockets = [...FuseSign.values]..shuffle(random);

  /// From top to bottom. The cords are in the order of [FuseSign].
  final List<FuseSign> sockets;
  final Set<FuseSign> connected = {};

  FuseSign? get inHand => _inHand;
  FuseSign? _inHand;

  @override
  bool get isDone => connected.length == FuseSign.values.length;

  static String nameOf(FuseSign sign) =>
      '${sign.name[0].toUpperCase()}${sign.name.substring(1)}';

  void take(FuseSign cord) {
    if (connected.contains(cord)) return;
    _inHand = cord;
    _say('${nameOf(cord)} cord in hand. Mind the bare end.');
  }

  void plugInto(FuseSign socket) {
    if (connected.contains(socket)) return;
    final cord = _inHand;
    if (cord == null) return _say('Pick a cord on the left first.');
    _inHand = null;
    if (cord != socket) return _say('Bzzt. That was not its socket.');
    connected.add(cord);
    _say('Click. ${FuseSign.values.length - connected.length} to go.');
  }
}
