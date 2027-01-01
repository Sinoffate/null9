import 'package:flutter_test/flutter_test.dart' hide Timeout;
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/permissions/models.dart';

import 'open_app.dart';

CallPerson _person(String id, {bool isMe = false, bool isMuted = false}) =>
    CallPerson(
      id: '$id:phone',
      name: id,
      isMe: isMe,
      isMuted: isMuted,
      isEncrypted: true,
    );

void main() {
  late OpenApp it;

  Channel voice(
    String id, {
    Set<String> may = all,
    bool isMutedHere = false,
    bool isTakenOut = false,
  }) => Channel(
    id: id,
    name: id,
    kind: ChannelKind.voice,
    permissions: may,
    isMutedHere: isMutedHere,
    isTakenOut: isTakenOut,
  );

  /// Ann owns the server unless [ownerId] says otherwise.
  void serve(
    List<Channel> channels, {
    String ownerId = 'ann',
    bool hasParts = false,
  }) => it.api.serverList = [
    ServerDetails(
      id: 's1',
      name: 'nullHybrid',
      seq: 100,
      ownerId: ownerId,
      hasPermissionParts: hasParts,
      permissions: ownerId == 'ann' ? all : const {},
      roles: roles,
      channels: channels,
    ),
  ];

  setUp(() {
    it = OpenApp();
    serve([voice('den'), voice('attic')]);
  });

  void presence(Map<String, Map<String, bool>> calls, {String? leaving}) =>
      it.live.push({
        'type': 'presence',
        'server_id': 's1',
        'online': <String>[],
        'calls': {
          for (final MapEntry(key: channel, value: people) in calls.entries)
            channel: {
              for (final MapEntry(key: user, value: isMuted) in people.entries)
                user: {
                  'sharing_screen': false,
                  'muted': isMuted,
                  'being_removed': user == leaving,
                },
            },
        },
      });

  Future<void> news(
    WidgetTester tester,
    String type, {
    String channel = 'den',
    String? to,
  }) async {
    it.live.push({
      'type': type,
      'channel_id': channel,
      'by': 'mako',
      'to_channel_id': ?to,
    });
    await tester.pumpAndSettle();
  }

  Future<void> join(WidgetTester tester, {bool maySpeak = true}) async {
    await it.open(tester);
    await tapOn(tester, find.text('den').first);
    final channel = it.session.server!.channels.first;
    await it.session.joinCall(channel);
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
      maySpeak: maySpeak,
      isMuted: !maySpeak,
      people: [_person('ann', isMe: true), _person('tess')],
    );
    presence({
      'den': {'ann': false, 'tess': false},
    });
    await tester.pumpAndSettle();
    it.api.log.clear();
  }

  final menu = find.byTooltip('Options for Tess');

  // This app is from before guests. The server names them outside `calls`.
  testDesktop('A guest is there as Someone, and hides nobody', (tester) async {
    await it.open(tester);
    const guest = '6f6d3f0e-0f5c-4c53-9c5b-0a4a3c1b2d10';
    const signs = {
      'sharing_screen': false,
      'muted': false,
      'being_removed': false,
    };
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': <String>['tess'],
      'calls': {
        'den': {guest: signs, 'tess': signs},
      },
      'guests': {
        'den': {
          guest: {
            'name': 'Gus',
            'guest_of': 'tess',
            'may_speak': true,
            'expires_at': '2026-12-30T22:20:00Z',
          },
        },
      },
    });
    await tester.pumpAndSettle();
    expect(it.session.callers('den').keys, {guest, 'tess'});
    expect(find.text('Someone'), findsOneWidget);
    expect(find.text('Tess'), findsWidgets);

    // The same from inside the call.
    await tapOn(tester, find.text('den').first);
    await it.session.joinCall(it.session.server!.channels.first);
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
      maySpeak: true,
      people: [_person('ann', isMe: true), _person('tess'), _person(guest)],
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Options for Someone'), findsOneWidget);
    expect(menu, findsOneWidget);
  });

  group('A moderator', () {
    testDesktop('mutes someone, and ends it', (tester) async {
      await join(tester);
      expect(menu, findsOneWidget);
      expect(find.byTooltip('Options for Ann'), findsNothing);
      await tapOn(tester, menu);
      await tapOn(tester, find.text('Mute for everyone'));
      expect(it.api.log, contains('set mute den tess'));
      presence({
        'den': {'ann': false, 'tess': true},
      });
      await tester.pumpAndSettle();
      expect(find.text('Muted by a moderator'), findsOneWidget);
      await tapOn(tester, menu);
      await tapOn(tester, find.text('End mute for everyone'));
      expect(it.api.log, contains('end mute den tess'));
    });

    testDesktop('moves someone', (tester) async {
      await join(tester);
      await tapOn(tester, menu);
      await tapOn(tester, find.text('Move to a voice channel'));
      expect(find.widgetWithText(MenuItemButton, 'den'), findsNothing);
      await tapOn(tester, find.widgetWithText(MenuItemButton, 'attic'));
      expect(it.api.log, contains('move tess from den to attic'));
    });

    testDesktop('takes someone out after asking, and lets them back', (
      tester,
    ) async {
      await join(tester);
      await tapOn(tester, menu);
      await tapOn(tester, find.text('Take out of the call'));
      expect(it.api.log, isNot(contains('set removal den tess')));
      await tapOn(tester, find.text('Take out'));
      expect(it.api.log, contains('set removal den tess'));
      it.calls.state.value = CallState(
        phase: CallPhase.inCall,
        people: [_person('ann', isMe: true)],
      );
      presence({
        'den': {'ann': false},
      });
      await tester.pumpAndSettle();
      expect(find.text('Taken out of the call'), findsOneWidget);
      await tapOn(tester, find.text('Let back in'));
      expect(it.api.log, contains('end removal den tess'));
      expect(find.text('Taken out of the call'), findsNothing);
    });

    testDesktop('sees who can still listen after being taken out', (
      tester,
    ) async {
      await join(tester);
      expect(find.text('Not yet removed'), findsNothing);
      presence({
        'den': {'ann': false, 'tess': false},
      }, leaving: 'tess');
      await tester.pumpAndSettle();
      expect(find.text('Not yet removed'), findsOneWidget);
    });

    testDesktop('can end the mute of someone who left', (tester) async {
      it.permissions.limits = const [
        CallLimit('vee', isTakenOut: false, setBy: 'mako'),
      ];
      await it.open(tester);
      await tapOn(tester, find.text('den').first);
      expect(find.text('Muted when they join. By Mako'), findsOneWidget);
      await tapOn(tester, find.text('End mute'));
      expect(it.api.log, contains('end mute den vee'));
    });
  });

  testDesktop('someone who may only move people takes nobody out', (
    tester,
  ) async {
    serve([
      for (final id in ['den', 'attic'])
        voice(id, may: {'view_channel', 'connect', 'move_members'}),
    ], hasParts: true);
    await join(tester);
    await tapOn(tester, menu);
    expect(find.text('Move to a voice channel'), findsOneWidget);
    expect(find.text('Take out of the call'), findsNothing);
  });

  testDesktop('someone who may only take people out moves nobody', (
    tester,
  ) async {
    serve([
      for (final id in ['den', 'attic'])
        voice(id, may: {'view_channel', 'connect', 'take_out_members'}),
    ], hasParts: true);
    await join(tester);
    await tapOn(tester, menu);
    expect(find.text('Move to a voice channel'), findsNothing);
    await tapOn(tester, find.text('Take out of the call'));
    await tapOn(tester, find.text('Take out'));
    expect(it.api.log, contains('set removal den tess'));
  });

  testDesktop('others get no moderation in a call', (tester) async {
    serve([
      voice('den', may: {'view_channel', 'connect', 'speak'}),
    ], ownerId: 'mako');
    it.permissions.limits = const [CallLimit('vee', isTakenOut: true)];
    await join(tester);
    await tapOn(tester, menu);
    expect(find.byType(MenuItemButton), findsNothing);
    expect(find.text('Volume for you'), findsOneWidget);
    expect(find.text('Kept out or muted'), findsNothing);
  });

  group('Someone moderated', () {
    testDesktop('is told who muted them, and cannot unmute', (tester) async {
      await join(tester);
      serve([voice('den', isMutedHere: true), voice('attic')]);
      await news(tester, 'call_muted');
      expect(it.calls.state.value.isMuted, isTrue);
      expect(find.text('Mako muted you in den.'), findsOneWidget);
      expect(find.textContaining('stay muted until you unmute'), findsOne);
      expect(find.text('Muted by Mako'), findsNWidgets(2));
      expect(find.text('Unmute'), findsNothing);
      expect(isEnabled(tester, 'Muted'), isFalse);
    });

    testDesktop('stays muted when it ends, until they unmute', (tester) async {
      serve([voice('den', isMutedHere: true), voice('attic')]);
      await join(tester, maySpeak: false);
      expect(find.text('Muted by a moderator'), findsNWidgets(2));
      serve([voice('den'), voice('attic')]);
      await news(tester, 'call_unmuted');
      expect(it.calls.state.value.isMuted, isTrue);
      expect(find.textContaining('Unmute when you are ready'), findsOneWidget);
      // The media server allows it a moment later.
      it.calls.state.value = CallState(
        phase: CallPhase.inCall,
        isMuted: true,
        people: it.calls.state.value.people,
      );
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Unmute'));
      expect(it.calls.state.value.isMuted, isFalse);
    });

    testDesktop('follows a move, muted', (tester) async {
      await join(tester);
      await news(tester, 'call_moved', to: 'attic');
      expect(it.api.log, contains('call attic'));
      expect(it.session.callChannel!.id, 'attic');
      expect(it.session.channel!.id, 'attic');
      expect(it.calls.state.value.isMuted, isTrue);
      expect(
        find.text('Mako moved you to attic. You are muted until you unmute.'),
        findsOneWidget,
      );
    });

    testDesktop('follows a move whose news comes after the end', (
      tester,
    ) async {
      await join(tester);
      it.calls.state.value = const CallState(notice: 'You were removed.');
      await tester.pumpAndSettle();
      await news(tester, 'call_moved', to: 'attic');
      expect(it.session.callChannel!.id, 'attic');
      expect(it.calls.state.value.isMuted, isTrue);
    });

    testDesktop('is not moved after leaving, or on another device', (
      tester,
    ) async {
      await join(tester);
      await it.session.leaveCall();
      await news(tester, 'call_moved', to: 'attic');
      expect(it.session.callChannel, isNull);
      expect(it.api.log, isNot(contains('call attic')));
    });

    testDesktop('hears why they could not follow', (tester) async {
      await join(tester);
      it.calls.joinError = const CallException('No microphone.');
      await news(tester, 'call_moved', to: 'attic');
      expect(find.text('Mako moved you to attic. No microphone.'), findsOne);
      expect(it.session.callChannel, isNull);
    });

    testDesktop('is told who took them out, and can try again', (tester) async {
      await join(tester);
      serve([
        voice('den', may: {'view_channel'}, isTakenOut: true),
      ], ownerId: 'mako');
      await news(tester, 'call_removed');
      expect(it.session.callChannel, isNull);
      expect(find.textContaining('Mako took you out of the call'), findsOne);
      expect(find.textContaining('A moderator took you out'), findsOneWidget);
      expect(find.text('Join call'), findsNothing);
      // Nothing says that it ended because the call is over.
      serve([
        voice('den', may: {'view_channel', 'connect'}),
      ], ownerId: 'mako');
      await tapOn(tester, find.text('Try again'));
      expect(find.text('Join call'), findsOneWidget);
    });

    testDesktop('is told who let them back in', (tester) async {
      await it.open(tester);
      await news(tester, 'call_let_in');
      expect(find.text('Mako let you back into the call in den.'), findsOne);
    });
  });
}
