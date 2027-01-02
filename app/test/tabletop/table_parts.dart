import 'package:null9/api/models.dart';
import 'package:null9/tabletop/dice.dart';

var _made = 0;

DiceRoll rollOf(
  String dice,
  List<int> faces, {
  String? id,
  int sides = 6,
  required int total,
  String by = 'tess',
  String whatFor = '',
  bool isHidden = false,
}) => DiceRoll(
  id: id ?? 'roll ${_made++}',
  userId: by,
  dice: dice,
  whatFor: whatFor,
  rolled: [DicePart(sides, faces)],
  total: total,
  isHidden: isHidden,
);

/// As the server writes it.
Json rollJson(DiceRoll roll) => {
  'id': roll.id,
  'user_id': roll.userId,
  'rolled_at': '2026-12-30T12:00:00Z',
  'dice': roll.dice,
  'what_for': roll.whatFor,
  'rolled': [
    for (final part in roll.rolled)
      {'sides': part.sides, 'faces': part.faces, 'minus': part.isMinus},
  ],
  'total': roll.total,
  'hidden': roll.isHidden,
};
