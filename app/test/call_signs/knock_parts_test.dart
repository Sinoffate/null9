import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call_signs/knock_parts.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../interfaces/command_line_test.dart' show run;
import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

const _insider = {'view_channel', 'send_messages', 'connect', 'speak'};

void main() {
  late OpenApp it;

  void put(Channel room, {bool hasLounge = false}) {
    final server = serverWith(ownerId: 'mako', held: _insider);
    it.api.serverList = [
      server.withChannels([
        for (final channel in server.channels)
          if (channel.kind == ChannelKind.text) channel,
        room,
        if (hasLounge)
          const Channel(
            id: 'lounge',
            name: 'Lounge',
            kind: ChannelKind.voice,
            allowsVisitors: false,
            permissions: _insider,
          ),
      ]),
    ];
  }

  Channel staffRoom({bool isMine = false, bool allows = true}) => Channel(
    id: 'room',
    name: 'Staff room',
    kind: ChannelKind.voice,
    allowsVisitors: allows,
    permissions: isMine ? _insider : const {'view_channel', 'speak'},
  );
  const match = Channel(
    id: 'room',
    name: 'Match 2',
    kind: ChannelKind.voice,
    allowsVisitors: false,
    temporary: Temporary(maxPeople: 2),
    permissions: _insider,
  );

  setUp(() {
    it = OpenApp()
      ..watcher = FakeWatcher()
      ..settings.isTestVersion = true
      ..settings.triesLater = true;
  });

  Future<void> tell(
    WidgetTester tester,
    Map<String, Map<String, Json>> calls,
  ) async {
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'tess', 'mako'],
      'calls': calls,
    });
    await tester.pumpAndSettle();
  }

  Finder inList(Finder what) =>
      find.descendant(of: find.byType(ChannelList), matching: what);

  Future<void> letIn(WidgetTester tester) async {
    it.live.push({
      'type': 'knock_let_in',
      'channel_id': 'room',
      'by': 'mako',
      'seconds_left': 120,
    });
    await tester.pumpAndSettle();
  }

  Iterable<String> asked() => it.api.log.where(
    (one) =>
        one.contains('knock ') ||
        one.startsWith('let in') ||
        one.startsWith('call '),
  );

  group('outside', () {
    Future<void> look(
      WidgetTester tester, {
      String name = 'Staff room',
      Size size = desktop,
    }) async {
      await it.open(tester, size: size);
      await tell(tester, {
        'room': {'tess': {}, 'mako': {}},
      });
      it.api.log.clear();
      await tapOn(tester, inList(find.text(name)));
    }

    testDesktop('the page of a private channel lets one knock and join', (
      tester,
    ) async {
      put(staffRoom());
      await look(tester);
      expect(find.text('You may not join Staff room'), findsOne);
      expect(
        find.text(
          'Tess and Mako are in there. You can knock and ask to come in.',
        ),
        findsOne,
      );
      expect(find.textContaining('whoever runs this server'), findsOne);
      await tester.enterText(
        find.descendant(
          of: find.byType(KnockDoor),
          matching: find.byType(TextField),
        ),
        'About the raid ',
      );
      await tapOn(tester, button('Knock'));
      expect(asked(), ['knock room About the raid']);
      expect(find.text('You knocked on Staff room'), findsOne);

      await letIn(tester);
      expect(find.text('Mako let you in'), findsOne);
      expect(find.byType(SnackBar), findsNothing);
      expect(asked().length, 1, reason: 'it joins nothing by itself');
      await tapOn(tester, button('Join'));
      expect(asked().last, 'call room');
      expect(it.calls.state.value.isMuted, true);
    });

    testDesktop('taking it back shows the first page again', (tester) async {
      put(staffRoom());
      await look(tester);
      await tapOn(tester, button('Knock'));
      await tapOn(tester, button('Take it back'));
      expect(asked().last, 'take knock back room');
      expect(find.text('You may not join Staff room'), findsOne);
    });

    testDesktop('nobody says who refused, and one waits a while', (
      tester,
    ) async {
      put(staffRoom());
      await look(tester);
      await tapOn(tester, button('Knock'));
      await tester.pump(const Duration(minutes: 2));
      expect(find.text('Nobody could let you in just now'), findsOne);
      expect(find.text('You can knock again in 5 minutes.'), findsOne);
      expect(isEnabled(tester, 'Knock'), false);
      await tester.pump(const Duration(minutes: 5));
      expect(isEnabled(tester, 'Knock'), true);
    });

    testDesktop('with nobody inside there is nobody to knock for', (
      tester,
    ) async {
      put(staffRoom());
      await look(tester);
      await tell(tester, {});
      expect(find.textContaining('Nobody is in there.'), findsOne);
      expect(isEnabled(tester, 'Knock'), false);
    });

    testDesktop('someone in another call reads which one they would leave', (
      tester,
    ) async {
      put(staffRoom(), hasLounge: true);
      await it.open(tester);
      await tapOn(tester, inList(find.text('Lounge')));
      await tell(tester, {
        'lounge': {'ann': {}},
        'room': {'mako': {}},
      });
      await tapOn(tester, inList(find.text('Staff room')));
      await tapOn(tester, button('Knock'));
      await tapOn(tester, inList(find.text('netcode')));
      await letIn(tester);
      expect(find.text('Mako let you in to Staff room'), findsOne);
      await tapOn(tester, find.text('Show'));
      expect(find.textContaining('You are in Lounge now'), findsOne);
      await tapOn(tester, button('No, thanks'));
      expect(find.text('You may not join Staff room'), findsOne);
      expect(it.session.callChannel!.id, 'lounge');
    });

    testDesktop('a full channel opens its page instead of failing to join', (
      tester,
    ) async {
      put(match);
      await look(tester, name: 'Match 2');
      expect(asked(), isEmpty);
      expect(find.text('Match 2 is full'), findsOne);
      expect(find.textContaining('2 of 2 people are in there.'), findsOne);
      await tell(tester, {
        'room': {'tess': {}},
      });
      expect(button('Join call'), findsOne);
    });

    testDesktop('the menu of the channel leads to the page', (tester) async {
      put(staffRoom());
      await it.open(tester);
      await tester.tap(
        inList(find.text('Staff room')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tapOn(tester, find.widgetWithText(MenuItemButton, 'Knock'));
      expect(find.byType(KnockDoor), findsOne);
      expect(asked(), isEmpty);
    });

    testDesktop(
      'switched off, or without the switch for later, nothing is new',
      (tester) async {
        put(staffRoom(allows: false));
        await look(tester);
        expect(find.textContaining('You may not join calls here.'), findsOne);
        expect(find.byType(KnockDoor), findsNothing);
        it.settings.triesLater = false;
        await tester.pumpAndSettle();
        expect(find.byType(KnockDoor), findsNothing);
      },
    );

    testDesktop('"/knock" does it too', (tester) async {
      put(staffRoom());
      it.settings.interface = commandLineInterface.id;
      await it.open(tester);
      await tell(tester, {
        'room': {'mako': {}},
      });
      it.api.log.clear();
      await run(tester, '/knock Staff room');
      expect(asked(), ['knock room ']);
    });
  });

  group('inside', () {
    Future<void> join(
      WidgetTester tester, {
      Channel? channel,
      Size size = desktop,
    }) async {
      final room = channel ?? staffRoom(isMine: true);
      put(room);
      await it.open(tester, size: size);
      await tapOn(tester, inList(find.text(room.name)));
      CallPerson someone(String id, String name, {bool isMe = false}) =>
          CallPerson(
            id: '$id:1',
            name: name,
            isMe: isMe,
            isMuted: false,
            isEncrypted: true,
          );
      it.calls.state.value = CallState(
        phase: CallPhase.inCall,
        people: [someone('ann', 'Ann', isMe: true), someone('mako', 'Mako')],
        notPrivate: null,
      );
      await tell(tester, {
        'room': {'ann': {}, 'mako': {}},
      });
      it.api.log.clear();
    }

    Future<void> hear(
      WidgetTester tester,
      String name, {
      String words = '',
    }) async {
      it.live.push({
        'type': 'knock',
        'channel_id': 'room',
        'user_id': name.toLowerCase(),
        'user_name': name,
        'username': '${name.toLowerCase()}92',
        'message': words,
        'seconds_left': 120,
      });
      await tester.pumpAndSettle();
    }

    testDesktop('the page says who knocks, and what letting them in means', (
      tester,
    ) async {
      await join(tester);
      await hear(tester, 'Dax', words: 'Got a minute?');
      expect(find.text('Dax knocks'), findsOne);
      expect(find.text('@dax92'), findsOne);
      expect(find.text('“Got a minute?”'), findsOne);
      expect(
        find.text('They could stay until they leave or the call ends.'),
        findsOne,
      );
      expect(it.knockSounds, 1);
      await tapOn(tester, button('Let in'));
      expect(asked(), ['let in room dax']);
      expect(find.text('Dax knocks'), findsNothing);
    });

    testDesktop('"Not now" sends nothing', (tester) async {
      await join(tester);
      await hear(tester, 'Dax');
      await tapOn(tester, button('Not now'));
      expect(find.text('Dax knocks'), findsNothing);
      expect(it.api.log, isEmpty);
    });

    testDesktop('a full channel says that it makes room', (tester) async {
      await join(tester, channel: match);
      await hear(tester, 'Vee');
      expect(
        find.text('Match 2 is full, 2 of 2. This makes room for one more.'),
        findsOne,
      );
    });

    testDesktop('more than three show as a number', (tester) async {
      await join(tester);
      for (final name in ['Dax', 'Eve', 'Fay', 'Gus']) {
        await hear(tester, name);
      }
      expect(find.text('4 people knock'), findsOne);
      expect(find.text('Dax knocks'), findsNothing);
      await tapOn(tester, button('Show who'));
      expect(find.text('Dax knocks'), findsOne);
      expect(tester.takeException(), null);
    });

    testDesktop('elsewhere, the panel of the call shows the first one', (
      tester,
    ) async {
      await join(tester);
      await tapOn(tester, inList(find.text('netcode')));
      await hear(tester, 'Dax');
      await hear(tester, 'Eve');
      expect(find.byType(KnockPanel), findsOne);
      expect(find.text('Dax knocks'), findsOne);
      expect(find.text('Eve knocks'), findsNothing);
      expect(find.text('Someone else knocks too.'), findsOne);
      it.api.knockFailure = ApiException.offline;
      await tapOn(tester, button('Let in'));
      expect(find.text('That did not work. Try again.'), findsOne);
      it.api.knockFailure = null;
      await tapOn(tester, button('Let in'));
      expect(find.text('Eve knocks'), findsOne);
    });

    testDesktop('streamer mode holds knocks back', (tester) async {
      await join(tester);
      StreamerMode.setUse(it.settings, StreamerModeUse.always);
      await tester.pumpAndSettle();
      await hear(tester, 'Dax');
      expect(find.text('Dax knocks'), findsNothing);
      expect(it.knockSounds, 0);
      await tapOn(tester, inList(find.text('netcode')));
      expect(find.byType(KnockPanel), findsNothing);

      StreamerMode.setTellingNews(it.settings, isOn: true);
      await tester.pumpAndSettle();
      expect(find.text('Someone knocks'), findsOne);
      expect(find.text('Dax knocks'), findsNothing);
      expect(button('Let in'), findsNothing);
      await tapOn(tester, button('See who'));
      expect(find.text('Dax knocks'), findsOne);
      expect(button('Let in'), findsOne);
    });

    testDesktop('everyone sees who is there for one visit', (tester) async {
      await join(tester);
      await tell(tester, {
        'room': {
          'ann': {},
          'mako': {'let_in_by': 'ann'},
        },
      });
      expect(
        find.textContaining('Here for this visit, let in by you'),
        findsOne,
      );
    });

    testWidgets('a phone has room for it', (tester) async {
      await join(tester, size: phone);
      await hear(tester, 'Dax', words: 'Got a minute for the new map?');
      expect(find.text('Dax knocks'), findsOne);
      expect(tester.takeException(), null);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });

  group('the channel setting', () {
    Future<void> open(
      WidgetTester tester, {
      Set<String> held = const {
        'view_channel',
        'connect',
        'change_channel_permissions',
      },
      bool? allows = false,
    }) async {
      final server = serverWith(ownerId: 'mako', held: held, hasParts: true);
      it.api.serverList = [
        server.withChannels([
          Channel(
            id: 'room',
            name: 'Staff room',
            kind: ChannelKind.voice,
            allowsVisitors: allows,
            permissions: held,
          ),
        ]),
      ];
      await it.open(tester);
      await tester.tap(
        inList(find.text('Staff room')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
    }

    const title = 'People inside can let others in';

    testDesktop('is for whoever may change who gets in', (tester) async {
      await open(tester);
      await tapOn(tester, find.widgetWithText(MenuItemButton, 'Settings'));
      await tapOn(tester, find.widgetWithText(SwitchListTile, title));
      await tapOn(tester, button('Save'));
      expect(it.api.log.where((one) => one.startsWith('save')), [
        'save null room {"allows_visitors":true}',
      ]);
    });

    testDesktop('is not there for others, or on an older server', (
      tester,
    ) async {
      await open(tester, allows: null);
      expect(find.widgetWithText(MenuItemButton, 'Settings'), findsNothing);
    });

    testDesktop('needs the right to join to be turned on', (tester) async {
      await open(tester, held: {'view_channel', 'change_channel_permissions'});
      await tapOn(tester, find.widgetWithText(MenuItemButton, 'Settings'));
      expect(
        tester
            .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, title))
            .onChanged,
        null,
      );
    });
  });
}
