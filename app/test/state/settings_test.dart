import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/profiles/picture_format.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/half_of_day.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/theme_picture.dart';

import '../fake_settings_store.dart';

/// Another program can have the pictures open.
class _BusyStore extends FakeSettingsStore {
  bool isBusy = false;

  @override
  Future<Uint8List?> loadPicture(String id) async =>
      isBusy ? null : await super.loadPicture(id);
}

void main() {
  final ember = Look.readyMade[2];
  final mine = ember.copyWith(name: 'Mine', corners: Corners.square);

  test('come back after a restart', () async {
    final store = FakeSettingsStore();
    Settings(store)
      ..look = ember
      ..saveTheme(mine)
      ..setChoice('updates.check', false);
    await pumpEventQueue();
    final again = Settings(store);
    await again.load();
    expect(again.look, ember);
    expect(again.themes, [mine]);
    expect(again.choice<bool>('updates.check'), isFalse);
    expect(again.choice<String>('updates.check'), isNull);
    expect(again.choice<bool>('other'), isNull);
  });

  test('keep the pictures of themes apart, and drop the unused', () async {
    ThemePicture picture(int light) => ThemePicture.check(
      writeBackdrop(Uint8List.fromList(List.filled(4, light)), 1, 1, bits: 0),
    )!;
    final (one, two) = (picture(10), picture(20));
    final store = FakeSettingsStore();
    final settings = Settings(store)
      ..saveTheme(mine)
      ..saveTheme(ember.copyWith(name: 'One', picture: one))
      ..look = mine.copyWith(picture: two);
    await pumpEventQueue();
    expect(store.pictures.keys, unorderedEquals([one.id, two.id]));
    expect(store.saved, isNot(contains(base64Encode(one.png))));

    var again = Settings(store);
    await again.load();
    expect(again.look, settings.look);
    expect(again.themes, settings.themes);

    // One that is gone, or was changed, leaves the rest of its theme.
    store.pictures[one.id] = two.png;
    again = Settings(store);
    await again.load();
    expect(again.themes, [mine, ember.copyWith(name: 'One')]);
    expect(again.look, settings.look);
    expect(store.pictures.keys, [two.id]);
  });

  test('keep a picture that could not be read this time', () async {
    final picture = ThemePicture.check(
      writeBackdrop(Uint8List.fromList(List.filled(4, 9)), 1, 1, bits: 0),
    )!;
    final store = _BusyStore();
    final pictured = mine.copyWith(picture: picture);
    Settings(store).look = pictured;
    await pumpEventQueue();

    store.isBusy = true;
    final without = Settings(store);
    await without.load();
    expect(without.look, mine);
    // Any change writes the settings again.
    without.saveTheme(ember);
    await pumpEventQueue();

    store.isBusy = false;
    final again = Settings(store);
    await again.load();
    expect(again.look, pictured);
  });

  test('look for a picture only by an id of our own', () async {
    final store = FakeSettingsStore();
    Settings(store).look = mine;
    await pumpEventQueue();
    final json = jsonDecode(store.saved!) as Map<String, dynamic>;
    for (final bad in ['../../secret', 5, null]) {
      store.saved = jsonEncode({
        ...json,
        'pictures': [bad],
      });
      final settings = Settings(store);
      await settings.load();
      expect(settings.look, mine);
    }
  });

  test('start as new when the file is damaged', () async {
    for (final text in ['', '{', '[]', '{"look": 1, "themes": {}}']) {
      final settings = Settings(FakeSettingsStore(text));
      await settings.load();
      expect(settings.look, Look.standard);
      expect(settings.themes, isEmpty);
    }
  });

  test('keep what is good next to what is damaged', () async {
    final store = FakeSettingsStore();
    Settings(store).saveTheme(mine);
    await pumpEventQueue();
    final json = jsonDecode(store.saved!) as Map<String, dynamic>;
    json['look'] = 'gone';
    (json['themes'] as List).insert(0, {'name': 'broken'});
    store.saved = jsonEncode(json);
    final settings = Settings(store);
    await settings.load();
    expect(settings.look, Look.standard);
    expect(settings.themes, [mine]);
  });

  test('replace a theme with the same name, and delete one', () {
    final settings = Settings(FakeSettingsStore())
      ..saveTheme(mine)
      ..saveTheme(ember)
      ..saveTheme(mine.copyWith(side: ListSide.right));
    expect(
      [for (final theme in settings.themes) theme.name],
      ['Ember', 'Mine'],
    );
    settings.deleteTheme(ember);
    expect(settings.themes.single.side, ListSide.right);
  });

  test('save the newest of many quick changes', () async {
    final store = FakeSettingsStore();
    final settings = Settings(store);
    for (var n = 0; n < 50; n++) {
      settings.setChoice('n', n);
    }
    await pumpEventQueue();
    expect(store.saves, 2);
    expect(store.saved, contains('"n":49'));
  });

  test('show what is coming only in a test version', () async {
    final store = FakeSettingsStore();
    final settings = Settings(store)..isTestVersion = true;
    expect(settings.triesNext, isFalse);
    var changes = 0;
    settings.addListener(() => changes++);
    settings.triesNext = true;
    expect((settings.triesNext, changes), (true, 1));
    await pumpEventQueue();

    // The next start of a test version, and then a stable one with the same settings.
    final again = Settings(store);
    await again.load();
    expect(again.triesNext, isFalse);
    again.isTestVersion = true;
    expect(again.triesNext, isTrue);
    final stable = Settings(store);
    await stable.load();
    stable.triesNext = true;
    expect(stable.triesNext, isFalse);
  });

  test('a choice for now hides the normal one, and is never kept', () async {
    final store = FakeSettingsStore();
    final settings = Settings(store)
      ..setChoice('a', 1)
      ..setChoice('b', 2);
    await pumpEventQueue();
    final kept = store.saved;
    var changes = 0;
    settings.addListener(() => changes++);

    settings.choicesForNow = {'a': 10, 'b': 20};
    expect((settings.choice<int>('a'), settings.choice<int>('b')), (10, 20));
    expect(changes, 1);
    await pumpEventQueue();
    expect(store.saved, kept);

    // What the person chooses meanwhile counts at once, and stays.
    settings.setChoice('b', 3);
    expect(settings.choice<int>('b'), 3);
    await pumpEventQueue();
    expect(store.saved, isNot(contains('10')));
    settings.choicesForNow = const {};
    expect((settings.choice<int>('a'), settings.choice<int>('b')), (1, 3));
  });

  test('dropping choices drops those for now too', () {
    final settings = Settings(FakeSettingsStore())
      ..choicesForNow = {'volume.ben': 0.5, 'other': 1}
      ..dropChoices('volume.');
    expect(settings.choice<num>('volume.ben'), isNull);
    expect(settings.choice<num>('other'), 1);
  });

  test('show what comes later only in a test version', () async {
    final store = FakeSettingsStore();
    final settings = Settings(store)..isTestVersion = true;
    expect(settings.triesLater, isFalse);
    var changes = 0;
    settings.addListener(() => changes++);
    settings.triesLater = true;
    expect((settings.triesLater, changes), (true, 1));
    await pumpEventQueue();

    // The next start of a test version, and then a stable one with the same settings.
    final again = Settings(store);
    await again.load();
    expect(again.triesLater, isFalse);
    again.isTestVersion = true;
    expect(again.triesLater, isTrue);
    final stable = Settings(store);
    await stable.load();
    stable.triesLater = true;
    expect(stable.triesLater, isFalse);
  });

  test('keep the two switches for what is coming apart', () {
    final settings = Settings(FakeSettingsStore())..isTestVersion = true;
    for (final (next, later) in [
      (false, true),
      (true, true),
      (true, false),
      (false, false),
    ]) {
      settings
        ..triesNext = next
        ..triesLater = later;
      expect((settings.triesNext, settings.triesLater), (next, later));
    }
  });

  group('a theme for the day and one for the night', () {
    late FakeSettingsStore store;
    late Settings settings;
    setUp(() {
      store = FakeSettingsStore();
      settings = Settings(store)
        ..isTestVersion = true
        ..triesLater = true;
    });
    Look at(HalfOfDay half) => settings.themeFor(half);
    Future<Settings> again() async {
      await pumpEventQueue();
      final again = Settings(store)..isTestVersion = true;
      await again.load();
      return again;
    }

    test('start with the theme in use, where it fits', () {
      expect(settings.followsDay, isFalse);
      settings
        ..look = ember
        ..followsDay = true;
      expect(at(HalfOfDay.night), ember);
      expect(at(HalfOfDay.day), Look.light);

      final bright = Settings(FakeSettingsStore())
        ..isTestVersion = true
        ..triesLater = true
        ..look = Look.light
        ..followsDay = true;
      expect(bright.themeFor(HalfOfDay.day), Look.light);
      expect(bright.themeFor(HalfOfDay.night), Look.standard);
    });

    test('are only there with the switch for what comes later', () {
      settings
        ..followsDay = true
        ..half = HalfOfDay.day;
      expect(settings.shownLook, Look.light);
      settings.triesLater = false;
      expect(settings.followsDay, isFalse);
      expect(settings.shownLook, Look.standard);
      settings
        ..triesLater = true
        ..isTestVersion = false;
      expect(settings.followsDay, isFalse);
    });

    test('leave the one theme alone, and are kept while they are off', () {
      settings
        ..followsDay = true
        ..setThemeFor(HalfOfDay.night, ember)
        ..half = HalfOfDay.night;
      expect(settings.shownLook, ember);
      expect(settings.look, Look.standard);
      settings.followsDay = false;
      expect(settings.shownLook, Look.standard);
      settings.followsDay = true;
      expect(settings.shownLook, ember);
    });

    test('have the layout of the day', () {
      final layout = Look.standard.copyWith(
        name: 'My theme',
        side: ListSide.right,
        spacing: Spacing.roomy,
        textSize: TextSize.large,
      );
      settings
        ..look = layout
        ..followsDay = true;
      expect(at(HalfOfDay.day).side, ListSide.right);
      settings.setThemeFor(HalfOfDay.night, ember);
      for (final half in HalfOfDay.values) {
        settings.half = half;
        final Look(:side, :spacing, :textSize) = settings.shownLook;
        expect(
          (side, spacing, textSize),
          (ListSide.right, Spacing.roomy, TextSize.large),
        );
      }
      expect(settings.shownLook.background, ember.background);
      expect(settings.shownLook.corners, ember.corners);
    });

    test('stay after a restart', () async {
      settings
        ..followsDay = true
        ..dayFollowsSystem = false
        ..setThemeFor(HalfOfDay.night, ember);
      expect(settings.setDayTimes(day: 390, night: 1290), isTrue);
      final next = await again();
      expect(next.followsDay, isTrue);
      expect(next.dayFollowsSystem, isFalse);
      expect((next.dayFrom, next.nightFrom), (390, 1290));
      expect(next.themeFor(HalfOfDay.day), Look.light);
      expect(next.themeFor(HalfOfDay.night), ember);
    });

    test('keep a picture that no other theme has', () async {
      final picture = ThemePicture.check(
        writeBackdrop(Uint8List.fromList(List.filled(4, 9)), 1, 1, bits: 0),
      )!;
      settings
        ..followsDay = true
        ..setThemeFor(HalfOfDay.night, ember.copyWith(picture: picture));
      expect(settings.shownLook.picture, isNull);
      settings.half = HalfOfDay.night;
      expect(settings.shownLook.picture, picture);
      final next = await again();
      expect(next.themeFor(HalfOfDay.night).picture, picture);
      expect(next.themeFor(HalfOfDay.day).picture, isNull);
      expect(store.pictures, hasLength(1));
    });

    test('get a ready-made one for one that is deleted', () {
      final own = ember.copyWith(name: 'Mine');
      settings
        ..followsDay = true
        ..saveTheme(own)
        ..setThemeFor(HalfOfDay.day, own)
        ..setThemeFor(HalfOfDay.night, own)
        ..deleteTheme(own);
      expect(at(HalfOfDay.day), Look.light);
      expect(at(HalfOfDay.night), Look.standard);
    });

    test('do not change at times that make no sense', () {
      expect((settings.dayFrom, settings.nightFrom), (480, 1200));
      expect(settings.setDayTimes(day: 420, night: 1200), isTrue);
      for (final (day, night) in [(600, 600), (-1, 600), (600, 1440)]) {
        expect(settings.setDayTimes(day: day, night: night), isFalse);
      }
      expect((settings.dayFrom, settings.nightFrom), (420, 1200));
      // Such as from a damaged file.
      settings.setChoice('look.night.from', 420);
      expect((settings.dayFrom, settings.nightFrom), (480, 1200));
    });
  });

  test('say when they could not be kept', () async {
    final store = FakeSettingsStore()..isBroken = true;
    final settings = Settings(store)..look = ember;
    await pumpEventQueue();
    expect(settings.hasFailed, isTrue);
    store.isBroken = false;
    settings.look = mine;
    await pumpEventQueue();
    expect(settings.hasFailed, isFalse);
  });

  group('from a version with roomy themes', () {
    Future<Look> after(Look look) async {
      final store = FakeSettingsStore();
      Settings(store).look = look;
      await pumpEventQueue();
      final again = Settings(store);
      await again.load();
      return again.look;
    }

    test('give a ready-made theme the new spacing', () async {
      expect(await after(ember.copyWith(spacing: Spacing.roomy)), ember);
    });

    test('keep a spacing that someone chose', () async {
      final chosen = ember.copyWith(name: 'My theme', spacing: Spacing.roomy);
      expect(await after(chosen), chosen);
    });
  });

  test('live in one file', () async {
    final folder = await Directory.systemTemp.createTemp('settings');
    addTearDown(() => folder.delete(recursive: true));
    final store = FileSettingsStore(
      () async => Directory('${folder.path}/new'),
    );
    expect(await store.load(), isNull);
    expect(await store.save('one'), isTrue);
    expect(await store.save('two'), isTrue);
    expect(await store.load(), 'two');
    expect(Directory('${folder.path}/new').listSync(), hasLength(1));
    final nowhere = FileSettingsStore(
      () async => throw const FileSystemException(),
    );
    expect(await nowhere.load(), isNull);
    expect(await nowhere.save('x'), isFalse);
  });
}
