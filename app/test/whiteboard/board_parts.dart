import 'dart:math';

import 'package:flutter/painting.dart';
import 'package:null9/whiteboard/board.dart';
import 'package:null9/whiteboard/board_controller.dart';

BoardStroke dot(String author, String id, double x) => BoardStroke(
  id: id,
  author: author,
  colour: BoardColour.white,
  width: BoardWidth.medium,
  points: [Offset(x, 0)],
);

/// Someone whose changes reach nobody.
BoardController alone() => BoardController(me: 'jo', send: (_) {});

extension Drag on BoardController {
  void drag(Offset from, Offset to) {
    begin(from);
    move(to);
    end();
  }
}

/// People at one board, with a server that puts what they do in order. Everything takes
/// until it is delivered.
class Room {
  Room(List<String> names) {
    for (final name in names) {
      final number = people.length;
      _toServer.add([]);
      _toPeople.add([]);
      people.add(
        BoardController(
          me: name,
          send: (change) => _toServer[number].add(change),
          mayClear: true,
        ),
      );
    }
  }

  final people = <BoardController>[];
  final board = Board();
  final _toServer = <List<BoardChange>>[];
  final _toPeople = <List<BoardChange>>[];

  void deliverOne(Random random) {
    final lines = [
      ..._toServer,
      ..._toPeople,
    ].indexed.where((line) => line.$2.isNotEmpty).toList();
    if (lines.isEmpty) return;
    _deliver(lines[random.nextInt(lines.length)].$1);
  }

  void _deliver(int line) {
    if (line >= people.length) {
      final person = line - people.length;
      return people[person].receive(_toPeople[person].removeAt(0));
    }
    final change = _toServer[line].removeAt(0);
    board.apply(change);
    for (final waiting in _toPeople) {
      waiting.add(change);
    }
  }

  void deliverAll() {
    for (final lines in [_toServer, _toPeople]) {
      final first = identical(lines, _toServer) ? 0 : people.length;
      for (var i = 0; i < lines.length; i++) {
        while (lines[i].isNotEmpty) {
          _deliver(first + i);
        }
      }
    }
  }
}
