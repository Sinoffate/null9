import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_details.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/voice_view.dart';

import '../permissions/open_app.dart';

/// `find.byTooltip` misses those that say nothing to screen readers, whose row does.
Finder _mark(String words) => find.byWidgetPredicate(
  (widget) => widget is Tooltip && (widget.message ?? '').startsWith(words),
);

void main() {
  /// Tess and Mako are in the call in the staff room, and so is Ann if [joins].
  Future<OpenApp> open(
    WidgetTester tester, {
    Set<String> held = all,
    bool joins = false,
  }) async {
    final it = OpenApp();
    it.api.serverList = [serverWith(ownerId: 'mako', held: held)];
    await it.open(tester);
    Map<String, Object> caller() => {
      'sharing_screen': false,
      'muted': false,
      'being_removed': false,
    };
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'tess', 'mako'],
      'calls': {
        'room': {
          'tess': caller(),
          'mako': caller(),
          if (joins) 'ann': caller(),
        },
      },
    });
    if (joins) {
      final room = it.session.server!.channels.firstWhere(
        (channel) => channel.id == 'room',
      );
      await it.session.joinCall(room);
      it.session.selectChannel('room');
      it.calls.state.value = CallState(
        phase: CallPhase.inCall,
        people: [
          for (final (id, name) in [
            ('ann', 'Ann'),
            ('tess', 'Tess'),
            ('mako', 'Mako'),
          ])
            CallPerson(
              id: '$id:1',
              name: name,
              isMe: id == 'ann',
              isMuted: false,
              isEncrypted: true,
            ),
        ],
      );
    }
    it.live.push({
      'type': 'connections',
      'server_id': 's1',
      'channels': {
        'room': {
          'ann': {'ping': 20},
          'tess': {'ping': 40, 'lost_sent': 0, 'lost_received': 1},
          'mako': {'ping': 310, 'lost_sent': 6},
        },
      },
    });
    await tester.pumpAndSettle();
    return it;
  }

  Finder inList(Finder finder) =>
      find.descendant(of: find.byType(ChannelList), matching: finder);
  Finder inCall(Finder finder) =>
      find.descendant(of: find.byType(VoiceView), matching: finder);

  testDesktop('an administrator sees the connections of others in a call', (
    tester,
  ) async {
    final it = await open(tester, joins: true);
    expect(inCall(find.text('40 ms, 1% loss')), findsOneWidget);
    expect(inCall(find.text('310 ms, 6% loss')), findsOneWidget);
    // One's own has its own panel.
    expect(inCall(find.text('20 ms')), findsNothing);
    // Not only by its colour.
    expect(
      find.bySemanticsLabel(RegExp('Bad connection, 310 ms')),
      findsOneWidget,
    );

    it.live.push({
      'type': 'connections',
      'server_id': 's1',
      'channels': <String, Object>{},
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('% loss'), findsNothing);
  });

  testDesktop('the list of channels marks bad ones, with the numbers behind a '
      'right click', (tester) async {
    await open(tester);
    expect(inList(_mark('Bad connection: 310 ms, 6% loss')), findsOneWidget);
    expect(inList(_mark('Bad connection: 40 ms, 1% loss')), findsNothing);
    await tester.tap(inList(find.text('Tess')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('Packet loss, sending'), findsOneWidget);
    expect(find.text('0%'), findsOneWidget);
    expect(find.text('Packet loss, receiving'), findsOneWidget);
    expect(find.text('1%'), findsOneWidget);
    expect(find.text('40 ms'), findsOneWidget);
  });

  testDesktop('nobody else sees any of it', (tester) async {
    await open(tester, held: {...all}..remove('administrator'), joins: true);
    expect(find.textContaining('% loss'), findsNothing);
    expect(_mark('Bad connection'), findsNothing);
    await tester.tap(inList(find.text('Tess')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('Volume for you'), findsOneWidget);
    expect(find.text('Ping'), findsNothing);
  });

  testDesktop('the app says how its own connection does, only in a call', (
    tester,
  ) async {
    final it = await open(tester);
    Iterable<Object?> said() => it.live.socket.sent.where(
      (message) => (message! as Json)['type'] == 'connection',
    );
    const details = CallDetails(ping: Duration(milliseconds: 24));
    it.calls.connection.value = details;
    expect(said(), isEmpty);
    it.calls.connection.value = null;
    await it.session.joinCall(
      it.session.server!.channels.firstWhere((one) => one.id == 'room'),
    );
    it.calls.state.value = const CallState(phase: CallPhase.inCall);
    it.calls.connection.value = details;
    expect(said().single, {
      'type': 'connection',
      'channel_id': 'room',
      'ping': 20,
    });
    await tester.pump(const Duration(seconds: 6));
  });
}
