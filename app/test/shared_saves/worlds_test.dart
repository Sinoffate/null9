import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/shared_saves/world.dart';
import 'package:null9/shared_saves/world_windows.dart';
import 'package:null9/shared_saves/world_words.dart';
import 'package:path/path.dart' as p;

import '../game_shelf/fake_shelf_api.dart';
import '../permissions/open_app.dart';
import 'fake_world_api.dart';
import 'fake_world_places.dart';
import 'zip_files.dart';

void main() {
  late OpenApp it;
  late FakeWorldApi worlds;
  late FakeWorldPlaces places;
  late FakeGame factorio;
  late FakeWorld winter;
  late String folder;

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api.serverList = [
      serverWith(
        hasShelf: true,
        hasSharedWorlds: true,
        maxFileBytes: 100000000,
        held: {...all, 'edit_shelf'},
      ),
    ];
    it.worldPlaces = places = FakeWorldPlaces();
    addTearDown(places.clean);
    factorio = it.api.shelf.put('Factorio');
    it.api.shelf.write(factorio, 'Rules', text: 'Trains drive on the right.');
    worlds = it.api.worlds;
    winter = worlds.put(factorio.id, 'The long winter');
    folder = places.folder('winter');
    places.picked = folder;
  });

  void give(FakeWorld world, {String by = 'tess', String words = ''}) =>
      worlds.give(
        world,
        zip([ZipEntry('level.dat', data: utf8.encode('from $by'))]),
        by: by,
        name: '${by[0].toUpperCase()}${by.substring(1)}',
        words: words,
      );

  /// Lets files and other threads have their time until [there] is on the screen.
  Future<void> wait(
    WidgetTester tester,
    Finder there, {
    bool gone = false,
  }) async {
    for (var i = 0; i < 200; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 250));
      if (there.evaluate().isEmpty == gone) break;
    }
    await tester.pumpAndSettle();
    expect(there, gone ? findsNothing : findsWidgets);
  }

  Future<void> openGame(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    it.session.shelves.open('s1', null);
    await tapOn(tester, find.text('Game shelf').first);
    await tapOn(tester, find.text('Factorio'));
  }

  Future<void> menu(WidgetTester tester, String world, String row) async {
    await tapOn(tester, find.byTooltip('More for $world'));
    await tapOn(tester, find.text(row));
  }

  /// Takes the world for the first time here.
  Future<void> take(WidgetTester tester) async {
    await tapOn(tester, find.text('Take it'));
    await tapOn(tester, find.text('Choose…'));
    await wait(tester, find.textContaining('winter'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Take it').last);
    await wait(tester, find.text('You have it'));
  }

  group('what a world says', () {
    testDesktop('free, taken, and without a save', (tester) async {
      give(winter, words: 'Bridge is done');
      final other = worlds.put(factorio.id, 'Desert');
      give(other);
      worlds.takenBy(other, 'mako', 'Mako');
      worlds.put(factorio.id, 'Empty');
      await openGame(tester);
      expect(find.text('Shared worlds'), findsOneWidget);
      expect(find.text('Free'), findsOneWidget);
      expect(
        find.textContaining(
          RegExp(r'^Last played by Tess, today, .*\. "Bridge is done"$'),
        ),
        findsOneWidget,
      );
      expect(find.text('Mako has it'), findsOneWidget);
      expect(find.text('No save yet'), findsOneWidget);
      expect(find.text('Take it'), findsOneWidget);
      expect(find.text('Start it'), findsOneWidget);
    });

    testDesktop('nothing for someone who sees none', (tester) async {
      it.api.shelf.canEdit = false;
      worlds.all.clear();
      await openGame(tester);
      expect(find.text('Shared worlds'), findsNothing);
    });

    testDesktop('the time and no buttons without a connection', (tester) async {
      give(winter);
      await openGame(tester);
      it.live.drop();
      await tester.pump(const Duration(seconds: 20));
      expect(find.textContaining('Connecting again'), findsWidgets);
      expect(find.text('Take it'), findsNothing);
    });

    testDesktop('another computer of the same person', (tester) async {
      give(winter);
      worlds.takenBy(winter, 'ann', 'Ann');
      await openGame(tester);
      expect(find.text('You have it on another computer'), findsOneWidget);
      expect(find.text('Give it back…'), findsNothing);
      await menu(tester, 'The long winter', 'Give it back without a new save…');
      await tapOn(tester, find.text('Give it back'));
      expect(winter.taken, isNull);
      expect(find.text('Free'), findsOneWidget);
    });
  });

  group('taking one', () {
    testDesktop('says whose save it is and what is in the folder', (
      tester,
    ) async {
      give(winter);
      File(p.join(folder, 'old.dat')).writeAsStringSync('mine');
      await openGame(tester);
      await tapOn(tester, find.text('Take it'));
      expect(find.text('This save was made by Tess'), findsOneWidget);
      expect(find.textContaining('could still harm the game'), findsOneWidget);
      expect(button(tester, 'Take it', last: true).onPressed, isNull);
      // Enter does nothing that someone did not read.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(TakeWindow), findsNothing);
      await tapOn(tester, find.text('Take it'));
      await tapOn(tester, find.text('Choose…'));
      await wait(tester, find.text('1 file is in this folder now'));
      expect(find.textContaining(places.home.path), findsNothing);
      await tapOn(tester, find.text('Take it').last);
      await wait(tester, find.text('You have it'));
      expect(File(p.join(folder, 'level.dat')).readAsStringSync(), 'from tess');
      await tapOn(tester, find.text('Open the folder'));
      expect(places.opened, [folder]);
    });

    testDesktop('starts at once when nothing is new', (tester) async {
      give(winter);
      await openGame(tester);
      await take(tester);
      await tapOn(tester, find.text('Give it back…'));
      await wait(tester, find.text('Nothing has changed'));
      await tapOn(tester, find.text('Give it back as it was'));
      await wait(tester, find.text('Free'));
      await tapOn(tester, find.text('Take it'));
      expect(find.byType(TakeWindow), findsNothing);
      await wait(tester, find.text('You have it'));
      // Someone new has to be seen first.
      winter.taken = null;
      give(winter, by: 'mako');
      it.live.push({'type': 'shelf_changed', 'server_id': 's1'});
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Take it'));
      await wait(tester, find.text('This save was made by Mako'));
    });

    testDesktop('a folder that is not for a world is refused', (tester) async {
      give(winter);
      await openGame(tester);
      places.picked = places.home.path;
      await tapOn(tester, find.text('Take it'));
      await tapOn(tester, find.text('Choose…'));
      await wait(
        tester,
        find.textContaining('Pick the folder of this one world.'),
      );
      expect(button(tester, 'Take it', last: true).onPressed, isNull);
    });

    testDesktop('a bad save is explained, with a way to older ones', (
      tester,
    ) async {
      give(winter);
      worlds.give(winter, zip([ZipEntry('../out')]));
      await openGame(tester);
      await tapOn(tester, find.text('Take it'));
      await tapOn(tester, find.text('Choose…'));
      await wait(tester, find.text('…/games/saves/winter'));
      await tapOn(tester, find.text('Take it').last);
      await wait(tester, find.text('Null9 did not unpack this save'));
      expect(find.textContaining('landed outside your folder'), findsOneWidget);
      expect(find.text('Free'), findsOneWidget);
      await tapOn(tester, find.text('Look at older saves'));
      expect(find.text('Saves of The long winter'), findsOneWidget);
    });

    testDesktop('someone who was faster is named', (tester) async {
      give(winter);
      await openGame(tester);
      await tapOn(tester, find.text('Take it'));
      await tapOn(tester, find.text('Choose…'));
      await wait(tester, find.text('…/games/saves/winter'));
      worlds.takenBy(winter, 'mako', 'Mako');
      await tapOn(tester, find.text('Take it').last);
      await wait(tester, find.text('Mako was faster'));
      expect(find.text('Mako has it'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Close').last);
      expect(find.text('Mako was faster'), findsNothing);
    });
  });

  group('giving it back', () {
    testDesktop('shows what goes, to whom, and sends it', (tester) async {
      winter.roleIds = ['lead'];
      give(winter);
      await openGame(tester);
      await take(tester);
      File(p.join(folder, 'level.dat')).writeAsStringSync('played');
      await tapOn(tester, find.text('Give it back…'));
      await wait(tester, find.textContaining('6 bytes in 1 file'));
      expect(find.text('Close the game first'), findsOneWidget);
      expect(
        find.text(
          '6 people can take and download all of it: Lead and whoever may edit '
          'the shelf. Whoever runs this server can read it too.',
        ),
        findsOneWidget,
      );
      await tapOn(tester, find.text('Look'));
      expect(find.text('level.dat'), findsOneWidget);
      await tapOn(tester, find.text('Close').last);
      await tester.enterText(
        field('What happened, if you like'),
        'Nuclear power works now',
      );
      await tapOn(tester, find.text('Give it back'));
      await wait(tester, find.text('Free'));
      expect(winter.saves.first.words, 'Nuclear power works now');
      expect(find.textContaining('"Nuclear power works now"'), findsOneWidget);
    });

    testDesktop('a released one can become a copy, and says whose goes', (
      tester,
    ) async {
      give(winter);
      await openGame(tester);
      await take(tester);
      for (var i = 0; i < 5; i++) {
        worlds.give(
          winter,
          zip([ZipEntry('copy $i')]),
          by: 'vee',
          name: 'Vee',
          isCopy: true,
        );
      }
      File(p.join(folder, 'level.dat')).writeAsStringSync('played');
      winter
        ..taken = null
        ..released = (byName: 'Vee', at: DateTime.now());
      it.live.push({'type': 'shelf_changed', 'server_id': 's1'});
      await tester.pumpAndSettle();
      expect(find.text('Vee released it'), findsOneWidget);
      await tapOn(tester, find.text('Keep mine as a copy…'));
      await wait(tester, find.textContaining("Vee's copy from today"));
      await tapOn(tester, find.text('Keep mine'));
      await wait(tester, find.text('Free'));
      expect(winter.copies.first.madeBy, 'ann');
    });

    testDesktop('a folder that is gone is said', (tester) async {
      give(winter);
      await openGame(tester);
      await take(tester);
      Directory(folder).renameSync(places.folder('renamed'));
      it.live.push({'type': 'shelf_changed', 'server_id': 's1'});
      await tester.pumpAndSettle();
      expect(find.text('Its folder is gone'), findsOneWidget);
      places.picked = places.folder('renamed');
      await tapOn(tester, find.text('Choose the folder…'));
      await wait(tester, find.text('You have it'));
    });
  });

  group('the saves', () {
    testDesktop('stand with the copies, and an older one can come back', (
      tester,
    ) async {
      worlds.give(
        winter,
        zip([ZipEntry('a')]),
        at: DateTime(2026, 12, 20, 22, 5),
        words: 'Started the bridge',
      );
      give(winter, by: 'mako');
      worlds.give(
        winter,
        zip([ZipEntry('b')]),
        by: 'vee',
        name: 'Vee',
        isCopy: true,
        buildsOn: winter.saves.last.id,
      );
      await openGame(tester);
      await menu(tester, 'The long winter', 'Saves');
      expect(find.textContaining('Newest: today'), findsOneWidget);
      expect(find.textContaining('"Started the bridge"'), findsOneWidget);
      expect(find.text('Copies'), findsOneWidget);
      expect(
        find.textContaining('It goes back to 20 December'),
        findsOneWidget,
      );
      await tapOn(
        tester,
        find.byTooltip(RegExp('More for the save from 20 December')),
      );
      await tapOn(tester, find.text('Make it the newest…'));
      expect(
        find.textContaining('The newer one stays in the list.'),
        findsOneWidget,
      );
      await tapOn(tester, find.text('Make it the newest'));
      expect(winter.saves.first.words, 'Started the bridge');
    });

    testDesktop('a copy pushes out one save, but not the last of the others', (
      tester,
    ) async {
      for (final by in ['vee', 'mako', 'mako', 'mako', 'mako', 'mako']) {
        worlds.give(winter, zip([ZipEntry('a')]), by: by, name: by);
      }
      expect(winter.saves, hasLength(6));
      worlds.give(
        winter,
        zip([ZipEntry('b')]),
        by: 'mako',
        name: 'Mako',
        isCopy: true,
      );
      final goes = winter.saves[4].id;
      await openGame(tester);
      await menu(tester, 'The long winter', 'Saves');
      await tapOn(tester, find.byTooltip(RegExp('More for the save')).last);
      await tapOn(tester, find.text('Make it the newest…'));
      expect(find.textContaining("Mako's save from today"), findsOneWidget);
      await tapOn(tester, find.text('Make it the newest'));
      expect(winter.saves.map((save) => save.id), isNot(contains(goes)));
      expect(winter.saves.last.madeBy, 'vee');
    });

    testDesktop('can not change while someone has the world', (tester) async {
      give(winter);
      give(winter);
      worlds.takenBy(winter, 'mako', 'Mako');
      await openGame(tester);
      await menu(tester, 'The long winter', 'Saves');
      await tapOn(tester, find.byTooltip(RegExp('More for the save')).last);
      final row = find.text('Make it the newest: Mako has it');
      expect(
        tester
            .widget<MenuItemButton>(
              find.ancestor(of: row, matching: find.byType(MenuItemButton)),
            )
            .onPressed,
        isNull,
      );
    });
  });

  group('whoever edits the shelf', () {
    testDesktop('adds a world with its first save', (tester) async {
      File(p.join(folder, 'level.dat')).writeAsStringSync('first');
      await openGame(tester);
      await tapOn(tester, find.byTooltip('Add a shared world'));
      await tester.enterText(field('Name'), 'Desert');
      await tapOn(tester, find.text('Choose…'));
      await wait(tester, find.textContaining('goes to the server now'));
      await tapOn(tester, find.text('Add it'));
      await wait(tester, find.textContaining('Last played by you'));
      expect(worlds.all.last.saves.single.madeBy, 'ann');
      expect(worlds.all.last.taken, isNull);
    });

    testDesktop('releases, renames and deletes one', (tester) async {
      give(winter);
      worlds.takenBy(winter, 'mako', 'Mako');
      await openGame(tester);
      await menu(tester, 'The long winter', 'Release…');
      expect(find.textContaining('What Mako gives back later'), findsOneWidget);
      await tapOn(tester, find.text('Release it'));
      expect(winter.taken, isNull);
      await menu(tester, 'The long winter', 'Name');
      await tester.enterText(field('Name'), 'Winter');
      await tapOn(tester, find.text('Save'));
      expect(find.text('Winter'), findsOneWidget);
      await menu(tester, 'Winter', 'Delete…');
      expect(find.textContaining('Its 1 save'), findsOneWidget);
      await tapOn(tester, find.text('Delete it'));
      expect(find.text('Shared worlds'), findsNothing);
    });

    testDesktop('hears which worlds go with a game', (tester) async {
      give(winter);
      await openGame(tester);
      await menu(tester, 'Factorio', 'Take off the shelf…');
      expect(
        find.textContaining('deleted from the server now: The long winter.'),
        findsOneWidget,
      );
      await tapOn(tester, find.text('Take it off'));
      expect(factorio.isOff, isTrue);
    });
  });

  testWidgets('a phone shows who has it, and where the rest is', (
    tester,
  ) async {
    it.worldPlaces = null;
    give(winter);
    worlds.takenBy(winter, 'ann', 'Ann');
    await openGame(tester, size: phone);
    expect(find.text('You have it'), findsOneWidget);
    expect(find.textContaining('on your computer, since'), findsOneWidget);
    expect(find.textContaining('works in Null9 on a computer'), findsOneWidget);
    await menu(tester, 'The long winter', 'Saves');
    expect(find.textContaining('Newest: today'), findsOneWidget);
    expect(find.byTooltip(RegExp('More for the save')), findsNothing);
  });

  test('words', () {
    expect(
      shownFolder('/home/ann/.factorio/saves/winter', separator: '/'),
      '…/.factorio/saves/winter',
    );
    expect(shownFolder(r'C:\', separator: r'\'), r'C:\');
    expect(movedText(24000000, 38000000), '24 of 38 MB');
    expect(movedText(900, 38000000), '900 bytes of 38 MB');
    expect(const ApiException(ApiProblem.offline, 'x').isPassing, isTrue);
    expect(mostSaves, 5);
  });
}

FilledButton button(WidgetTester tester, String text, {bool last = false}) {
  final found = find.ancestor(
    of: find.text(text),
    matching: find.bySubtype<FilledButton>(),
  );
  return tester.widget<FilledButton>(last ? found.last : found);
}
