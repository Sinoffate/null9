import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/pick_ban/teams.dart';

void main() {
  late PickBanTeams teams;

  setUp(() => teams = PickBanTeams()..set(['mako', 'tess'], ['ann', 'orrin']));

  test('shuffling puts everyone in a team, and both are about as large', () {
    teams.shuffle(['a', 'b', 'c', 'd', 'e'], Random(3));
    expect({...teams.of(0), ...teams.of(1)}, {'a', 'b', 'c', 'd', 'e'});
    expect(teams.of(0), hasLength(3));
    expect(teams.decides(0), teams.of(0).first);
  });

  test('someone can move to the other team, or only watch', () {
    teams.put('tess', 1);
    expect(teams.of(0), ['mako']);
    expect(teams.of(1), ['ann', 'orrin', 'tess']);
    teams.put('tess', null);
    expect(teams.of(1), ['ann', 'orrin']);
    teams.put('dax', 0);
    expect(teams.of(0), ['mako', 'dax']);
  });

  test('another one decides, until they are not in the team any more', () {
    teams.decide('orrin');
    expect(teams.decides(1), 'orrin');
    teams.put('orrin', 0);
    expect(teams.decides(1), 'ann');
    expect(teams.decides(0), 'mako');
  });

  test('who left the call is in no team', () {
    teams.keepOnly({'mako', 'ann', 'orrin'});
    expect(teams.of(0), ['mako']);
    expect(teams.isComplete, isTrue);
    teams.keepOnly({'ann', 'orrin'});
    expect(teams.isComplete, isFalse);
    expect(teams.decides(0), isNull);
  });

  test('is sent the way that the server reads it', () {
    expect(teams.toJson(), [
      {
        'people': ['mako', 'tess'],
        'decides': 'mako',
      },
      {
        'people': ['ann', 'orrin'],
        'decides': 'ann',
      },
    ]);
  });
}
