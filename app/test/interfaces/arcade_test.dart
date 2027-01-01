import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/interfaces/arcade/arcade_drawing.dart';
import 'package:null9/interfaces/arcade/arcade_interface.dart';
import 'package:null9/interfaces/arcade/arcade_look.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/interfaces/scene_people.dart';
import 'package:null9/screens/encryption_sign.dart';
import 'package:null9/screens/voice_view.dart';
import 'package:null9/screens/watching_view.dart';

import '../permissions/open_app.dart';
import 'scene_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(
    () => Future.wait([for (final font in SceneFont.values) font.load()]),
  );

  late SceneApp it;
  setUp(() => it = SceneApp(arcadeInterface.id));

  Finder figureOf(String id) => find.byWidgetPredicate(
    (widget) => widget is CallerFigure && widget.caller.id == id,
  );

  /// The time on the lamps of the machine that this person is at.
  double timeOf(WidgetTester tester) => tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((one) => one.painter)
      .whereType<LampsPainter>()
      .single
      .time
      .value;

  testDesktop('Only "Join" joins, after it says who records', (tester) async {
    await it.open(tester);
    await it.show(tester, {
      'Workshop': {
        'mako': {'recording': true},
      },
    });
    expect(
      find.text('Mako is recording this call. You join muted.').hitTestable(),
      findsOne,
    );
    await tester.tap(find.text('Workshop'));
    await tester.tap(find.text('1 person'));
    await tester.tap(figureOf('mako'));
    await tester.pumpAndSettle();
    expect(it.calls.joined, isNull);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tapOn(tester, button('Join').first);
    expect(it.session.callChannel!.id, 'Workshop');
    expect(figureOf('mako'), findsOne);
  });

  testDesktop('Clicks on people and signs change nothing about the call', (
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
      await tester.tap(find.text('raids').first);
      await tester.pumpAndSettle();
      it.settings.interface = null;
      await tester.pumpAndSettle();
      it.settings.interface = arcadeInterface.id;
      await tester.pumpAndSettle();
      expect(callOf(it), before);
      expect(it.calls.joined, same(joined));
    }
  });

  testDesktop('Moves only while someone talks and Null9 is in front', (
    tester,
  ) async {
    await it.open(tester);
    await it.joinWorkshop(tester, {'mako': {}});
    // The other tests ask for less motion.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    Future<bool> moves() async {
      await tester.pump();
      final before = timeOf(tester);
      await tester.pump(const Duration(seconds: 1));
      return timeOf(tester) != before;
    }

    expect(await moves(), isFalse);
    it.connect([personOf('mako', isTalking: true)]);
    expect(await moves(), isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(await moves(), isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(await moves(), isTrue);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    expect(await moves(), isFalse);
    it.connect([personOf('mako')]);
    await tester.pumpAndSettle();
  });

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
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.byType(EncryptionSign).hitTestable(), findsOne);
      // Who records, who has a problem and who talks come forward.
      for (final id in ['p29', 'p28', 'p27']) {
        expect(figureOf(id).hitTestable(), findsOne, reason: id);
      }
      expect(
        find.text('Person number 29 is recording this call.').hitTestable(),
        findsOne,
      );
      await tester.tap(find.textContaining(RegExp('^and .* more')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(VoiceView), findsOne);
      expect(find.text('Person number 1'), findsWidgets);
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

  testDesktop('The machine of the call comes first, and into view', (
    tester,
  ) async {
    final base = it.api.serverList.single;
    it.api.serverList = [
      ServerDetails(
        id: base.id,
        name: base.name,
        seq: base.seq,
        ownerId: base.ownerId,
        roles: base.roles,
        permissions: all,
        channels: [
          ...base.channels,
          for (var n = 0; n < 27; n++)
            Channel(
              id: 'far$n',
              name: 'Far $n',
              kind: ChannelKind.voice,
              permissions: all,
            ),
        ],
      ),
    ];
    await it.open(tester);
    await tester.ensureVisible(find.text('Far 26'));
    await tester.pumpAndSettle();
    expect(find.text('Workshop').hitTestable(), findsNothing);
    await it.session.joinCall(it.channel('far26'));
    await tester.pumpAndSettle();
    expect(find.text('Far 26').hitTestable(), findsOne);
    expect(find.text('You are here').hitTestable(), findsOne);
  });

  testDesktop('A shared screen plays on the machine, once it is asked for', (
    tester,
  ) async {
    await it.open(tester);
    await it.joinWorkshop(tester, {
      'mako': {
        'sharing_screen': true,
        'watch_groups': ['group'],
      },
      'tess': {'recording': true},
    });
    expect(it.calls.watching.asked, isEmpty);
    await tapOn(tester, find.text('Watch').first);
    expect(it.calls.watching.asked, ['watch Workshop mako']);
    // Still in the hall.
    expect(find.byType(ArcadeInterface), findsOne);

    void show(WatchPhase phase, {required bool hasPicture}) =>
        it.calls.watching.state.value = WatchState(
          watched: [
            WatchedShare(
              id: 7,
              channelId: 'Workshop',
              userId: 'mako',
              name: 'Mako',
              phase: phase,
              hasPicture: hasPicture,
            ),
          ],
        );
    show(WatchPhase.asking, hasPicture: false);
    await tester.pump();
    expect(find.text('picture 7'), findsNothing);
    show(WatchPhase.watching, hasPicture: true);
    await tester.pump();
    expect(find.text('picture 7'), findsOne);
    // The picture takes nothing away that people must know.
    expect(
      find.text('Tess is recording this call.').hitTestable(),
      findsWidgets,
    );

    // Nothing else moves meanwhile, also for people who like motion.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    it.connect([personOf('mako', isTalking: true), personOf('tess')]);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    final before = timeOf(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(timeOf(tester), before);
    it.connect([personOf('mako'), personOf('tess')]);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);

    // Going away and back asks for nothing.
    it.settings.interface = null;
    await tester.pumpAndSettle();
    it.settings.interface = arcadeInterface.id;
    await tester.pumpAndSettle();
    expect(it.calls.watching.asked, ['watch Workshop mako']);
  });

  for (final size in sceneSizes) {
    testDesktop('A shared screen moves no button at $size', (tester) async {
      await it.open(tester, size: size);
      await it.joinWorkshop(tester, {
        'mako': {
          'sharing_screen': true,
          'watch_groups': ['group'],
        },
      });
      List<Offset> places() => [
        for (final word in ['Mute', 'Deafen', 'Share', 'Leave'])
          tester.getCenter(find.text(word).hitTestable()),
      ];
      final before = places();
      it.calls.watching.state.value = const WatchState(
        watched: [
          WatchedShare(
            id: 1,
            channelId: 'Workshop',
            userId: 'mako',
            name: 'Mako',
            phase: WatchPhase.watching,
            hasPicture: true,
          ),
        ],
      );
      await tester.pumpAndSettle();
      expect(find.byType(WatchPanel).hitTestable(), findsOne);
      expect(places(), before);
      expect(find.byTooltip('Full screen').hitTestable(), findsOne);
    });
  }

  testDesktop('A screen reader can tell the buttons apart', (tester) async {
    final semantics = tester.ensureSemantics();
    await it.open(tester);
    expect(find.bySemanticsLabel('Join Workshop'), findsOne);
    expect(find.bySemanticsLabel('Join Lounge'), findsOne);
    await it.joinWorkshop(tester, {'mako': {}});
    expect(
      find.bySemanticsLabel('You are in Workshop. Open the call'),
      findsOne,
    );
    semantics.dispose();
  });

  testDesktop('A share outside of the call plays on the wall', (tester) async {
    await it.open(tester, size: sceneSizes.first);
    for (final channelId in ['Lounge', 'a channel of another server']) {
      it.calls.watching.state.value = WatchState(
        watched: [
          WatchedShare(
            id: channelId.length,
            channelId: channelId,
            userId: 'mako',
            name: 'Mako',
            phase: WatchPhase.watching,
            hasPicture: true,
          ),
        ],
      );
      await tester.pumpAndSettle();
      expect(find.text('picture ${channelId.length}').hitTestable(), findsOne);
      expect(find.byTooltip('Stop watching Mako').hitTestable(), findsOne);
    }
    it.calls.watching.state.value = const WatchState();
    await tester.pumpAndSettle();
    expect(find.textContaining('picture'), findsNothing);
  });

  testDesktop('The call stays in the hall of another server', (tester) async {
    it.api.serverList = [
      ...it.api.serverList,
      const ServerDetails(
        id: 's2',
        name: 'Another',
        seq: 100,
        ownerId: 'ann',
        permissions: all,
        channels: [
          Channel(
            id: 'Garage',
            name: 'Garage',
            kind: ChannelKind.voice,
            permissions: all,
          ),
        ],
      ),
    ];
    await it.open(tester);
    await it.joinWorkshop(tester, {
      'mako': {'recording': true},
    });
    final before = callOf(it);
    it.session.selectServer('s2');
    await tester.pumpAndSettle();
    expect(find.text('Garage').hitTestable(), findsOne);
    expect(find.text('Workshop').hitTestable(), findsOne);
    expect(figureOf('mako').hitTestable(), findsOne);
    expect(find.text('Mako').hitTestable(), findsOne);
    expect(
      find.text('Mako is recording this call.').hitTestable(),
      findsWidgets,
    );
    expect(find.text('2 people'), findsOne);
    expect(callOf(it), before);
    await tester.tap(button('You are here'));
    await tester.pumpAndSettle();
    expect(find.byType(VoiceView), findsOne);
    expect(callOf(it), before);
  });

  test('White is readable on every machine', () {
    for (final colour in ArcadeLook.cabinets) {
      final contrast = 1.05 / (colour.computeLuminance() + 0.05);
      expect(contrast, greaterThan(4.5), reason: '$colour');
    }
  });

  testDesktop('Without voice channels it still opens', (tester) async {
    it.api.serverList = [serverWith(hasVoice: false)];
    await it.open(tester, size: sceneSizes.first);
    expect(tester.takeException(), isNull);
    expect(find.text('Join'), findsNothing);
  });
}
