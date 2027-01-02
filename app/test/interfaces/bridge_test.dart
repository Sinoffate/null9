import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/interfaces/bridge/bridge_drawing.dart';
import 'package:null9/interfaces/bridge/bridge_interface.dart';
import 'package:null9/interfaces/bridge/bridge_look.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/interfaces/scene_people.dart';
import 'package:null9/interfaces/scene_screen.dart';
import 'package:null9/screens/call_places.dart';
import 'package:null9/screens/encryption_sign.dart';
import 'package:null9/screens/watching_view.dart';
import 'package:null9/theme/palette.dart';

import '../permissions/open_app.dart';
import 'scene_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(
    () => Future.wait([for (final font in SceneFont.values) font.load()]),
  );

  late SceneApp it;
  setUp(() => it = SceneApp(bridgeInterface.id));

  Finder figureOf(String id) => find.byWidgetPredicate(
    (widget) => widget is CallerFigure && widget.caller.id == id,
  );

  WatchedShare share({
    int id = 1,
    WatchPhase phase = WatchPhase.watching,
    bool hasPicture = true,
  }) => WatchedShare(
    id: id,
    channelId: 'Workshop',
    userId: id == 1 ? 'mako' : 'tess',
    name: id == 1 ? 'Mako' : 'Tess',
    phase: phase,
    hasPicture: hasPicture,
  );

  void watch(List<WatchedShare> shares) =>
      it.calls.watching.state.value = WatchState(watched: shares);

  const shares = <String, Object>{
    'sharing_screen': true,
    'watch_groups': ['g1'],
  };

  testDesktop('Only "Join" joins, after it says who records', (tester) async {
    await it.open(tester);
    await it.show(tester, {
      'Workshop': {
        'mako': {'recording': true},
      },
    });
    expect(find.text('You are in no call. Nobody hears you.'), findsOne);
    expect(find.text('Mako is recording this call. You join muted.'), findsOne);
    await tester.tap(find.text('Workshop'));
    await tester.tapAt(tester.getCenter(find.byType(SceneScreen)));
    await tester.pumpAndSettle();
    expect(it.calls.joined, isNull);
    await tapOn(tester, button('Join').first);
    expect(it.session.callChannel!.id, 'Workshop');
    expect(find.text('Here'), findsOne);
  });

  testDesktop('Clicks on people change nothing about the call', (tester) async {
    await it.open(tester);
    await it.joinWorkshop(tester, {'mako': {}, 'tess': {}});
    for (final isMuted in [false, true]) {
      await it.calls.setMuted(isMuted);
      await tester.pumpAndSettle();
      final before = callOf(it);
      await tester.tap(figureOf('mako'));
      await tester.pumpAndSettle();
      expect(find.text('Volume for you'), findsOne);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(callOf(it), before);
    }
  });

  testDesktop('The log can be closed, and a channel opens it again', (
    tester,
  ) async {
    await it.open(tester);
    final close = find.byTooltip('Close netcode');
    await tapOn(tester, close);
    expect(close, findsNothing);
    await tapOn(tester, find.text('raids'));
    expect(find.byTooltip('Close raids'), findsOne);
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
      for (final id in ['p29', 'p28']) {
        expect(figureOf(id).hitTestable(), findsOne, reason: id);
      }
      expect(
        find.text('Person number 29 is recording this call.').hitTestable(),
        findsOne,
      );
      expect(
        find.textContaining(RegExp('^and .* more')).hitTestable(),
        size == sceneSizes.first ? findsOne : findsNothing,
      );
    });

    testDesktop('Shared screens and warnings move no button at $size', (
      tester,
    ) async {
      await it.open(tester, size: size);
      await it.joinWorkshop(tester, {'mako': {}, 'tess': {}});
      List<Rect> places() => [
        for (final word in ['Mute', 'Deafen', 'Leave'])
          tester.getRect(button(word).hitTestable()),
      ];
      final before = places();
      await it.show(tester, {
        'Workshop': {'mako': shares, 'tess': shares, 'ann': {}},
      });
      expect(find.text("Watch Mako's screen").hitTestable(), findsOne);
      expect(places(), before);
      watch([share(), share(id: 2)]);
      await tester.pumpAndSettle();
      expect(find.text('Watching 2 screens').hitTestable(), findsOne);
      expect(places(), before);
      it.connect([personOf('mako', isEncrypted: false)], overdue: {'mako:1'});
      await tester.pumpAndSettle();
      expect(places(), before);
      expect(tester.takeException(), isNull);
    });
  }

  testDesktop('A long name is whole on a pointer and to a screen reader', (
    tester,
  ) async {
    await it.open(tester, size: sceneSizes.first);
    await it.joinWorkshop(tester, {for (var n = 0; n < 9; n++) 'p$n': {}});
    final figure = figureOf('p1');
    expect(
      find.descendant(
        of: figure,
        matching: find.byTooltip(RegExp('^Person number 1\\b')),
      ),
      findsOne,
    );
    expect(find.bySemanticsLabel(RegExp('^Person number 1\\b')), findsWidgets);
    await tapOn(tester, figure);
    expect(find.text('Volume for you'), findsOne);
    expect(find.text('Person number 1').hitTestable(), findsWidgets);
  });

  testDesktop('Whoever has a warning on another deck is in sight', (
    tester,
  ) async {
    await it.open(tester);
    await it.show(tester, {
      'Lounge': {
        for (var n = 0; n < 12; n++) 'p$n': {if (n == 11) 'recording': true},
      },
    });
    expect(figureOf('p11').hitTestable(), findsOne);
    expect(find.text('and 9 more'), findsOne);
  });

  testDesktop('Without voice channels it still opens', (tester) async {
    it.api.serverList = [serverWith(hasVoice: false)];
    await it.open(tester, size: sceneSizes.first);
    expect(tester.takeException(), isNull);
    expect(find.text('Join'), findsNothing);
  });

  group('The main screen', () {
    testDesktop('offers what someone shares, and stays to show it', (
      tester,
    ) async {
      await it.open(tester);
      await it.joinWorkshop(tester, {'mako': shares, 'tess': {}});
      expect(find.text('Mako shares a screen in Workshop'), findsOne);
      expect(it.calls.watching.asked, isEmpty);
      await tapOn(
        tester,
        find.descendant(
          of: find.byType(SharerLines),
          matching: find.text('Watch'),
        ),
      );
      expect(it.calls.watching.asked, ['watch Workshop mako']);
      expect(find.byType(SceneScreen), findsOne);

      watch([share(phase: WatchPhase.checking, hasPicture: false)]);
      await tester.pump();
      expect(find.text('Checking encryption'), findsWidgets);
      expect(find.text('picture 1'), findsNothing);
      watch([share()]);
      await tester.pumpAndSettle();
      expect(find.text('picture 1').hitTestable(), findsOne);
      await tapOn(tester, find.byTooltip('Stop watching Mako'));
      expect(it.calls.watching.asked.last, 'close 1');
    });

    testDesktop('shows nothing from a device in doubt before a yes', (
      tester,
    ) async {
      await it.open(tester);
      await it.joinWorkshop(tester, {'mako': shares});
      watch([share(phase: WatchPhase.asking)]);
      await tester.pumpAndSettle();
      expect(find.text('Is this Mako?'), findsOne);
      expect(find.text('picture 1'), findsNothing);
      expect(it.calls.watching.asked, isEmpty);
      await tapOn(tester, button('Watch anyway'));
      // A second click on the picture would open the full screen, so the first one waits.
      await tester.pump(const Duration(milliseconds: 400));
      expect(it.calls.watching.asked, ['anyway 1']);
    });

    testDesktop('leads from one to another', (tester) async {
      await it.open(tester);
      await it.joinWorkshop(tester, {'mako': shares, 'tess': shares});
      watch([share(), share(id: 2)]);
      await tester.pumpAndSettle();
      expect(find.text('picture 2'), findsOne);
      // On a slow connection, the one on screen pauses last.
      expect(it.calls.watching.preferred, 2);
      await tapOn(tester, find.byTooltip('Other screens'));
      await tapOn(tester, find.text("Mako's screen").last);
      expect(it.calls.watching.preferred, 1);
      expect(find.text('picture 1'), findsOne);
      expect(find.text('picture 2'), findsNothing);
      await tapOn(tester, find.byTooltip('Other screens'));
      await tapOn(tester, find.text('Show all side by side'));
      expect(find.byType(SceneScreen), findsNothing);
      expect(it.calls.watching.asked, isEmpty);
    });

    testDesktop('shows one that plays before one that ended', (tester) async {
      await it.open(tester);
      await it.joinWorkshop(tester, {'mako': shares, 'tess': shares});
      final over = share(id: 2, phase: WatchPhase.ended, hasPicture: false);
      watch([share(), over]);
      await tester.pumpAndSettle();
      expect(find.text('picture 1').hitTestable(), findsOne);
      expect(it.calls.watching.preferred, 1);
      final notice = find.text("Tess's screen: This share is not available");
      expect(notice.hitTestable(), findsOne);
      watch([over]);
      await tester.pumpAndSettle();
      expect(find.byType(WatchedPicture), findsNothing);
      expect(find.byType(SharerLines), findsOne);
      expect(find.textContaining('not available'), findsOne);
    });

    testDesktop('starts and stops nothing when it comes and goes', (
      tester,
    ) async {
      await it.open(tester);
      await it.joinWorkshop(tester, {'mako': shares});
      watch([share()]);
      await tester.pumpAndSettle();
      for (final id in [null, bridgeInterface.id, null]) {
        it.settings.interface = id;
        await tester.pumpAndSettle();
        expect(it.calls.watching.asked, isEmpty);
        expect(it.calls.watching.state.value.watched, hasLength(1));
      }
    });

    testDesktop('offers nothing that this person may not watch', (
      tester,
    ) async {
      await it.open(tester);
      it.calls.watching.takenOutBy.add('mako');
      await it.joinWorkshop(tester, {'mako': shares});
      expect(find.byType(SharerLines), findsNothing);
    });

    for (final (size, text) in [
      (const Size(210, 80), 1.0),
      (const Size(210, 80), 1.5),
      (const Size(300, 180), 1.0),
      (const Size(430, 260), 1.5),
      (const Size(210, 80), 2.0),
      (const Size(430, 260), 2.0),
      (const Size(600, 400), 2.0),
    ]) {
      testDesktop('fits in $size with text $text', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = text;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await it.open(tester);
        await it.joinWorkshop(tester, {'mako': shares});
        final shown = tester.widget<SceneScreen>(find.byType(SceneScreen));
        final places = tester.element(find.byType(SceneScreen));
        for (final one in [
          share(),
          share(phase: WatchPhase.asking),
          share(phase: WatchPhase.checking, hasPicture: false),
          share(phase: WatchPhase.ended, hasPicture: false),
        ]) {
          watch([one]);
          final entry = OverlayEntry(
            builder: (_) => Center(
              child: SizedBox.fromSize(
                size: size,
                child: InheritedTheme.captureAll(
                  places,
                  _Places(
                    from: places,
                    child: Material(
                      child: SceneScreen(
                        host: shown.host,
                        channelId: 'Workshop',
                        style: shown.style,
                        whenOff: const SizedBox(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          Overlay.of(places).insert(entry);
          await tester.pump();
          expect(tester.takeException(), isNull, reason: '${one.phase}');
          final isSeen = one.phase == WatchPhase.watching;
          expect(
            find.text('picture 1'),
            isSeen ? findsWidgets : findsNothing,
            reason: '${one.phase}',
          );
          entry.remove();
          await tester.pump();
        }
      });
    }
  });

  testDesktop('The stars move only while someone talks', (tester) async {
    await it.open(tester);
    // Tests stand still by themselves.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    await it.joinWorkshop(tester, {'mako': {}});
    double now() => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((one) => one.painter)
        .whereType<SpacePainter>()
        .single
        .time
        .value;
    Future<bool> moves() async {
      final before = now();
      await tester.pump(const Duration(seconds: 1));
      return now() != before;
    }

    expect(await moves(), isFalse);
    it.connect([personOf('mako', isTalking: true)]);
    await tester.pump();
    expect(await moves(), isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(await moves(), isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pump();
    expect(await moves(), isFalse);
  });

  test('Words are readable on everything that they stand on', () {
    for (final (ink, ground) in [
      for (final ground in [
        BridgeLook.deck,
        BridgeLook.myDeck,
        BridgeLook.desk,
        BridgeLook.panel,
        BridgeLook.wallLow,
        BridgeLook.space,
        BridgeLook.log.list,
        BridgeLook.log.main,
      ])
        (BridgeLook.ink, ground),
      (BridgeLook.night, BridgeLook.mint),
      (BridgeLook.night, BridgeLook.amber),
    ]) {
      expect(contrast(ink, ground), greaterThan(4.5), reason: '$ground');
    }
  });

  group('On a phone', () {
    testWidgets('joins only from "Join"', (tester) async {
      await it.open(tester, size: phone);
      await it.show(tester, {
        'Workshop': {
          'mako': {'recording': true},
        },
      });
      expect(
        find.text('Mako is recording this call. You join muted.').hitTestable(),
        findsOne,
      );
      await tapOn(tester, find.text('Workshop'));
      expect(it.calls.joined, isNull);
      await tapOn(tester, find.text('Join').first);
      expect(it.session.callChannel!.id, 'Workshop');
      expect(find.byType(SceneScreen), findsOne);
    });

    for (final (size, text) in [
      (phone, 1.0),
      (const Size(360, 640), 1.5),
      (const Size(360, 640), 2.0),
      (const Size(844, 390), 1.0),
      (const Size(800, 1280), 1.0),
    ]) {
      testWidgets('shows a warning first in a crowd at $size, text $text', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = text;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await it.open(tester, size: size);
        await it.joinWorkshop(tester, {for (var n = 0; n < 30; n++) 'p$n': {}});
        it.connect(
          [for (var n = 0; n < 30; n++) personOf('p$n', isEncrypted: n != 28)],
          overdue: {'p28:1'},
        );
        await tester.pumpAndSettle();
        final scene = find.descendant(
          of: find.byType(BridgeInterface),
          matching: find.byType(Scrollable),
        );
        final sign = find.descendant(
          of: figureOf('p28'),
          matching: find.byIcon(Icons.warning_amber_rounded),
        );
        await tester.scrollUntilVisible(sign, 80, scrollable: scene.first);
        await tester.pumpAndSettle();
        expect(sign.hitTestable(), findsOne);
        expect(find.textContaining(RegExp('^and .* more')), findsOne);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('held sideways shows the people in the call first', (
      tester,
    ) async {
      await it.open(tester, size: const Size(844, 390));
      await it.joinWorkshop(tester, {'mako': {}, 'tess': {}});
      expect(figureOf('mako').hitTestable(), findsOne);
      expect(figureOf('tess').hitTestable(), findsOne);
      final log = find.text('Log');
      await tester.scrollUntilVisible(
        log,
        80,
        scrollable: find
            .descendant(
              of: find.byType(BridgeInterface),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(
        tester.getTopLeft(log).dy,
        greaterThan(tester.getBottomLeft(figureOf('mako')).dy),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('leaving for a channel and coming back stops no stream', (
      tester,
    ) async {
      await it.open(tester, size: phone);
      await it.joinWorkshop(tester, {'mako': shares});
      watch([share()]);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('raids'));
      expect(find.byType(SceneScreen), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('picture 1'), findsOne);
      expect(it.calls.watching.asked, isEmpty);
      expect(find.byType(WatchPanel).hitTestable(), findsOne);
    });
  });
}

/// Gives [child] what the app has at another place.
class _Places extends StatelessWidget {
  const _Places({required this.from, required this.child});

  final BuildContext from;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final places = CallPlaces.of(from);
    return CallPlaces(
      session: places.session,
      priority: places.priority,
      recordings: places.recordings,
      whispers: places.whispers,
      sleepTimer: places.sleepTimer,
      openRun: places.openRun,
      hotkeys: places.hotkeys,
      table: places.table,
      settings: places.settings,
      people: places.people,
      openCall: places.openCall,
      openVerified: places.openVerified,
      openSound: places.openSound,
      watch: places.watch,
      openWatched: places.openWatched,
      openStream: places.openStream,
      watchTerminal: places.watchTerminal,
      openSummary: places.openSummary,
      sheet: places.sheet,
      openEvent: places.openEvent,
      openTable: places.openTable,
      child: child,
    );
  }
}
