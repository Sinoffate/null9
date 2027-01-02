import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/badges/badge_api.dart';
import 'package:null9/badges/offer_notice.dart';
import 'package:null9/call/recording_agreement.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/interfaces/edge_strip.dart';
import 'package:null9/interfaces/front_page/paper.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/interfaces/arcade/arcade_interface.dart';
import 'package:null9/interfaces/grim/choir.dart';
import 'package:null9/interfaces/grim/grim_state.dart';
import 'package:null9/interfaces/grim/hatch.dart';
import 'package:null9/interfaces/grim/parts.dart';
import 'package:null9/interfaces/interface_frame.dart';
import 'package:null9/interfaces/interface_host.dart';
import 'package:null9/interfaces/power/power_interface.dart';
import 'package:null9/interfaces/radio/radio_look.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/interfaces/scene_people.dart';
import 'package:null9/recording/recording_parts.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/screens/trust_sign.dart' show soundBlocked;
import 'package:null9/screens/call_bar.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/day_themes.dart';
import 'package:null9/screens/encryption_sign.dart';
import 'package:null9/screens/look_page.dart';
import 'package:null9/screens/more_below.dart';
import 'package:null9/screens/timeline_view.dart';
import 'package:null9/screens/voice_view.dart';
import 'package:null9/screens/watching_view.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/theme/reading.dart';

import '../permissions/open_app.dart';
import 'scene_app.dart';

/// A short phone, a usual one, one held sideways, and a tablet both ways.
const _sizes = [
  Size(360, 600),
  phone,
  Size(844, 390),
  Size(800, 1280),
  Size(1280, 800),
];

/// Tests run as on Android unless they say otherwise.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(
    () => Future.wait([
      Reading.loadFont(),
      for (final font in SceneFont.values) font.load(),
    ]),
  );

  final normalView = button('Normal view');

  group('The frame', () {
    late SceneApp it;
    late InterfaceHost host;
    var isBroken = false;
    final scene = find.text('The scene');
    final sample = AppInterface(
      id: 'test_scene',
      name: 'Test scene',
      about: 'For tests.',
      picture: (_) => const SizedBox(),
      build: (_, _) => const Text('For computers'),
      phone: PhoneInterface(
        build: (_, given) {
          host = given;
          if (isBroken) throw StateError('no picture');
          return const Center(child: Text('The scene'));
        },
        call: (_) => RadioLook.plate,
        page: (_) => RadioLook.paper,
      ),
    );

    setUp(() {
      isBroken = false;
      it = SceneApp(sample.id);
      interfaces.add(sample);
      addTearDown(() => interfaces.remove(sample));
    });

    Future<void> back(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }

    testWidgets('stands in place of the list, and "Back" leads to it', (
      tester,
    ) async {
      await it.open(tester, size: phone);
      expect(scene, findsOne);
      expect(find.byType(ChannelList), findsNothing);
      host.open(it.channel('raids'));
      await tester.pumpAndSettle();
      expect(scene, findsNothing);
      expect(find.byType(TimelineView), findsOne);
      expect(
        tester.element(find.byType(TimelineView)).palette,
        same(RadioLook.paper),
      );
      await back(tester);
      expect(scene, findsOne);
      for (final page in [
        InterfacePage.search,
        InterfacePage.threads,
        InterfacePage.streams,
        InterfacePage.settings,
        InterfacePage.serverSettings,
      ]) {
        host.openPage(page);
        await tester.pumpAndSettle();
        expect(scene, findsNothing, reason: '$page');
        await back(tester);
        expect(scene, findsOne, reason: '$page');
      }
    });

    testWidgets('has the button to talk after joining, where one is needed', (
      tester,
    ) async {
      await it.open(tester, size: phone);
      await host.join(it.channel('Raid'));
      await tester.pumpAndSettle();
      expect(scene, findsOne);
      host.openCall();
      await tester.pumpAndSettle();
      expect(find.byType(VoiceView), findsOne);
    });

    testWidgets('gives way to the list when the scene breaks', (tester) async {
      await it.open(tester, size: phone);
      await it.joinWorkshop(tester, {'mako': {}});
      isBroken = true;
      final before = ErrorWidget.builder;
      watchInterfaces();
      it.session.selectChannel('raids');
      await tester.pump();
      ErrorWidget.builder = before;
      expect(tester.takeException(), isStateError);
      await tester.pumpAndSettle();
      expect(find.byType(ChannelList), findsOne);
      expect(find.textContaining('could not be shown'), findsOne);
      expect(it.session.callChannel!.id, 'Workshop');
    });

    for (final size in [phone, const Size(1280, 800)]) {
      testWidgets('can be chosen and left in the look settings at $size', (
        tester,
      ) async {
        it.settings.interface = null;
        await it.open(tester, size: size);
        await tapOn(tester, find.byTooltip('Null9 settings'));
        await tapOn(tester, find.text('Look'));
        final page = tester.state(find.byType(LookPage));
        await tapOn(tester, find.text('Test scene'));
        expect(it.settings.interface, sample.id);
        // Still the same page, where it was scrolled to.
        expect(tester.state(find.byType(LookPage)), same(page));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('keeps the call below the look settings', (tester) async {
      it.settings
        ..interface = null
        ..isTestVersion = true
        ..triesLater = true
        ..followsDay = true;
      await it.open(tester, size: phone);
      await it.joinWorkshop(tester, {'mako': {}});
      await tapOn(tester, find.byTooltip('Null9 settings'));
      await tapOn(tester, find.text('Look'));
      await tester.scrollUntilVisible(
        find.byType(DayThemes),
        200,
        scrollable: find
            .descendant(
              of: find.byType(LookPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Mute').hitTestable(), findsOne);
      expect(find.bySemanticsLabel('Leave call').hitTestable(), findsOne);
      expect(
        tester.getRect(find.byType(LookPage)).bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(CallBar)).top),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('offers none that is only for computers', (tester) async {
      final forComputers = AppInterface(
        id: 'test_computer',
        name: 'Only for computers',
        about: 'For tests.',
        picture: (_) => const SizedBox(),
        build: (_, _) => const Text('For computers'),
      );
      interfaces.add(forComputers);
      addTearDown(() => interfaces.remove(forComputers));
      expect(offeredInterfaces(it.settings), contains(sample));
      expect(offeredInterfaces(it.settings), isNot(contains(forComputers)));
      it.settings.interface = forComputers.id;
      await it.open(tester, size: phone);
      expect(find.byType(ChannelList), findsOne);
      expect(normalView, findsNothing);
    });

    testDesktop('leaves a narrow window on a computer as it was', (
      tester,
    ) async {
      await it.open(tester, size: phone);
      expect(scene, findsNothing);
      expect(find.byType(ChannelList), findsOne);
    });
  });

  group('The role-playing game on a phone', () {
    late SceneApp it;
    setUp(() => it = SceneApp('role_playing_game'));

    void write(int count) {
      for (var n = 0; n < count; n++) {
        final message = it.api.post('raids', 'Tonight at nine?', by: 'vee');
        it.live.event('message_created', message.seq, message: message);
      }
    }

    testWidgets('remembers the monster while a channel is read', (
      tester,
    ) async {
      await it.open(tester, size: phone);
      write(3);
      await tester.pumpAndSettle();
      expect(find.text('3 unread'), findsOne);
      await tapOn(tester, find.text('Read'));
      expect(find.text('3 unread'), findsOne);
      await tapOn(tester, find.text('raids'));
      expect(find.byType(TimelineView), findsOne);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      // Where they were, and what came of it.
      expect(find.text('Read which channel?'), findsOne);
      expect(
        find.text('The Backlog takes 3 damage. It is defeated!'),
        findsOne,
      );
      expect(find.text('Victory'), findsOne);
    });

    testWidgets('joins only from Travel, and then shows the party', (
      tester,
    ) async {
      await it.open(tester, size: phone);
      await tapOn(tester, find.text('Travel'));
      expect(it.session.callChannel, isNull);
      await tapOn(tester, find.text('Workshop'));
      expect(it.session.callChannel!.id, 'Workshop');
      expect(find.text('Travel to which room?'), findsNothing);
    });
  });

  group('The edge bar on a phone', () {
    late SceneApp it;
    setUp(() => it = SceneApp('edge_bar'));

    testWidgets('stays beside an open channel, with the call', (tester) async {
      await it.open(tester, size: phone);
      await it.joinWorkshop(tester, {'mako': {}});
      await tapOn(tester, find.text('netcode'));
      expect(find.byType(TimelineView), findsOne);
      Finder inStrip(Finder one) =>
          find.descendant(of: find.byType(EdgeStrip), matching: one);
      Rect key(String label) =>
          tester.getRect(find.bySemanticsLabel(RegExp('^$label')).last);
      expect(key('Leave call').top - key('Deafen').bottom, greaterThan(11.9));
      expect(inStrip(find.text('Mako')).hitTestable(), findsOne);
      await tapOn(tester, inStrip(find.byIcon(Icons.mic)));
      expect(it.calls.state.value.isMuted, isTrue);
      expect(find.text('You are muted').hitTestable(), findsOne);
      await tapOn(tester, inStrip(find.text('Mako')));
      expect(find.text('Volume for you'), findsOne);
    });

    testWidgets('shows who is in a room, and joins nothing', (tester) async {
      await it.open(tester, size: phone);
      await it.show(tester, {
        'Lounge': {'mako': {}, 'tess': {}},
      });
      await tapOn(
        tester,
        find.descendant(
          of: find.byType(EdgeStrip),
          matching: find.text('Lounge'),
        ),
      );
      expect(it.session.channel!.id, 'Lounge');
      expect(it.session.callChannel, isNull);
    });

    testWidgets('leads to what is new', (tester) async {
      await it.open(tester, size: phone);
      final message = it.api.post('raids', 'Tonight at nine?', by: 'vee');
      it.live.event('message_created', message.seq, message: message);
      await tester.pumpAndSettle();
      await tapOn(tester, find.byTooltip('1 new. Open raids'));
      expect(it.session.channel!.id, 'raids');
      await tester.pumpAndSettle();
      expect(find.byTooltip('1 new. Open raids'), findsNothing);
    });

    testWidgets('has room for whoever records in a crowd', (tester) async {
      await it.open(tester, size: phone);
      await it.joinWorkshop(tester, {
        for (var n = 0; n < 24; n++) 'p$n': {if (n == 23) 'recording': true},
      });
      expect(
        find.bySemanticsLabel(RegExp('^Person number 23. Recording')),
        findsWidgets,
      );
      expect(find.textContaining(RegExp(r'^\+\d+$')), findsOne);
      expect(tester.takeException(), isNull);
    });
  });

  group('The campfire on a phone', () {
    late SceneApp it;
    setUp(() => it = SceneApp('campfire'));

    testWidgets('joins only from "Walk over"', (tester) async {
      await it.open(tester, size: phone);
      await it.show(tester, {
        'Workshop': {'mako': {}},
      });
      await tapOn(tester, find.text('Workshop'));
      expect(it.session.callChannel, isNull);
      expect(find.text('Walk over'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Walk over').first);
      expect(it.session.callChannel!.id, 'Workshop');
    });

    testWidgets('says who records at a fire before joining it', (tester) async {
      await it.open(tester, size: phone);
      await it.show(tester, {
        'Workshop': {
          'mako': {'recording': true},
        },
      });
      expect(
        find.textContaining(
          'Mako is recording this call. You join muted.',
          findRichText: true,
        ),
        findsOne,
      );
      expect(it.session.callChannel, isNull);
    });
  });

  group('The arcade hall on a phone', () {
    late SceneApp it;
    setUp(() => it = SceneApp('arcade'));

    testWidgets('joins only from "Join"', (tester) async {
      await it.open(tester, size: phone);
      await it.show(tester, {
        'Workshop': {'mako': {}},
      });
      await tester.tap(find.byType(CallerFigure).first);
      await tester.pumpAndSettle();
      expect(it.session.callChannel, isNull);
      // Closes the menu of this person.
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Join').first);
      expect(it.session.callChannel!.id, 'Workshop');
    });

    testWidgets('says who records at a machine before joining it', (
      tester,
    ) async {
      await it.open(tester, size: phone);
      await it.show(tester, {
        'Workshop': {
          'mako': {'recording': true},
        },
      });
      expect(
        find
            .textContaining(
              'Mako is recording this call. You join muted.',
              findRichText: true,
            )
            .hitTestable(),
        findsOne,
      );
      expect(it.session.callChannel, isNull);
    });

    for (final size in [phone, const Size(360, 600)]) {
      testWidgets('gives a shared screen the usual buttons at $size', (
        tester,
      ) async {
        await it.open(tester, size: size);
        await it.joinWorkshop(tester, {
          'mako': {
            'sharing_screen': true,
            'watch_groups': ['group'],
          },
        });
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
        expect(find.byTooltip('Full screen').hitTestable(), findsOne);
        expect(find.byTooltip('Stop watching Mako').hitTestable(), findsOne);
      });
    }

    testWidgets('shows names and signs when it is held sideways', (
      tester,
    ) async {
      await it.open(tester, size: const Size(844, 390));
      await it.joinWorkshop(tester, {
        'mako': {'recording': true},
        'tess': {},
      });
      final floor = tester.getRect(find.byType(ArcadeInterface)).bottom;
      for (final sign in [
        find.descendant(
          of: find.byType(ArcadeInterface),
          matching: find.text('Mako'),
        ),
        find.descendant(
          of: find.byType(CallerFigure),
          matching: find.byIcon(recordingIcon),
        ),
      ]) {
        expect(sign.hitTestable(), findsOne);
        expect(tester.getRect(sign).bottom, lessThanOrEqualTo(floor));
      }
    });
  });

  group('The front page on a phone', () {
    late SceneApp it;
    setUp(() => it = SceneApp('front_page'));

    /// Words in the letters of a headline.
    Finder headline(String text) => find.byWidgetPredicate(
      (one) =>
          one is Text &&
          one.data == text &&
          one.style?.fontFamily == headlineFont.family,
    );

    void write(String channel, String text) {
      final message = it.api.post(channel, text, by: 'mako');
      it.live.event('message_created', message.seq, message: message);
    }

    testWidgets('has the news on top, and reading it changes that', (
      tester,
    ) async {
      it.api.post('netcode', 'An old one', by: 'tess');
      await it.open(tester, size: phone);
      write('raids', 'Tonight at nine?');
      await tester.pumpAndSettle();
      double topOf(String text) => tester.getTopLeft(headline(text)).dy;
      expect(topOf('Tonight at nine?'), lessThan(topOf('An old one')));
      expect(find.textContaining('1 new'), findsOne);
      expect(find.textContaining('Mako, '), findsOne);
      await tapOn(tester, headline('Tonight at nine?'));
      expect(find.byType(TimelineView), findsOne);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.textContaining('1 new'), findsNothing);
      expect(headline('Tonight at nine?'), findsOne);
    });

    testWidgets('quotes no channel with notifications off', (tester) async {
      it.api
        ..post('netcode', 'quiet one', by: 'mako')
        ..post('raids', 'loud one', by: 'mako')
        ..notifications = const NotificationSettings(
          channels: {'netcode': NotifyLevel.nothing},
        );
      await it.open(tester, size: phone);
      write('netcode', 'quiet two');
      await tester.pumpAndSettle();
      expect(headline('loud one'), findsOne);
      expect(find.text('quiet one', findRichText: true), findsNothing);
      expect(find.text('quiet two', findRichText: true), findsNothing);
      expect(find.text('netcode'), findsOne);
    });

    testWidgets('has the people in a row, with a problem first and in words', (
      tester,
    ) async {
      await it.open(tester, size: phone);
      await it.joinWorkshop(tester, {'mako': {}, 'tess': {}});
      double leftOf(String name) => tester.getTopLeft(find.text(name).first).dx;
      expect(leftOf('mako'), lessThan(leftOf('tess')));
      expect(leftOf('tess'), lessThan(leftOf('You')));
      it.connect(
        [personOf('mako'), personOf('tess', isEncrypted: false)],
        overdue: {'tess:1'},
      );
      await tester.pumpAndSettle();
      expect(leftOf('tess'), lessThan(leftOf('mako')));
      expect(find.text(soundBlocked).hitTestable(), findsOne);
      await tapOn(tester, find.text('mako'));
      expect(find.text('Volume for you'), findsOne);
    });

    testWidgets('has people and headline in view when held sideways', (
      tester,
    ) async {
      it.api.post('netcode', 'No gap at all.', by: 'mako');
      await it.open(tester, size: const Size(844, 390));
      await it.joinWorkshop(tester, {'mako': {}});
      expect(find.text('mako').hitTestable(), findsOne);
      expect(headline('No gap at all.').hitTestable(), findsOne);
    });

    testWidgets('joins a room, and changes the paper during the call', (
      tester,
    ) async {
      await it.open(tester, size: phone);
      await tapOn(tester, find.text('Workshop'));
      expect(it.session.callChannel!.id, 'Workshop');
      final state = it.calls.state.value;
      expect(find.text('On the air'), findsOne);
      await tapOn(tester, find.text('Morning edition'));
      expect(find.text('Evening edition'), findsOne);
      expect(it.calls.state.value, same(state));
    });
  });

  group('Power lines on a phone', () {
    late SceneApp it;
    setUp(() => it = SceneApp('power_lines'));

    testWidgets('has no switch for the light while the themes follow the day', (
      tester,
    ) async {
      await it.open(tester, size: phone);
      expect(find.byType(LightSwitch), findsOne);
      it.settings
        ..isTestVersion = true
        ..triesLater = true
        ..followsDay = true;
      await tester.pumpAndSettle();
      expect(find.byType(LightSwitch), findsNothing);
    });

    testWidgets('joins only from the tag, which says who records', (
      tester,
    ) async {
      await it.open(tester, size: phone);
      await it.show(tester, {
        'Workshop': {
          'mako': {'recording': true},
        },
        'Raid': {'tess': {}},
      });
      final words = find.text('Mako is recording this call. You join muted.');
      expect(words.hitTestable(), findsOne);
      await tester.tap(find.text('Tess'));
      await tester.pumpAndSettle();
      expect(it.calls.joined, isNull);
      await tapOn(tester, find.text('1 voice, connect').first);
      expect(it.session.callChannel!.id, 'Workshop');
    });

    for (final (size, text) in [
      (phone, 1.0),
      (const Size(360, 640), 1.5),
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
        final figure = find.byWidgetPredicate(
          (widget) => widget is CallerFigure && widget.caller.id == 'p28',
        );
        final sign = find.descendant(
          of: figure,
          matching: find.byIcon(Icons.warning_amber_rounded),
        );
        await tester.ensureVisible(sign);
        await tester.pumpAndSettle();
        expect(sign.hitTestable(), findsOne);
        expect(find.textContaining(RegExp('^and .* more')), findsOne);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
      'keeps the sign of someone who records where names do not fit',
      (tester) async {
        await it.open(tester, size: const Size(360, 640));
        await it.show(tester, {
          'Lounge': {
            for (var n = 0; n < 5; n++) 'p$n': {if (n == 4) 'recording': true},
          },
        });
        final sign = find.descendant(
          of: find.byType(CallerSigns),
          matching: find.byIcon(recordingIcon),
        );
        expect(sign.hitTestable(), findsOne);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('has its monitors and the light without touching the call', (
      tester,
    ) async {
      await it.open(tester, size: phone);
      await it.joinWorkshop(tester, {'mako': {}});
      final before = callOf(it);
      await tapOn(tester, find.text('Night'));
      expect(find.text('Day'), findsOne);
      await tapOn(tester, find.byKey(const ValueKey('monitor raids')));
      expect(find.byType(TimelineView), findsOne);
      expect(callOf(it), before);
    });
  });

  group('The Grim Engine on a phone', () {
    late SceneApp it;
    setUp(() => it = SceneApp('grim_engine'));

    testWidgets('joins only on the button that says so', (tester) async {
      await it.open(tester, size: phone);
      expect(it.session.callChannel, isNull);
      final join = find.text('Just join Workshop');
      await tester.scrollUntilVisible(
        join,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(it.session.callChannel, isNull);
      await tapOn(tester, join);
      expect(it.session.callChannel!.id, 'Workshop');
    });

    testWidgets('shows two rows of a full call, and the rest on a button', (
      tester,
    ) async {
      await it.open(tester, size: phone);
      await it.joinWorkshop(tester, {for (var n = 0; n < 10; n++) 'p$n': {}});
      expect(find.byType(Slider), findsNWidgets(6));
      final more = find.text('and 4 more');
      await tester.ensureVisible(more);
      await tapOn(tester, more);
      expect(find.byType(Slider), findsNWidgets(10));
    });

    testWidgets('hangs the cranks at one height', (tester) async {
      await it.open(tester, size: phone);
      await it.joinWorkshop(tester, {
        'mako': {},
        'tess': {'muted': true},
      });
      final cranks = find.byType(Slider);
      expect(
        tester.getTopLeft(cranks.first).dy,
        moreOrLessEquals(tester.getTopLeft(cranks.last).dy, epsilon: 4),
      );
    });

    testWidgets('says that the ping is unknown, not that there is no call', (
      tester,
    ) async {
      await it.open(tester, size: phone);
      await it.joinWorkshop(tester, {'mako': {}});
      await tester.scrollUntilVisible(
        find.text('Ping'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Unknown'), findsOne);
      expect(find.text('No call'), findsNothing);
    });

    testWidgets('opens a canticle as the usual page', (tester) async {
      await it.open(tester, size: phone);
      await tapOn(tester, find.textContaining('raids'));
      expect(find.byType(TimelineView), findsOne);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Choir of the still connected'), findsOne);
    });
  });

  for (final (size, scale) in [
    (phone, 1.0),
    (const Size(360, 600), 2.0),
    (const Size(844, 390), 1.0),
  ]) {
    testWidgets('Every hatch of the Grim Engine fits at $size, $scale, and '
        '"Back" closes it', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final it = SceneApp('grim_engine');
      await it.open(tester, size: size);
      await it.joinWorkshop(tester, {'mako': {}});
      for (final module in GrimModule.values) {
        GrimScope.of(tester.element(find.byType(Choir))).onRepair(module);
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
        expect(find.text(module.repair).hitTestable(), findsOne);
        expect(find.byType(EncryptionSign).hitTestable(), findsOne);
        final duck = find.text('Let the duck fix it');
        await tester.ensureVisible(duck);
        await tester.pump();
        expect(duck.hitTestable(), findsOne);
        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(Hatch), findsNothing);
      }
      // Lets the engine come to rest.
      await tester.pump(const Duration(minutes: 1));
      expect(it.session.callChannel!.id, 'Workshop');
    });
  }

  testWidgets('The line about the call says when the microphone is muted', (
    tester,
  ) async {
    final it = SceneApp('dive');
    // Held sideways, where all of the panel is one line.
    await it.open(tester, size: const Size(844, 390));
    await it.joinWorkshop(tester, {'mako': {}});
    Finder icon(IconData icon) => find.descendant(
      of: find.byType(MicrophoneSign),
      matching: find.byIcon(icon).hitTestable(),
    );
    Color colourOf(IconData sign) => tester.widget<Icon>(icon(sign)).color!;

    final palette = tester.element(find.byType(MicrophoneSign)).palette;
    expect(colourOf(Icons.mic), palette.listAccent);
    await it.calls.setMuted(true);
    await tester.pumpAndSettle();
    expect(icon(Icons.mic), findsNothing);
    expect(colourOf(Icons.mic_off_outlined), palette.listText);
    expect(find.text('You are muted').hitTestable(), findsOne);
  });

  for (final (interface, size) in const [
    (null, Size(390, 420)),
    (null, Size(600, 340)),
    (null, phone),
    ('dive', Size(844, 390)),
    // Here the list of channels and the open one stand side by side.
    (null, Size(844, 390)),
  ]) {
    testWidgets(
      'The panel of the call keeps every sign in ${interface ?? 'the '
              'normal view'} at $size',
      (tester) async {
        final it = SceneApp('dive')..settings.interface = interface;
        await it.open(tester, size: size);
        await it.joinWorkshop(tester, {'mako': {}});
        await it.show(tester, {
          'Workshop': {
            'ann': {'priority': true},
            'mako': {},
          },
        });
        final more = find.descendant(
          of: find.byType(CallBar),
          matching: find.text('More'),
        );
        // Beside the open channel, the signs scroll and the buttons never do.
        final scrolls = interface == null && size.width > 800;
        Future<void> hasAll() async {
          expect(tester.takeException(), isNull);
          expect(find.bySemanticsLabel('Mute').hitTestable(), findsOne);
          expect(find.bySemanticsLabel('Leave call').hitTestable(), findsOne);
          for (final one in [
            more,
            find.byType(MicrophoneSign),
            find.byType(EncryptionSign),
            find.text('You are a priority speaker'),
          ]) {
            if (scrolls) {
              await tester.ensureVisible(one);
              await tester.pumpAndSettle();
            }
            expect(one.hitTestable(), findsOne);
          }
        }

        await hasAll();
        it.calls.watching.state.value = const WatchState(
          watched: [
            WatchedShare(
              id: 1,
              channelId: 'Workshop',
              userId: 'mako',
              name: 'Mako',
              phase: WatchPhase.watching,
            ),
          ],
        );
        await tester.pumpAndSettle();
        if (scrolls) {
          await tester.ensureVisible(find.byType(WatchPanel));
          await tester.pumpAndSettle();
        }
        expect(find.byType(WatchPanel).hitTestable(), findsOne);
        await hasAll();
      },
    );
  }

  final forPhones = [
    for (final one in interfaces)
      if (one.phone != null) one,
  ];
  for (final one in forPhones) {
    group('${one.name} on a phone', () {
      late SceneApp it;
      setUp(() => it = SceneApp(one.id));

      testWidgets('never touches the call when it is chosen or left', (
        tester,
      ) async {
        await it.open(tester, size: phone);
        await it.joinWorkshop(tester, {'mako': {}});
        await it.calls.setMuted(true);
        await tester.pumpAndSettle();
        final before = callOf(it);
        for (final id in [null, one.id, null, one.id]) {
          it.settings.interface = id;
          await tester.pumpAndSettle();
          expect(callOf(it), before);
        }
        await tapOn(tester, normalView);
        expect(it.settings.interface, isNull);
        expect(callOf(it), before);
      });

      for (final scale in [1.0, 2.0]) {
        testWidgets('makes room for the keyboard, not at the cost of a sign, '
            '$scale', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final semantics = tester.ensureSemantics();
          await it.open(tester, size: const Size(360, 640));
          await it.joinWorkshop(tester, {
            'mako': {'recording': true},
          });
          it.calls.showRecordings(const [
            RecordingSign(id: 't1', personId: 'mako:1'),
          ]);
          await tester.pumpAndSettle();
          final before = tester.getSize(find.byType(CallBar)).height;
          tester.view.viewInsets = const FakeViewPadding(bottom: 280);
          addTearDown(tester.view.resetViewInsets);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            tester.getSize(find.byType(CallBar)).height,
            lessThan(before - 40),
          );
          expect(find.byType(EncryptionSign).hitTestable(), findsOne);
          expect(find.byType(RecordingPanel).hitTestable(), findsOne);
          for (final label in ['Mute', RegExp('^Deafen'), 'Leave call']) {
            expect(find.bySemanticsLabel(label).hitTestable(), findsOne);
          }
          semantics.dispose();
        });
      }

      for (final (size, scale) in [
        (const Size(844, 390), 1.0),
        (const Size(360, 640), 1.0),
        (const Size(360, 640), 2.0),
      ]) {
        testWidgets(
          'keeps the notice of a badge off the call at $size, $scale, '
          'beside the keyboard',
          (tester) async {
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            it.settings
              ..isTestVersion = true
              ..triesLater = true;
            final badges = it.api.badges;
            badges.putOn(
              'ann',
              badges.put('🧭', 'Lost again', isGiven: true),
              state: BadgeState.waiting,
            );
            await it.open(tester, size: size);
            await it.joinWorkshop(tester, {'mako': {}});
            tester.view.viewInsets = const FakeViewPadding(bottom: 200);
            addTearDown(tester.view.resetViewInsets);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(find.text('Look at it'), findsOne);
            expect(
              tester.getRect(find.byType(CallBar)).top,
              greaterThanOrEqualTo(
                tester
                    .getRect(
                      find.ancestor(
                        of: find.byType(OfferNotice),
                        matching: find.byType(MoreBelow),
                      ),
                    )
                    .bottom,
              ),
            );
            final semantics = tester.ensureSemantics();
            for (final label in ['Mute', RegExp('^Deafen'), 'Leave call']) {
              expect(find.bySemanticsLabel(label).hitTestable(), findsOne);
            }
            semantics.dispose();
          },
        );
      }

      for (final (size, scale) in [
        for (final size in _sizes) (size, 1.0),
        (phone, 1.5),
        (phone, 2.0),
      ]) {
        testWidgets('keeps the call and its signs in reach at $size, $scale', (
          tester,
        ) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final semantics = tester.ensureSemantics();
          await it.open(tester, size: size);
          await it.joinWorkshop(tester, {
            for (var n = 0; n < 24; n++)
              'p$n': {if (n == 23) 'recording': true},
          });
          it.calls.showRecordings(const [
            RecordingSign(id: 't1', personId: 'p23:1'),
          ]);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(normalView.hitTestable(), findsOne);
          expect(find.byType(EncryptionSign).hitTestable(), findsOne);
          expect(find.byType(RecordingPanel).hitTestable(), findsOne);
          // The notice can be closed, and then something else has to say it.
          await tapOn(tester, find.byTooltip('Close this message'));
          expect(find.byType(RecordingPanel).hitTestable(), findsOne);
          for (final label in [
            RegExp('^(Mute|Unmute)'),
            RegExp('^(Deafen|Undeafen)'),
            RegExp('^Leave'),
          ]) {
            expect(
              find.bySemanticsLabel(label).hitTestable(),
              findsWidgets,
              reason: '$label',
            );
          }
          semantics.dispose();
        });
      }
    });
  }
}
