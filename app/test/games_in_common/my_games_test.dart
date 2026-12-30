import 'package:flutter_test/flutter_test.dart';
import 'package:null9/activity/installed_games.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/games_in_common/models.dart';
import 'package:null9/games_in_common/my_games.dart';
import 'package:null9/state/settings.dart';

import '../fake_null9_api.dart';
import '../fake_settings_store.dart';

void main() {
  late FakeNull9Api api;
  late Settings settings;
  late List<Game> installed;
  setUp(() {
    api = FakeNull9Api();
    settings = Settings(FakeSettingsStore());
    installed = const [
      Game.inFolder('Hollow Hills™', '/games/hills', steamApp: 7),
      Game.inFolder('Tiny Trains', '/games/trains'),
    ];
  });

  Future<MyGames> open() async {
    final mine = MyGames(
      api: api,
      settings: settings,
      accountId: 'ann',
      findInstalled: () async => [...installed],
    );
    addTearDown(mine.dispose);
    await mine.load();
    return mine;
  }

  Iterable<String> picked(MyGames mine) => [
    for (final game in mine.games!)
      if (game.isPicked) game.game.name,
  ];
  Iterable<String> shared() => [
    for (final game in api.gamesOf['ann'] ?? const <SharedGame>[]) game.name,
  ];

  test('names fold as on the server', () {
    expect(
      foldedName("Tom Clancy's Rainbow Six® Siege"),
      'tomclancysrainbowsixsiege',
    );
    expect(foldedName('ROCKET-LEAGUE™'), foldedName('Rocket League'));
    expect(foldedName('Portal'), isNot(foldedName('Portal 2')));
    expect(foldedName(' ??? '), '???');
  });

  test('nothing is shared before the person says so', () async {
    final mine = await open();
    await mine.addByHand('Console Kart');
    await mine.setPicked(const SharedGame('Tiny Trains'), isPicked: false);
    expect(mine.isSharing, isFalse);
    expect(picked(mine), ['Console Kart', 'Hollow Hills™']);
    expect(api.log, ['my games']);

    await mine.share();
    expect(mine.isSharing, isTrue);
    expect(shared(), ['Console Kart', 'Hollow Hills™']);
    expect(api.gamesOf['ann']!.last.steamApp, 7);
  });

  test('a game that turns up later waits, and one left out does not', () async {
    var mine = await open();
    await mine.setPicked(const SharedGame('Tiny Trains'), isPicked: false);
    await mine.share();
    installed = [...installed, const Game.inFolder('New One', '/games/new')];
    mine = await open();
    expect(mine.waiting, 1);
    expect(shared(), ['Hollow Hills™']);

    await mine.shareNew();
    expect(mine.waiting, 0);
    expect(shared(), ['Hollow Hills™', 'New One']);
    await mine.setPicked(const SharedGame('New One'), isPicked: false);
    expect(shared(), ['Hollow Hills™']);
    expect((await open()).waiting, 0);
  });

  test('merges what stores and people write differently', () async {
    installed = [
      ...installed,
      const Game.inFolder('TINY TRAINS', '/games/other', steamApp: 9),
    ];
    final mine = await open();
    await mine.addByHand('hollow hills');
    final [hills, trains] = mine.games!;
    expect(hills.sources, {GameSource.steam, GameSource.byHand});
    expect(trains.sources, {GameSource.epic, GameSource.steam});
    expect(trains.game, const SharedGame('Tiny Trains', steamApp: 9));

    // It is still installed.
    await mine.share();
    await mine.removeByHand(hills.game);
    expect(mine.games, hasLength(2));
    expect(shared(), hasLength(2));
  });

  test('shows what another device shares, and can take it back', () async {
    const far = SharedGame('Far Away');
    api.gamesOf['ann'] = [far];
    final mine = await open();
    expect(mine.waiting, 2);
    final game = mine.games!.first;
    expect(game.game, far);
    expect(game.sources, {GameSource.otherDevice});
    await mine.shareNew();
    await mine.setPicked(far, isPicked: false);
    expect(shared(), isNot(contains('Far Away')));
    await mine.setPicked(far, isPicked: true);
    expect(shared(), contains('Far Away'));
  });

  test('removes a typed game everywhere', () async {
    final mine = await open();
    await mine.addByHand('Console Kart');
    await mine.share();
    await mine.removeByHand(const SharedGame('Console Kart'));
    expect(shared(), isNot(contains('Console Kart')));
    expect((await open()).games, hasLength(2));
  });

  test('sends a long list in parts', () async {
    installed = [
      for (var i = 0; i < 2500; i++) Game.inFolder('Game $i', '/games/$i'),
    ];
    final mine = await open();
    await mine.share();
    expect(api.log.where((line) => line.startsWith('share')), hasLength(3));
    expect(shared(), hasLength(2500));
    expect(mine.waiting, 0);
  });

  test('stopping keeps the choices on this device', () async {
    final mine = await open();
    await mine.setPicked(const SharedGame('Tiny Trains'), isPicked: false);
    await mine.share();
    await mine.stop();
    expect(shared(), isEmpty);
    expect(mine.isSharing, isFalse);
    expect(picked(mine), ['Hollow Hills™']);
  });

  test('a change that did not arrive does not count', () async {
    final mine = await open();
    await mine.share();
    api.failure = ApiException.offline;
    await expectLater(
      mine.setPicked(const SharedGame('Tiny Trains'), isPicked: false),
      throwsA(ApiException.offline),
    );
    expect(picked(mine), hasLength(2));
    await expectLater(mine.stop(), throwsA(ApiException.offline));
    expect(mine.isSharing, isTrue);
  });

  test('forgets only what belongs to the account', () async {
    final mine = await open();
    await mine.addByHand('Console Kart');
    MyGames.forget(settings, 'ben');
    expect((await open()).games, hasLength(3));
    MyGames.forget(settings, 'ann');
    expect((await open()).games, hasLength(2));
  });
}
