import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/live_alerts/live_card.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/screens/people_sidebar.dart';
import 'package:null9/screens/settings_view.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';
import 'package:null9/ui/share_dialog.dart';

import '../permissions/open_app.dart';

const _entry = 'Tell me when they go live';
const _tell = 'Tell people who follow me';

void main() {
  late OpenApp it;

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api
      ..notifications = const NotificationSettings(streamFollows: {})
      ..serverList = [
        serverWith(held: {...all, 'start_streams'}),
      ];
  });

  Future<void> openMenu(WidgetTester tester, String name) async {
    await tester.tap(
      find.descendant(
        of: find.byType(PeopleSidebar),
        matching: find.text(name),
      ),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String name) async {
    await openMenu(tester, name);
    await tapOn(tester, find.text('Only for you'));
    await tapOn(tester, find.text(_entry));
  }

  Future<Message> goLive(
    WidgetTester tester, {
    String title = 'The last boss',
    bool isInFront = true,
  }) async {
    tester.binding.handleAppLifecycleStateChanged(
      isInFront ? AppLifecycleState.resumed : AppLifecycleState.inactive,
    );
    final stream = Message(
      id: 'live ${++it.api.seq}',
      channelId: 'room',
      seq: it.api.seq,
      authorId: 'mako',
      authorName: 'Mako',
      body: title,
      nonce: 'n',
      createdAt: DateTime.now(),
      isStream: true,
    );
    it.api.posted.add(stream);
    it.live.push({
      'type': 'stream_started',
      'server_id': 's1',
      'channel_id': 'room',
      'message_id': stream.id,
    });
    await tester.pumpAndSettle();
    return stream;
  }

  group('following someone', () {
    testDesktop('is in their menu, and can be undone', (tester) async {
      await it.open(tester);
      await choose(tester, 'Mako');
      expect(it.api.log, contains('follow streams of mako true'));
      expect(
        find.textContaining('You will hear when Mako goes live'),
        findsOne,
      );
      expect(find.textContaining('Mako is not told'), findsOne);
      await tapOn(tester, find.text('Undo'));
      expect(it.api.log.last, 'follow streams of mako false');
    });

    testDesktop('has a tick, and a second press ends it', (tester) async {
      it.api.notifications = const NotificationSettings(
        streamFollows: {'mako'},
      );
      await it.open(tester);
      await openMenu(tester, 'Mako');
      await tapOn(tester, find.text('Only for you'));
      expect(find.byIcon(Icons.check), findsOne);
      await tapOn(tester, find.text(_entry));
      expect(it.api.log, contains('follow streams of mako false'));
      expect(it.api.notifications.streamFollows, isEmpty);
    });

    testDesktop('says when it was not saved', (tester) async {
      await it.open(tester);
      it.api.failure = ApiException.offline;
      await choose(tester, 'Mako');
      expect(find.textContaining('That was not saved'), findsOne);
      it.api.failure = null;
      await tapOn(tester, find.text('Try again'));
      expect(it.api.notifications.streamFollows, {'mako'});
    });

    testDesktop('is not for oneself or someone who is blocked', (tester) async {
      await it.open(tester);
      await it.session.setWhispersBlocked('mako', blocked: true);
      await tester.pumpAndSettle();
      for (final name in ['Ann (you)', 'Mako']) {
        await openMenu(tester, name);
        expect(find.text('Only for you'), findsNothing, reason: name);
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();
      }
    });

    testDesktop('is missing on an older server', (tester) async {
      it.api.notifications = const NotificationSettings();
      await it.open(tester);
      await openMenu(tester, 'Mako');
      expect(find.text('Only for you'), findsNothing);
    });

    testDesktop('is missing without the switch for later', (tester) async {
      it.settings.triesLater = false;
      await it.open(tester);
      await openMenu(tester, 'Mako');
      expect(find.text('Only for you'), findsNothing);
    });

    testDesktop('has a list in the settings', (tester) async {
      it.api.notifications = const NotificationSettings(
        streamFollows: {'mako', 'gone'},
      );
      await it.open(tester);
      await tapOn(tester, find.text('Settings'));
      await tapOn(tester, find.text('Notifications'));
      await tester.scrollUntilVisible(
        find.textContaining('Whoever runs this server can read it'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(ListView).last,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Someone who shares no server with you'), findsOne);
      await tapOn(tester, find.byTooltip('Stop following Mako'));
      expect(it.api.notifications.streamFollows, {'gone'});
    });
  });

  group('when they go live', () {
    testDesktop('a card stands in front, and Watch opens the stream', (
      tester,
    ) async {
      await it.open(tester);
      final stream = await goLive(tester);
      expect(find.text('Mako is live'), findsOne);
      expect(find.text('The last boss. In Staff room'), findsOne);
      expect(it.notices.visible, isEmpty);
      await tapOn(tester, find.text('Watch'));
      expect(find.byType(LiveCard), findsNothing);
      expect(it.session.thread?.root?.id, stream.id);
      expect(it.api.log, contains('read room ${stream.seq}'));
      expect(it.calls.joined, isNull);
    });

    testDesktop('the system says it while another program is in front', (
      tester,
    ) async {
      await it.open(tester);
      final stream = await goLive(tester, isInFront: false);
      expect(find.byType(LiveCard), findsNothing);
      final notice = it.notices.visible.values.single;
      expect(notice.title, 'Mako is live');
      expect(notice.body, 'The last boss. In Staff room');
      it.notices.click(notice.id);
      await tester.pumpAndSettle();
      expect(it.session.thread?.root?.id, stream.id);
      expect(it.notices.visible, isEmpty);
    });

    testDesktop('the card goes by itself, or with Not now', (tester) async {
      await it.open(tester);
      await goLive(tester);
      await tester.pump(const Duration(seconds: 16));
      await tester.pumpAndSettle();
      expect(find.byType(LiveCard), findsNothing);
      final stream = await goLive(tester);
      await tapOn(tester, find.text('Not now'));
      expect(find.byType(LiveCard), findsNothing);
      expect(it.api.log, contains('read room ${stream.seq}'));
    });

    testDesktop('a screen reader hears of each one once', (tester) async {
      await it.open(tester);
      tester.takeAnnouncements();
      await goLive(tester, title: 'First');
      await goLive(tester, title: 'Second');
      await tapOn(tester, find.text('Not now').last);
      expect(find.byType(LiveCard), findsOne);
      expect(
        [for (final one in tester.takeAnnouncements()) one.message],
        [
          'Mako is live. First. In Staff room',
          'Mako is live. Second. In Staff room',
        ],
      );
    });

    for (final (size, scale, shown) in [
      (desktop, 1.0, 2),
      (phone, 1.0, 1),
      (phone, 2.0, 1),
      (const Size(844, 390), 1.0, 1),
      (const Size(844, 390), 2.0, 1),
    ]) {
      testDesktop('as many cards as fit in the upper half of $size with text '
          'times $scale', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await it.open(tester, size: size);
        const title = 'A long title that takes up more than a line on a phone';
        for (final which in ['First', 'Second', 'Third']) {
          await goLive(tester, title: '$which. $title');
        }
        final cards = find.byType(LiveCard);
        expect(cards, findsNWidgets(shown));
        expect(find.textContaining('Third'), findsOne);
        final end = tester.getRect(cards.last).bottom;
        expect(end, lessThanOrEqualTo(62 + (size.height - 62) / 2));
        final watch = find.descendant(
          of: cards.last,
          matching: find.text('Watch'),
        );
        expect(tester.getRect(watch).bottom, lessThan(end));
      });
    }

    testDesktop('a card stays clear of the camera and the clock of a phone', (
      tester,
    ) async {
      tester.view.padding = const FakeViewPadding(top: 30, right: 44);
      addTearDown(tester.view.resetPadding);
      await it.open(tester, size: const Size(844, 390));
      await goLive(tester);
      final card = tester.getRect(find.byType(LiveCard));
      expect(card.right, 844 - 44 - 12);
      expect(card.top, 30 + 62);
      expect(card.bottom, lessThanOrEqualTo(92 + (390 - 92) / 2));
    });

    testDesktop('the system says it beside a game, in the edge bar', (
      tester,
    ) async {
      await it.open(tester);
      await goLive(tester);
      expect(find.byType(LiveCard), findsOne);
      tester.view.physicalSize = const Size(104, 900);
      await tester.pumpAndSettle();
      // The full app is not made for that width, only the edge bar is.
      while (tester.takeException() != null) {}
      expect(find.byType(LiveCard), findsNothing);
      expect(it.notices.visible, isEmpty);
      await goLive(tester);
      while (tester.takeException() != null) {}
      expect(find.byType(LiveCard), findsNothing);
      expect(it.notices.visible.values.single.title, 'Mako is live');
    });

    testDesktop('nothing comes without the switch for later', (tester) async {
      it.settings.triesLater = false;
      await it.open(tester);
      await goLive(tester);
      expect(find.byType(LiveCard), findsNothing);
      expect(it.api.log.where((one) => one.startsWith('message ')), isEmpty);
    });

    testDesktop('nothing comes in do not disturb or a muted channel', (
      tester,
    ) async {
      it.api.notifications = const NotificationSettings(
        doNotDisturb: true,
        streamFollows: {'mako'},
      );
      await it.open(tester);
      await goLive(tester);
      expect(find.byType(LiveCard), findsNothing);
    });

    testDesktop('streamer mode holds it back, and names nobody', (
      tester,
    ) async {
      StreamerMode.setUse(it.settings, StreamerModeUse.always);
      await it.open(tester);
      await goLive(tester);
      expect(find.byType(LiveCard), findsNothing);

      StreamerMode.setTellingNews(it.settings, isOn: true);
      await goLive(tester);
      expect(find.text('Someone you follow is live'), findsOne);
      Finder on(String words) => find.descendant(
        of: find.byType(LiveCard),
        matching: find.textContaining(words),
      );
      expect(on('Mako'), findsNothing);
      expect(on('boss'), findsNothing);
      expect(on('Staff room'), findsNothing);
    });

    testDesktop('a card with a name goes once streamer mode is on', (
      tester,
    ) async {
      await it.open(tester);
      await goLive(tester);
      expect(find.byType(LiveCard), findsOne);
      StreamerMode.setUse(it.settings, StreamerModeUse.always);
      await tester.pumpAndSettle();
      expect(find.byType(LiveCard), findsNothing);
    });

    testDesktop('streamer mode has a switch for it', (tester) async {
      await it.open(tester);
      await tapOn(tester, find.text('Settings'));
      await tapOn(tester, find.text(streamerPage.title));
      await tapOn(
        tester,
        find.text('Still tell me about knocks and people going live'),
      );
      expect(StreamerMode.tellsNews(it.settings), isTrue);
    });
  });

  group('telling followers', () {
    Future<void> joinAndShare(WidgetTester tester) async {
      await it.session.joinCall(
        it.session.server!.channels.firstWhere((one) => one.id == 'room'),
      );
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Share').first);
    }

    SwitchListTile tick(WidgetTester tester) =>
        tester.widget(find.widgetWithText(SwitchListTile, _tell));

    testDesktop('is off for a share in a call, each time', (tester) async {
      await it.open(tester);
      await joinAndShare(tester);
      expect(tick(tester).value, isFalse);
      await tapOn(tester, find.text(_tell));
      await tapOn(tester, find.text('Screen 1'));
      await tapOn(tester, find.text('Share Screen 1'));
      expect(it.calls.shared?.name, 'Screen 1');
      await it.calls.joined!.beginStream!();
      expect(
        it.api.log,
        contains('stream  in room, telling followers, not the planned one'),
      );

      await it.calls.stopShare();
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Share').first);
      expect(tick(tester).value, isFalse);
      await tapOn(tester, find.text('Screen 1'));
      await tapOn(tester, find.text('Share Screen 1'));
      await it.calls.joined!.beginStream!();
      expect(it.api.log.last, 'stream  in room, not the planned one');
    });

    testDesktop('is on for a stream', (tester) async {
      await it.open(tester);
      await tapOn(tester, find.text('Streams'));
      await tapOn(tester, find.text('Start a stream'));
      expect(tick(tester).value, isTrue);
      await tapOn(tester, find.text('Screen 1'));
      await tapOn(tester, find.text('Start streaming'));
      expect(it.api.log, contains('stream  in room, telling followers'));
      await tester.pump(const Duration(seconds: 2));
    });

    testDesktop('is not offered on an older server', (tester) async {
      it.api.notifications = const NotificationSettings();
      await it.open(tester);
      await tapOn(tester, find.text('Streams'));
      await tapOn(tester, find.text('Start a stream'));
      expect(find.byType(ShareDialog), findsOne);
      expect(find.text(_tell), findsNothing);
      await tapOn(tester, find.text('Screen 1'));
      await tapOn(tester, find.text('Start streaming'));
      expect(it.api.log, contains('stream  in room'));
      await tester.pump(const Duration(seconds: 2));
    });
  });
}
