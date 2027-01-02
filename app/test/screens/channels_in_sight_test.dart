import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/friends/friends.dart';
import 'package:null9/plex/plex_account.dart';
import 'package:null9/requests/seerr_accounts.dart';
import 'package:null9/screens/call_bar.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../direct/direct_app.dart';
import '../fake_secret_store.dart';

const _small = Size(1280, 720);

final _list = find.byType(ChannelList);
Finder _row(String name) =>
    find.descendant(of: _list, matching: find.text(name));

/// Whether all of the row can be seen.
bool _isInSight(WidgetTester tester, String name) {
  final row = _row(name);
  if (row.evaluate().isEmpty) return false;
  final list = tester.getRect(_list), it = tester.getRect(row);
  return it.top >= list.top && it.bottom <= list.bottom;
}

/// Two voice channels, 40 text channels, and a group below them with one voice channel.
ServerDetails _long({String? seerrAddress, bool hasEvents = false}) {
  Channel channel(String name, ChannelKind kind, {String? group}) => Channel(
    id: name,
    name: name,
    kind: kind,
    permissions: all,
    groupId: group,
  );
  return ServerDetails(
    id: 's1',
    seerrAddress: seerrAddress,
    hasEvents: hasEvents,
    hasWall: hasEvents,
    hasStats: hasEvents,
    name: 'nullHybrid',
    seq: 100,
    ownerId: 'ann',
    permissions: all,
    roles: roles,
    groups: const [Group(id: 'staff', name: 'Staff', permissions: all)],
    channels: [
      channel('lounge', ChannelKind.voice),
      channel('den', ChannelKind.voice),
      for (var n = 1; n <= 40; n++) channel('text $n', ChannelKind.text),
      channel('desk', ChannelKind.voice, group: 'staff'),
      channel('notes', ChannelKind.text, group: 'staff'),
    ],
  );
}

void main() {
  /// Every line and part above the channels has to be turned on here. The limits are in
  /// docs/design/where-things-go.md. If this fails, what is new there belongs somewhere else.
  testDesktop('the first voice channel is in sight below everything above it', (
    tester,
  ) async {
    // The stand-in of the tests is wider, so that some of it takes two lines.
    final font = File('fonts/AtkinsonHyperlegibleNext.ttf').readAsBytesSync();
    await tester.runAsync(
      (FontLoader(
        Palette.textFont,
      )..addFont(Future.value(ByteData.sublistView(font)))).load,
    );
    final it = await openDirect(
      tester,
      size: _small,
      chats: (direct) => [
        for (final person in [tess, mako, vee])
          FakeChat(others: [person], direct: direct),
      ],
      before: (it) {
        final plex = it.plex = PlexAccount(
          settings: it.settings,
          store: FakeSecretStore(),
          openPage: (_) async => true,
        );
        it.seerr = SeerrAccounts(plex: plex, store: FakeSecretStore());
        it.settings
          ..triesLater = true
          ..look = Look.standard.copyWith(spacing: Spacing.compact);
        it.api
          ..friendLists = const FriendLists()
          ..serverList = [
            _long(
              seerrAddress: 'https://requests.example.org',
              hasEvents: true,
            ),
          ];
      },
    );
    final room = it.session.server!.channels.firstWhere(
      (channel) => channel.kind == ChannelKind.voice,
    );
    await it.session.joinCall(room);
    await tester.pumpAndSettle();
    expect(find.byType(CallBar), findsOneWidget);
    // The list has scrolled to the call. This is about how it is without that.
    tester
        .state<ScrollableState>(
          find.descendant(of: _list, matching: find.byType(Scrollable)).first,
        )
        .position
        .jumpTo(0);
    await tester.pumpAndSettle();

    for (final line in [
      'Streams',
      'Requests on Plex',
      'Threads',
      'Events',
      'Memories',
      'Friends',
      'Direct messages',
      'Tess',
      'Mako',
      'Vee',
      'All conversations',
    ]) {
      expect(_row(line), findsOneWidget, reason: line);
    }
    expect(_isInSight(tester, room.name), isTrue);
  });

  group('After joining a call', () {
    late OpenApp it;
    setUp(() => it = OpenApp()..api.serverList = [_long()]);

    Channel channel(String id) =>
        it.session.server!.channels.firstWhere((one) => one.id == id);

    Future<void> join(WidgetTester tester, String id) async {
      await it.session.joinCall(channel(id));
      await tester.pumpAndSettle();
    }

    Future<void> tell(
      WidgetTester tester,
      Map<String, Map<String, Map<String, Object>>> calls,
    ) {
      it.live.push({
        'type': 'presence',
        'server_id': 's1',
        'online': ['ann', 'tess', 'mako', 'vee'],
        'calls': calls,
      });
      return tester.pumpAndSettle();
    }

    const everyone = {
      'ann': <String, Object>{},
      'mako': <String, Object>{},
      'tess': <String, Object>{},
      'vee': <String, Object>{},
    };

    Future<void> scroll(WidgetTester tester, double by) async {
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(mouse.hover(tester.getCenter(_list)));
      await tester.sendEventToBinding(mouse.scroll(Offset(0, by)));
      await tester.pumpAndSettle();
    }

    testDesktop('the channel far down in the list is in sight', (tester) async {
      await it.open(tester, size: _small);
      expect(_isInSight(tester, 'desk'), isFalse);
      await join(tester, 'desk');
      expect(_isInSight(tester, 'desk'), isTrue);
    });

    testDesktop('the channel far up in the list is in sight', (tester) async {
      await it.open(tester, size: _small);
      await scroll(tester, 5000);
      expect(_isInSight(tester, 'lounge'), isFalse);
      await join(tester, 'lounge');
      expect(_isInSight(tester, 'lounge'), isTrue);
    });

    testDesktop('the first people in it are in sight too', (tester) async {
      await it.open(tester, size: _small);
      await join(tester, 'desk');
      await tell(tester, {'desk': everyone});
      for (final name in ['desk', 'Ann', 'Mako', 'Tess']) {
        expect(_isInSight(tester, name), isTrue, reason: name);
      }
    });

    testDesktop('they stay in sight while the call panel asks something', (
      tester,
    ) async {
      await it.open(tester, size: _small);
      await join(tester, 'desk');
      await tell(tester, {'desk': everyone});
      final before = tester.getRect(_list).height;
      await tell(tester, {
        'desk': {
          ...everyone,
          'mako': {
            'sharing_screen': true,
            'watch_groups': ['group'],
          },
        },
      });
      expect(find.text("Watch Mako's screen"), findsOneWidget);
      expect(tester.getRect(_list).height, lessThan(before));
      for (final name in ['desk', 'Ann', 'Mako', 'Tess']) {
        expect(_isInSight(tester, name), isTrue, reason: name);
      }
    });

    testDesktop('whoever scrolls away from it is left alone', (tester) async {
      await it.open(tester, size: _small);
      await join(tester, 'desk');
      await scroll(tester, -5000);
      expect(_isInSight(tester, 'lounge'), isTrue);
      await tell(tester, {'desk': everyone, 'den': everyone});
      expect(_isInSight(tester, 'lounge'), isTrue);
      expect(_isInSight(tester, 'desk'), isFalse);
    });

    testDesktop('moving to another channel brings that one in sight', (
      tester,
    ) async {
      await it.open(tester, size: _small);
      await join(tester, 'desk');
      await scroll(tester, -5000);
      await scroll(tester, 300);
      await join(tester, 'lounge');
      expect(_isInSight(tester, 'lounge'), isTrue);
    });

    testDesktop('the channel can be renamed, and stays in sight', (
      tester,
    ) async {
      await it.open(tester, size: _small);
      await join(tester, 'desk');
      await tester.tap(_row('desk'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      expect(find.text('New name for desk'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tell(tester, {'desk': everyone});
      expect(_isInSight(tester, 'Tess'), isTrue);
    });
  });
}
