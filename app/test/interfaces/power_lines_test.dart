import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/interfaces/power/power_drawing.dart';
import 'package:null9/interfaces/power/power_look.dart';
import 'package:null9/interfaces/power/power_people.dart';
import 'package:null9/theme/backdrop.dart';
import 'package:null9/interfaces/power/power_interface.dart';
import 'package:null9/interfaces/power/street_view.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/interfaces/scene_people.dart';
import 'package:null9/recording/recording_parts.dart';
import 'package:null9/screens/encryption_sign.dart';
import 'package:null9/screens/voice_view.dart';

import '../permissions/open_app.dart';
import 'scene_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(
    () => Future.wait([for (final font in SceneFont.values) font.load()]),
  );

  late SceneApp it;
  setUp(() => it = SceneApp(powerInterface.id));

  Finder figureOf(String id) => find.byWidgetPredicate(
    (widget) => widget is CallerFigure && widget.caller.id == id,
  );
  final caption = find.byType(PowerCaption);

  /// With movement, which the tests of the app turn off.
  void allowMotion(WidgetTester tester) =>
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures();

  /// The same server with [more] channels.
  void addChannels(List<Channel> more) {
    final base = it.api.serverList.single;
    it.api.serverList = [
      ServerDetails(
        id: base.id,
        name: base.name,
        seq: base.seq,
        ownerId: base.ownerId,
        roles: base.roles,
        permissions: all,
        channels: [...base.channels, ...more],
      ),
    ];
  }

  testDesktop('Only the tag of a line joins, and it says who records', (
    tester,
  ) async {
    await it.open(tester);
    await it.show(tester, {
      'Workshop': {
        'mako': {'recording': true},
      },
      'Raid': {'tess': {}, 'vee': {}},
    });
    expect(find.text('Mako is recording this call. You join muted.'), findsOne);
    expect(find.text('2 voices, connect'), findsOne);
    expect(find.text('Dead air, connect'), findsOne);
    await tester.tap(find.text('Tess'));
    await tester.pumpAndSettle();
    expect(it.calls.joined, isNull);
    await tapOn(tester, button('1 voice, connect'));
    expect(it.session.callChannel!.id, 'Workshop');
    expect(find.text('You are on this line'), findsOne);
    expect(figureOf('mako'), findsOne);
  });

  testDesktop('People, monitors and the light change nothing about the call', (
    tester,
  ) async {
    await it.open(tester);
    await it.joinWorkshop(tester, {'mako': {}, 'tess': {}});
    for (final isMuted in [false, true]) {
      await it.calls.setMuted(isMuted);
      await tester.pumpAndSettle();
      final before = callOf(it);
      final joined = it.calls.joined;
      await tester.tap(figureOf('mako'));
      await tester.pumpAndSettle();
      expect(find.text('Volume for you'), findsOne);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await tapOn(tester, find.byKey(const ValueKey('monitor raids')));
      expect(it.session.channel!.id, 'raids');
      await tapOn(tester, find.byType(LightSwitch));
      it.settings.interface = null;
      await tester.pumpAndSettle();
      it.settings.interface = powerInterface.id;
      await tester.pumpAndSettle();
      expect(callOf(it), before);
      expect(it.calls.joined, same(joined));
    }
  });

  testDesktop('The light stays as it was left', (tester) async {
    await it.open(tester);
    expect(find.text('Night'), findsOne);
    await tapOn(tester, find.byType(LightSwitch));
    expect(find.text('Day'), findsOne);
    it.settings.interface = null;
    await tester.pumpAndSettle();
    it.settings.interface = powerInterface.id;
    await tester.pumpAndSettle();
    expect(find.text('Day'), findsOne);
  });

  for (final size in sceneSizes) {
    testDesktop('The light follows the day if the themes do at $size', (
      tester,
    ) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await it.open(tester, size: size);
      StreetLook light() =>
          tester.widget<StreetView>(find.byType(StreetView)).look;
      expect(light(), StreetLook.night);
      it.settings
        ..isTestVersion = true
        ..triesLater = true
        ..followsDay = true;
      await tester.pumpAndSettle();
      expect(light(), StreetLook.day);
      expect(find.byType(LightSwitch), findsNothing);
      it.settings.followsDay = false;
      await tester.pumpAndSettle();
      expect(light(), StreetLook.night);
    });
  }

  for (final size in sceneSizes) {
    testDesktop('A full call hides no warning at $size', (tester) async {
      await it.open(tester, size: size);
      await it.joinWorkshop(tester, {
        for (var n = 0; n < 30; n++) 'p$n': {if (n == 29) 'recording': true},
        'tess': {'muted': true},
      });
      it.connect(
        [
          for (var n = 0; n < 30; n++)
            personOf('p$n', isEncrypted: n != 28, isTalking: n == 27),
        ],
        overdue: {'p28:1'},
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(EncryptionSign).hitTestable(), findsOne);
      for (final id in ['p29', 'p28', 'p27']) {
        expect(figureOf(id).hitTestable(), findsOne, reason: id);
      }
      expect(
        find.descendant(
          of: figureOf('p27'),
          matching: find.byType(TalkingSign),
        ),
        findsOne,
      );
      expect(
        find.text('Person number 29 is recording this call.').hitTestable(),
        findsOne,
      );
      expect(
        find.textContaining(RegExp('^and .* more')).hitTestable(),
        findsOne,
      );
    });
  }

  testDesktop('A call that is not private says so', (tester) async {
    await it.open(tester, size: sceneSizes.first);
    await it.joinWorkshop(tester, {'mako': {}});
    expect(find.text('Encrypted').hitTestable(), findsOne);
    it.connect([personOf('mako')], notPrivate: NotPrivate.agreeing);
    await tester.pumpAndSettle();
    expect(find.text('Encrypted'), findsNothing);
    expect(find.byType(EncryptionSign).hitTestable(), findsOne);
  });

  testDesktop('Blocked sound shows before a recording, also without keys', (
    tester,
  ) async {
    await it.open(tester);
    await it.joinWorkshop(tester, {
      'mako': {'recording': true},
      'tess': {},
    });
    it.connect(
      [
        const CallPerson(
          id: 'mako:1',
          name: 'mako',
          isMe: false,
          isMuted: false,
          isEncrypted: false,
        ),
        personOf('tess'),
      ],
      overdue: {'mako:1'},
    );
    await tester.pumpAndSettle();
    double leftOf(IconData icon) => tester
        .getCenter(
          find.descendant(of: figureOf('mako'), matching: find.byIcon(icon)),
        )
        .dx;
    expect(
      leftOf(Icons.warning_amber_rounded),
      lessThan(leftOf(recordingIcon)),
    );
  });

  testDesktop('Whoever shares a screen has a sign, and a way to watch it', (
    tester,
  ) async {
    await it.open(tester);
    await it.joinWorkshop(tester, {
      'mako': {
        'sharing_screen': true,
        'watch_groups': ['g1'],
      },
      'tess': {},
    });
    final sign = find.byIcon(Icons.monitor);
    expect(find.descendant(of: figureOf('mako'), matching: sign), findsOne);
    expect(find.descendant(of: figureOf('tess'), matching: sign), findsNothing);
    await tapOn(tester, button("Watch Mako's screen"));
    expect(it.calls.watching.asked, ['watch Workshop mako']);
  });

  testDesktop('The reflection has no mouth while this person is muted', (
    tester,
  ) async {
    await it.open(tester);
    await it.joinWorkshop(tester, {'mako': {}});
    bool hasMouth() => tester
        .widgetList<StillScene>(find.byType(StillScene))
        .map((scene) => scene.painter)
        .whereType<CharacterPainter>()
        .singleWhere((painter) => painter.look == CharacterLook.reflection)
        .hasMouth;
    expect(hasMouth(), isTrue);
    await it.calls.setMuted(true);
    await tester.pumpAndSettle();
    expect(hasMouth(), isFalse);
  });

  testDesktop('A mute by a moderator shows on the figure', (tester) async {
    final semantics = tester.ensureSemantics();
    await it.open(tester);
    await it.joinWorkshop(tester, {
      'mako': {'muted': true},
      'tess': {},
    });
    expect(find.bySemanticsLabel('Mako. Muted by a moderator'), findsOne);
    semantics.dispose();
  });

  for (final isMutedHere in [false, true]) {
    final whose = isMutedHere
        ? 'A mute by a moderator is'
        : 'An own mute is not';
    testDesktop('$whose red on the key', (tester) async {
      it.api.serverList = [
        it.api.serverList.single.withChannels([
          Channel(
            id: 'Workshop',
            name: 'Workshop',
            kind: ChannelKind.voice,
            permissions: all,
            isMutedHere: isMutedHere,
          ),
        ]),
      ];
      await it.open(tester);
      await it.joinWorkshop(tester, {'mako': {}});
      await it.calls.setMuted(true);
      await tester.pumpAndSettle();
      final key = tester.widget<Text>(
        find.text(isMutedHere ? 'Muted' : 'Unmute'),
      );
      expect(key.style!.color == PowerLook.desk.listDanger, isMutedHere);
    });
  }

  testDesktop('A new line begins with a caption that is in nobody\'s way', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await it.open(tester);
    allowMotion(tester);
    expect(caption, findsNothing);
    await it.session.joinCall(it.channel('Raid'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(caption, findsOne);
    final words = tester.widget<PowerCaption>(caption).words;
    expect(find.text(words), findsOne);
    expect(find.bySemanticsLabel(words), findsNothing);
    // It lets clicks through to what lies under it.
    expect(button('Dead air, connect').first.hitTestable(), findsOne);
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump();
    expect(caption, findsNothing);
    await tester.pumpWidget(const SizedBox());
    semantics.dispose();
  });

  testDesktop('No caption with less motion', (tester) async {
    await it.open(tester);
    await it.session.joinCall(it.channel('Raid'));
    await tester.pump();
    expect(caption, findsNothing);
    await tester.pumpAndSettle();
  });

  testDesktop('No caption over a warning about someone', (tester) async {
    await it.open(tester);
    await it.show(tester, {
      'Raid': {
        'mako': {'recording': true},
      },
    });
    allowMotion(tester);
    await it.session.joinCall(it.channel('Raid'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(caption, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testDesktop('Lines without a place are in a menu that joins none', (
    tester,
  ) async {
    addChannels([
      for (var n = 0; n < 20; n++)
        Channel(
          id: 'far$n',
          name: 'Far $n',
          kind: ChannelKind.voice,
          permissions: all,
        ),
    ]);
    await it.open(tester);
    await it.show(tester, {
      'far18': {'mako': {}},
    });
    expect(find.text('Far 18').hitTestable(), findsOne);
    expect(find.text('Far 17'), findsNothing);
    await tester.tap(find.text('All 23 lines'));
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Far 17, empty'));
    expect(find.byType(VoiceView), findsOne);
    expect(it.calls.joined, isNull);
  });

  for (final (size, text) in [
    (sceneSizes.first, 1.0),
    (sceneSizes.first, 1.5),
    (sceneSizes.first, 2.0),
    (desktop, 1.0),
    (desktop, 2.0),
  ]) {
    testDesktop('No tag covers the eyes in the glass at $size, text $text', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addChannels([
        for (var n = 0; n < 20; n++)
          Channel(
            id: 'far$n',
            name: 'Far $n',
            kind: ChannelKind.voice,
            permissions: all,
          ),
      ]);
      await it.open(tester, size: size);
      for (final isIn in [false, true]) {
        if (isIn) await it.joinWorkshop(tester, {'mako': {}});
        final glass = find.byWidgetPredicate(
          (widget) =>
              widget is StillScene &&
              widget.painter is CharacterPainter &&
              (widget.painter as CharacterPainter).look ==
                  CharacterLook.reflection,
        );
        if (glass.evaluate().isEmpty) continue;
        final place = tester.getRect(glass);
        // They begin 82 below the top of the drawing.
        final eyes =
            place.top + place.height * 82 / CharacterPainter.box.height;
        final lowest = tester.getRect(button('All 23 lines')).bottom;
        expect(lowest, lessThan(eyes));
      }
    });
  }

  testDesktop('Unread channels get a monitor first', (tester) async {
    addChannels([
      for (var n = 0; n < 40; n++)
        Channel(
          id: 'text$n',
          name: 'text$n',
          kind: ChannelKind.text,
          permissions: all,
          unread: n == 39 ? 7 : 0,
        ),
    ]);
    await it.open(tester, size: sceneSizes.first);
    expect(
      find.byKey(const ValueKey('monitor text39')).hitTestable(),
      findsOne,
    );
    expect(find.text('7'), findsOne);
    expect(find.text('All 42 channels').hitTestable(), findsOne);
  });

  testDesktop('Without voice channels it still opens', (tester) async {
    it.api.serverList = [serverWith(hasVoice: false)];
    await it.open(tester, size: sceneSizes.first);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('connect'), findsNothing);
  });
}
