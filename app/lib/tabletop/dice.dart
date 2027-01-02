import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// The dice of one kind in a roll, and what fell.
@immutable
class DicePart {
  const DicePart(this.sides, this.faces, {this.isMinus = false});

  DicePart.fromJson(Json json)
    : sides = json['sides'] as int,
      faces = [for (final face in json['faces'] as List) face as int],
      isMinus = json['minus'] as bool;

  final int sides;
  final List<int> faces;

  /// Whether they are taken off the total.
  final bool isMinus;
}

/// What fell. The server rolls, so nothing here makes up a number.
@immutable
class DiceRoll {
  const DiceRoll({
    required this.id,
    required this.userId,
    required this.dice,
    this.whatFor = '',
    required this.rolled,
    required this.total,
    this.isHidden = false,
  });

  /// A roll in a message has no id and no person of its own.
  DiceRoll.fromJson(Json json, {String? id, String? userId})
    : id = id ?? json['id'] as String,
      userId = userId ?? json['user_id'] as String,
      dice = json['dice'] as String,
      whatFor = json['what_for'] as String? ?? '',
      rolled = listOf(json['rolled'], DicePart.fromJson),
      total = json['total'] as int,
      isHidden = json['hidden'] as bool? ?? false;

  final String id;
  final String userId;

  /// Such as "2d6+3".
  final String dice;

  /// What someone typed behind the dice, or nothing.
  final String whatFor;
  final List<DicePart> rolled;
  final int total;

  /// Whether only the game master sees it.
  final bool isHidden;

  /// How many dice fell.
  int get count => rolled.fold(0, (sum, part) => sum + part.faces.length);

  /// What was added to the dice. Below zero if it was taken off.
  int get added =>
      total -
      rolled.fold(0, (sum, part) {
        final faces = part.faces.fold(0, (sum, face) => sum + face);
        return part.isMinus ? sum - faces : sum + faces;
      });
}

/// Above this, a roll shows only its total until someone asks for the dice.
const mostDiceShown = 12;

/// What a screen reader says about [roll], which [name] made.
String rollInWords(DiceRoll roll, String name) {
  final parts = StringBuffer();
  if (roll.count <= mostDiceShown) {
    parts.write(': ');
    for (final (at, part) in roll.rolled.indexed) {
      if (at > 0) parts.write(', ');
      if (part.isMinus) parts.write('minus ');
      final faces = part.faces;
      parts.write(
        faces.length == 1
            ? faces.single
            : '${faces.take(faces.length - 1).join(', ')} and ${faces.last}',
      );
    }
    if (roll.added != 0) {
      parts.write(', ${roll.added < 0 ? 'minus' : 'plus'} ${roll.added.abs()}');
    }
  }
  final whatFor = roll.whatFor.isEmpty ? '' : ' for ${roll.whatFor}';
  return '$name rolled ${roll.total}$whatFor. ${roll.dice}$parts'
      '${roll.isHidden ? '. Only you see this' : ''}';
}

final _dice = RegExp(
  r'^\s*[+-]?\s*(\d*d(\d+|%)|\d+)(\s*[+-]\s*(\d*d(\d+|%)|\d+))*(?=\s|$)',
  caseSensitive: false,
);

/// Adds one die with [sides] to what someone typed, in front of what it is for.
String withDie(String typed, int sides) {
  final dice = _dice.stringMatch(typed) ?? '';
  final rest = typed.substring(dice.length).trimLeft();
  final same = RegExp(
    '(?<=^\\s*|\\+\\s*)(\\d*)d$sides(?!\\d)',
    caseSensitive: false,
  ).firstMatch(dice);
  final String more;
  if (dice.trim().isEmpty) {
    more = '1d$sides';
  } else if (same == null) {
    more = '${dice.trim()}+1d$sides';
  } else {
    final count = int.tryParse(same.group(1)!) ?? 1;
    more = dice.replaceRange(same.start, same.end, '${count + 1}d$sides');
  }
  return rest.isEmpty ? more : '$more $rest';
}

final _command = RegExp(
  r'^\s*/roll(?:[ \t]+([^\n]*))?\s*$',
  caseSensitive: false,
);

/// The dice that someone rolls with `/roll` in a text channel. Null if [typed] is an ordinary
/// message.
String? rollIn(String typed) {
  final match = _command.firstMatch(typed);
  return match == null ? null : (match.group(1) ?? '').trim();
}
