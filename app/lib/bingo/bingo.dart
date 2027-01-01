import 'package:flutter/foundation.dart';

import '../api/models.dart';
import 'things.dart';

enum BingoEnd { timeUp, stopped }

/// Something that is bound to happen, and how many people marked it. Nobody is told who.
@immutable
class Thing {
  const Thing(this.text, this.marks);

  final String text;
  final int marks;
}

/// A line that someone showed to everyone, and that nobody has judged yet.
@immutable
class CalledLine {
  const CalledLine({required this.by, required this.line});

  /// Their id.
  final String by;
  final List<Thing> line;
}

/// This person's own card. Things are meant by their place in the list.
@immutable
class BingoCard {
  const BingoCard({
    required this.size,
    required this.fields,
    required this.marked,
    required this.hasLine,
  });

  /// How many fields it is wide and high.
  final int size;

  /// Row by row.
  final List<int> fields;
  final Set<int> marked;

  /// Whether the server would take a "Bingo!" now.
  final bool hasLine;

  Iterable<List<int>> get _lines sync* {
    List<int> line(int start, int step) => [
      for (var at = 0; at < size; at++) fields[start + at * step],
    ];
    for (var at = 0; at < size; at++) {
      yield line(at * size, 1);
      yield line(at, size);
    }
    yield line(0, size + 1);
    yield line(size - 1, size - 1);
  }

  /// What is in a full line, if [marked] is what is marked.
  Set<int> fullFields(Set<int> marked) => {
    for (final line in _lines)
      if (line.every(marked.contains)) ...line,
  };

  /// How many fields the best line still needs.
  int missing(Set<int> marked) => _lines
      .map((line) => line.where((thing) => !marked.contains(thing)).length)
      .reduce((a, b) => a < b ? a : b);
}

/// Bingo, as the server shows it to this person.
@immutable
class Bingo {
  const Bingo._({
    required this.id,
    required this.startedBy,
    required this.title,
    required this.size,
    required this.deal,
    required this.count,
    required this.judge,
    required this.keptSeconds,
    required this.playing,
    required this.players,
    required this.things,
    required this.card,
    required this.called,
    required this.winners,
    required this.streamId,
    required this.isInCall,
    required this.end,
    required this.endedBy,
  });

  static const kind = 'bingo';

  /// Null for another kind of round, and for one that this version of the app can't show.
  static Bingo? fromJson(Json json) {
    if (json['kind'] != kind) return null;
    try {
      final size = CardSize.read(json['size']);
      if (size == null) throw const FormatException('Unknown size');
      final things = [
        for (final thing in json['things'] as List? ?? const [])
          _readThing(thing),
      ];
      return Bingo._(
        id: json['id'] as String,
        startedBy: json['started_by'] as String,
        title: json['title'] as String,
        size: size.fields,
        deal: json['deal'] as int,
        count: json['count'] as int,
        judge: json['judge'] as String,
        keptSeconds: json['kept_seconds'] as int?,
        playing: json['playing'] as int,
        players: _readIds(json['players'] as List?),
        things: things,
        card: switch (json['your_card']) {
          null => null,
          final card => _readCard(card, size, things.length),
        },
        called: [
          for (final called in json['called'] as List) _readCalled(called),
        ],
        winners: _readIds(json['winners'] as List)!,
        streamId: json['stream_id'] as String?,
        isInCall: json['in_call'] as bool? ?? true,
        end: switch (json['ended']) {
          null => null,
          'time_up' => BingoEnd.timeUp,
          _ => BingoEnd.stopped,
        },
        endedBy: json['ended_by'] as String?,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  static List<String>? _readIds(List<Object?>? ids) =>
      ids?.cast<String>().toList();

  static Thing _readThing(Object? json) => switch (json) {
    {'text': final String text, 'marks': final int marks} => Thing(text, marks),
    _ => throw const FormatException('Not a thing'),
  };

  static CalledLine _readCalled(Object? json) => switch (json) {
    {'user_id': final String by, 'line': final List<Object?> line} =>
      CalledLine(by: by, line: [for (final thing in line) _readThing(thing)]),
    _ => throw const FormatException('Not a line'),
  };

  static BingoCard _readCard(Object json, CardSize size, int things) {
    if (json case {
      'fields': final List<Object?> places,
      'marked': final List<Object?> marks,
      'has_line': final bool hasLine,
    }) {
      final fields = places.cast<int>().toList();
      if (fields.length == size.needs &&
          fields.toSet().length == fields.length &&
          marks.length == fields.length &&
          fields.every((place) => place >= 0 && place < things)) {
        return BingoCard(
          size: size.fields,
          fields: fields,
          marked: {
            for (final (at, place) in fields.indexed)
              if (marks[at] as bool) place,
          },
          hasLine: hasLine,
        );
      }
    }
    throw const FormatException('Not a card');
  }

  final String id;
  final String startedBy;

  /// May be empty.
  final String title;

  /// How many fields a card is wide and high.
  final int size;

  /// Counts how often the cards were dealt.
  final int deal;

  /// How many things are in the list.
  final int count;

  /// The id of the one who says whether a line counts.
  final String judge;

  /// While the judge is gone, the seconds until someone else can take over.
  final int? keptSeconds;

  /// How many people have a card and are there.
  final int playing;

  /// Who of them is in the call. Null for people who only watch a stream.
  final List<String>? players;

  /// Empty for someone without a card, unless they are the judge.
  final List<Thing> things;
  final BingoCard? card;

  /// In the order in which they came.
  final List<CalledLine> called;

  /// In the order in which they won.
  final List<String> winners;

  /// The stream whose viewers can play too.
  final String? streamId;

  /// Whether it is for the people in the call.
  final bool isInCall;
  final BingoEnd? end;
  final String? endedBy;
}
