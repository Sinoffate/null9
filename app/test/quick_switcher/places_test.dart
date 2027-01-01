import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/quick_switcher/folded.dart';
import 'package:null9/quick_switcher/places.dart';

ChannelPlace _channel(String name, {String server = 'nullHybrid'}) =>
    ChannelPlace(
      Channel(id: name, name: name, kind: ChannelKind.text),
      serverId: server,
      serverName: server,
    );

void main() {
  /// What is marked in [name], and how well it fits.
  (int, String)? found(String name, String typed) {
    final match = Folded(name).find(PlaceFinder.queryOf(typed));
    return match == null
        ? null
        : (match.rank, name.substring(match.start, match.end));
  }

  test('capitals, accents and hyphens make no difference', () {
    expect(found('Café Zürich', 'cafe z'), (0, 'Café Z'));
    expect(found('cafe', 'CAFÉ'), (0, 'cafe'));
    expect(found('Łódź', 'lodz'), (0, 'Łódź'));
    expect(found('new-maps', 'new maps'), (0, 'new-maps'));
    expect(found('new maps', 'new_m'), (0, 'new m'));
    // An accent that is a character of its own.
    expect(found('Cafe\u0301 9', 'café'), (0, 'Cafe\u0301'));
  });

  test('letters that stand for two are marked whole', () {
    expect(found('Straße', 'stras'), (0, 'Straß'));
    expect(found('Straße', 'strasse'), (0, 'Straße'));
    expect(found('Ærø', 'aero'), (0, 'Ærø'));
  });

  test('other alphabets and emoji are found as they are', () {
    expect(found('общий чат', 'ЧАТ'), (1, 'чат'));
    expect(found('🎮 games', 'games'), (1, 'games'));
    expect(found('🎮 games', '🎮'), (0, '🎮'));
    expect(found('雑談', '談'), (2, '談'));
  });

  test('the start of a word beats the inside of an earlier one', () {
    expect(found('winner new', 'ne'), (1, 'ne'));
    expect(Folded('winner new').find('ne')!.start, 7);
    expect(found('winerds', 'ne'), (2, 'ne'));
    expect(found('raids', 'ne'), isNull);
  });

  test('names that begin with it come first, then words, then the rest', () {
    final places = [
      _channel('winerds'),
      _channel('the-net'),
      _channel('new-maps'),
      _channel('netcode'),
      _channel('raids'),
    ];
    List<String> names(String typed, [List<String> visited = const []]) => [
      for (final (:place, match: _) in PlaceFinder().find(
        PlaceFinder.queryOf(typed),
        places,
        visited: visited,
      ))
        place.name,
    ];
    expect(names('ne'), ['netcode', 'new-maps', 'the-net', 'winerds']);
    // Only among those that fit as well.
    expect(names('ne', [places.first.key, places[2].key]), [
      'new-maps',
      'netcode',
      'the-net',
      'winerds',
    ]);
    expect(names(' '), isEmpty);
  });

  test('the same name on two servers is there twice', () {
    final found = PlaceFinder().find('raids', [
      _channel('raids'),
      _channel('raids', server: 'Friday raids'),
    ]);
    expect(
      [for (final one in found) one.place.serverName],
      ['Friday raids', 'nullHybrid'],
    );
  });
}
