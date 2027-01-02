import 'dart:typed_data';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/channel_backgrounds/background.dart';
import 'package:null9/channel_backgrounds/background_view.dart';
import 'package:null9/profiles/picture_format.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/theme/backdrop.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/seasons/season.dart';
import 'package:null9/seasons/season_art.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/theme/theme_picture.dart';

import '../permissions/open_app.dart';

const city = ChannelBackground.scene(Scene.city);
const picture = ChannelBackground.picture('p1');

/// The usual server, where the channel "netcode" has [background].
ServerDetails serverShowing(
  ChannelBackground? background, {
  Set<String> held = all,
  bool knows = true,
}) {
  final server = serverWith(held: held);
  return server.withChannels([
    for (final channel in server.channels)
      if (channel.id == 'netcode')
        Channel(
          id: 'netcode',
          name: 'netcode',
          kind: ChannelKind.text,
          permissions: held,
          background: background,
          hasBackgrounds: knows,
        )
      else
        channel,
  ]);
}

Uint8List png([int red = 200]) => writeBackdrop(
  Uint8List.fromList([
    for (var n = 0; n < 16; n++) ...[red, 90, 40, 255],
  ]),
  4,
  4,
  bits: 0,
);

/// What stands behind the open channel. Null for the person's own backdrop.
Look? shown(WidgetTester tester) {
  final art = find.descendant(
    of: find.byType(ChannelBackgroundView),
    matching: find.byType(BackdropArt),
  );
  return art.evaluate().isEmpty
      ? null
      : tester.widget<BackdropArt>(art).palette.look;
}

/// A picture is unpacked beside the thread of the test.
Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
  await tester.pumpAndSettle();
}

Future<void> openMenu(WidgetTester tester, String channel) async {
  await tester.tap(
    find.descendant(of: find.byType(ChannelList), matching: find.text(channel)),
    buttons: kSecondaryButton,
  );
  await tester.pumpAndSettle();
}

void main() {
  late OpenApp app;
  setUp(() {
    app = OpenApp();
    app.settings
      ..isTestVersion = true
      ..triesLater = true;
  });

  Future<void> open(
    WidgetTester tester,
    ChannelBackground? background, {
    Size size = desktop,
  }) async {
    app.api.serverList = [serverShowing(background)];
    await app.open(tester, size: size);
  }

  testDesktop('a drawing takes the place of the own backdrop in its channel', (
    tester,
  ) async {
    app.settings.look = Look.readyMade.firstWhere(
      (look) => look.scene == Scene.waves,
    );
    await open(tester, city);
    expect(shown(tester)!.scene, Scene.city);
    expect(app.settings.look.scene, Scene.waves);
    await tapOn(
      tester,
      find.descendant(
        of: find.byType(ChannelList),
        matching: find.text('roadmap'),
      ),
    );
    expect(shown(tester), isNull);
  });

  testDesktop('a season falls in front of it', (tester) async {
    await open(tester, city);
    // It only falls for people who want motion, and nothing settles then.
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
    app.settings
      ..setFirstDayOf(Season.snow, YearDay.read('01-01')!)
      ..setLastDayOf(Season.snow, YearDay.read('12-31')!)
      ..setSeason(Season.snow, isOn: true);
    await tester.pump();
    await tester.pump();
    final snow = tester.widget<CustomPaint>(
      find.descendant(
        of: find.byType(ChannelBackgroundView),
        matching: find.byWidgetPredicate(
          (widget) => widget is CustomPaint && widget.painter is SeasonPainter,
        ),
      ),
    );
    expect(shown(tester)!.scene, Scene.city);
    expect(
      (snow.painter! as SeasonPainter).colours,
      Palette.of(app.settings.look)
          .behind(scene: Scene.city)
          .seasons[Season.snow],
    );
    app.settings.setSeason(Season.snow, isOn: false);
    await tester.pumpAndSettle();
  });

  testDesktop('a picture is checked, and then shows', (tester) async {
    app.api.backgrounds['p1'] = png();
    await open(tester, picture);
    await settle(tester);
    expect(shown(tester)!.picture, ThemePicture.check(png()));
  });

  for (final (what, file) in [
    ('one that the app would not have made', Uint8List.fromList([1, 2, 3])),
    ('one that is gone', null),
  ]) {
    testDesktop('$what leaves the own backdrop, without a word', (
      tester,
    ) async {
      if (file != null) app.api.backgrounds['p1'] = file;
      await open(tester, picture);
      await settle(tester);
      expect(app.api.log, contains('background p1'));
      expect(shown(tester), isNull);
      expect(find.textContaining('background'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testDesktop('a picture that could not load is tried again the next time', (
    tester,
  ) async {
    await open(tester, picture);
    await settle(tester);
    expect(shown(tester), isNull);
    app.api.backgrounds['p1'] = png();
    Finder inList(String name) => find.descendant(
      of: find.byType(ChannelList),
      matching: find.text(name),
    );
    await tapOn(tester, inList('roadmap'));
    await tapOn(tester, inList('netcode'));
    await settle(tester);
    expect(shown(tester)?.picture, isNotNull);
  });

  testDesktop('a new picture takes the place of the old one', (tester) async {
    app.api.backgrounds.addAll({'p1': png(), 'p2': png(10)});
    await open(tester, picture);
    await settle(tester);
    app.api.serverList = [serverShowing(const ChannelBackground.picture('p2'))];
    await app.session.reload();
    await settle(tester);
    expect(shown(tester)!.picture, ThemePicture.check(png(10)));
    app.api.serverList = [serverShowing(null)];
    await app.session.reload();
    await tester.pumpAndSettle();
    expect(shown(tester), isNull);
  });

  testDesktop('a picture waits for people who load pictures themselves', (
    tester,
  ) async {
    app.settings.setChoice('pictures.load', false);
    app.api.backgrounds['p1'] = png();
    await open(tester, picture);
    await settle(tester);
    expect(app.api.log, isNot(contains('background p1')));
    expect(find.textContaining('has a background picture'), findsOne);
    await tapOn(tester, button('Load it'));
    await settle(tester);
    expect(shown(tester)?.picture, isNotNull);
    expect(find.textContaining('has a background picture'), findsNothing);
  });

  testDesktop('a drawing does not wait, because the app has it', (
    tester,
  ) async {
    app.settings.setChoice('pictures.load', false);
    await open(tester, city);
    expect(shown(tester)?.scene, Scene.city);
    expect(find.text('Load it'), findsNothing);
  });

  testDesktop('a draft stays when the background changes', (tester) async {
    await open(tester, null);
    await tester.enterText(find.byType(EditableText).last, 'Half a thought');
    app.api.serverList = [serverShowing(city)];
    await app.session.reload();
    await tester.pumpAndSettle();
    expect(shown(tester), isNotNull);
    expect(find.text('Half a thought'), findsOne);
  });

  testDesktop('can be hidden in one channel, and taken back', (tester) async {
    await open(tester, city);
    await openMenu(tester, 'netcode');
    await tester.tap(find.text('Hide the background here'));
    await tester.pumpAndSettle();
    expect(shown(tester), isNull);
    expect(find.text('You no longer see the background of netcode.'), findsOne);
    await tapOn(tester, find.text('Undo'));
    expect(shown(tester), isNotNull);
    await openMenu(tester, 'netcode');
    await tester.tap(find.text('Hide the background here'));
    await tester.pumpAndSettle();
    await openMenu(tester, 'netcode');
    await tester.tap(find.text('Show the background here'));
    await tester.pumpAndSettle();
    expect(shown(tester), isNotNull);
    // Nobody is told.
    expect(app.api.log.where((line) => line.contains('background')), isEmpty);
  });

  testDesktop('can be hidden from the name above the messages', (tester) async {
    await open(tester, city);
    await tester.tap(
      find.descendant(
        of: find.byType(ChannelBackgroundView),
        matching: find.text('netcode'),
      ),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hide the background here'));
    await tester.pumpAndSettle();
    expect(shown(tester), isNull);
  });

  testDesktop('a channel without one has nothing to hide', (tester) async {
    await open(tester, null);
    await openMenu(tester, 'netcode');
    expect(find.textContaining('the background here'), findsNothing);
  });

  testDesktop('the page "Look" hides all of them', (tester) async {
    await open(tester, city);
    app.settings.showsBackgrounds = false;
    await tester.pumpAndSettle();
    expect(shown(tester), isNull);
    await openMenu(tester, 'netcode');
    expect(find.textContaining('the background here'), findsNothing);
  });

  testDesktop('does not show without the switch for later things', (
    tester,
  ) async {
    app.settings.triesLater = false;
    await open(tester, city);
    expect(shown(tester), isNull);
  });

  testDesktop('does not show to people who want more contrast', (tester) async {
    await open(tester, picture);
    // The app sets this one at its start, so it changes only now.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(
          disableAnimations: true,
          highContrast: true,
        );
    app.api.serverList = [serverShowing(city)];
    await app.session.reload();
    await tester.pumpAndSettle();
    expect(shown(tester), isNull);
  });

  testWidgets('shows on a phone', (tester) async {
    await open(tester, city, size: phone);
    await tapOn(tester, find.text('netcode'));
    expect(shown(tester)?.scene, Scene.city);
    expect(tester.takeException(), isNull);
  });

  group('what the server says', () {
    Channel read(Object? background, {bool has = true}) => Channel.fromJson({
      'id': 'c',
      'name': 'c',
      'kind': 'text',
      'topic': '',
      'follows_group': false,
      'read_seq': 0,
      'unread': 0,
      'mentions': 0,
      'permissions': <String>[],
      if (has) 'background': background,
    });

    test('is read', () {
      expect(read({'scene': 'city', 'picture': null}).background, city);
      expect(read({'scene': null, 'picture': 'p1'}).background, picture);
      expect(read(null).background, isNull);
      expect(read(null).hasBackgrounds, isTrue);
      expect(read(null, has: false).hasBackgrounds, isFalse);
      expect(
        read({'scene': 'city', 'picture': null}).withRead().background,
        city,
      );
    });

    test('counts as none if this app does not know it', () {
      for (final odd in [
        {'scene': 'volcano', 'picture': null},
        {'scene': 'none', 'picture': null},
        {'scene': 4, 'picture': 5},
        'city',
      ]) {
        expect(read(odd).background, isNull);
      }
    });
  });

  test('text stays readable on any of them, in every theme', () {
    for (final look in Look.readyMade) {
      final own = Palette.of(look, hasSeasons: true);
      for (final changed in [
        for (final scene in Scene.values)
          if (scene != Scene.none) own.behind(scene: scene),
        own.behind(picture: ThemePicture.check(png())),
      ]) {
        expect(changed.main, own.main);
        expect(changed.list, own.list);
        final fronts = [
          changed.text,
          changed.muted,
          changed.warning,
          changed.danger,
          for (final role in const [0xFF2255CC, 0xFF22AA66, 0xFFCC3377])
            changed.roleOnMain(Color(role))!,
        ];
        for (final back in [
          changed.art,
          changed.artAccent,
          for (final colours in changed.seasons.values) ...colours,
        ]) {
          for (final front in fronts) {
            expect(contrast(front, back), greaterThanOrEqualTo(4.5));
          }
        }
      }
    }
  });

  test('refuses a picture by what is in it', () async {
    await expectLater(
      loadBackground(app.api, 'p1'),
      throwsA(isA<ApiException>()),
    );
    app.api.backgrounds['p1'] = Uint8List(40);
    expect(await loadBackground(app.api, 'p1'), isNull);
    app.api.backgrounds['p1'] = png();
    expect(await loadBackground(app.api, 'p1'), isNotNull);
  });
}
