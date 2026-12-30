import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/screens/channel_list.dart';

import '../permissions/open_app.dart';

ServerDetails _server({
  String id = 's1',
  String group = 'staff',
  Set<String> held = all,
}) {
  Channel channel(String name, {bool isVoice = false, String? group}) =>
      Channel(
        id: name,
        name: name,
        kind: isVoice ? ChannelKind.voice : ChannelKind.text,
        permissions: held,
        groupId: group,
      );
  return ServerDetails(
    id: id,
    name: id == 's1' ? 'nullHybrid' : 'Other',
    seq: 100,
    ownerId: 'x',
    permissions: held,
    roles: roles,
    groups: [Group(id: group, name: 'Staff', permissions: held)],
    channels: [
      channel('lounge', isVoice: true),
      channel('den', isVoice: true),
      channel('netcode'),
      channel('roadmap'),
      channel('desk', isVoice: true, group: group),
      channel('notes', group: group),
    ],
  );
}

Finder _inList(Finder what) =>
    find.descendant(of: find.byType(ChannelList), matching: what);
Finder _row(String name) => _inList(find.text(name));

void main() {
  late OpenApp it;
  var seq = 1000;
  setUp(() => it = OpenApp()..api.serverList = [_server()]);

  void expectRows({
    List<String> shown = const [],
    List<String> gone = const [],
  }) {
    for (final name in shown) {
      expect(_row(name), findsOneWidget, reason: name);
    }
    for (final name in gone) {
      expect(_row(name), findsNothing, reason: name);
    }
  }

  /// Says who is in the calls.
  Future<void> tell(
    WidgetTester tester,
    Map<String, Map<String, Map<String, Object>>> calls,
  ) {
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'tess', 'mako'],
      'calls': calls,
    });
    return tester.pumpAndSettle();
  }

  Future<void> say(WidgetTester tester, String channel, String text) {
    final sent = it.api.post(channel, text, by: 'vee');
    it.live.event('message_created', ++seq, message: sent);
    return tester.pumpAndSettle();
  }

  for (final (size, platform) in [
    (desktop, TargetPlatform.linux),
    (phone, TargetPlatform.android),
  ]) {
    testWidgets('a press on a heading closes and opens what is below it', (
      tester,
    ) async {
      await it.open(tester, size: size);
      expectRows(shown: ['desk', 'notes', 'lounge', 'den']);
      await tapOn(tester, _row('Staff'));
      expectRows(shown: ['Staff', 'lounge', 'den'], gone: ['desk', 'notes']);
      await tapOn(tester, _row('Voice'));
      expectRows(shown: ['Voice', 'roadmap'], gone: ['lounge', 'den']);
      await tapOn(tester, _row('Staff'));
      expectRows(shown: ['desk', 'notes'], gone: ['lounge', 'den']);
    }, variant: TargetPlatformVariant.only(platform));
  }

  testDesktop('someone who may arrange nothing can close groups too', (
    tester,
  ) async {
    it.api.serverList = [
      _server(held: {'view_channel', 'send_messages'}),
    ];
    await it.open(tester);
    await tapOn(tester, _row('Staff'));
    expectRows(shown: ['Staff'], gone: ['desk', 'notes']);
  });

  testDesktop('the app remembers it for the next start', (tester) async {
    await it.open(tester);
    await tapOn(tester, _row('Staff'));
    await tapOn(tester, _row('Voice'));
    await tapOn(tester, _row('Voice'));
    await tester.pumpWidget(const SizedBox());

    final next = OpenApp()
      ..api.serverList = [_server()]
      ..store.saved = it.store.saved;
    await next.settings.load();
    await next.open(tester);
    expectRows(shown: ['Staff', 'lounge', 'den'], gone: ['desk', 'notes']);
  });

  testDesktop('a change of the settings shows at once', (tester) async {
    await it.open(tester);
    it.settings.setChoice('closed_group.s1.staff', true);
    await tester.pumpAndSettle();
    expectRows(shown: ['Staff'], gone: ['desk', 'notes']);
    it.settings.setChoice('closed_group.s1.staff', null);
    await tester.pumpAndSettle();
    expectRows(shown: ['desk', 'notes']);
  });

  testDesktop('each server has its own', (tester) async {
    it.api.serverList = [_server(), _server(id: 's2', group: 'other')];
    await it.open(tester);
    await tapOn(tester, _row('Voice'));
    await tapOn(tester, find.text('Other'));
    expectRows(shown: ['lounge', 'den']);
    await tapOn(tester, find.text('nullHybrid').first);
    expectRows(gone: ['lounge', 'den']);
  });

  testDesktop('the open channel stays in a closed group', (tester) async {
    await it.open(tester);
    await tapOn(tester, _row('notes'));
    await tapOn(tester, _row('Staff'));
    expectRows(shown: ['notes'], gone: ['desk']);
    await tapOn(tester, _row('Threads'));
    expectRows(shown: ['notes']);
    await tapOn(tester, _row('roadmap'));
    expectRows(gone: ['notes', 'desk']);
  });

  testDesktop("this person's call stays, with everyone in it", (tester) async {
    await it.open(tester);
    await tapOn(tester, _row('den'));
    await tapOn(tester, _row('roadmap'));
    await tell(tester, {
      'den': {'tess': <String, Object>{}},
      'lounge': {'mako': <String, Object>{}},
    });
    expect(it.session.callChannel?.id, 'den');
    await tapOn(tester, _row('Voice'));
    expectRows(shown: ['den', 'Tess'], gone: ['lounge', 'Mako']);
    // Tess is in sight.
    expect(_row('1 in calls'), findsOneWidget);
  });

  testDesktop('a closed heading says what is new and who is in calls', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await it.open(tester);
    Finder heading(String label) => find.bySemanticsLabel(label);
    FontWeight? weight() =>
        tester.widget<Text>(_row('Staff')).style?.fontWeight;

    await say(tester, 'notes', 'Look, <@ann>');
    await tell(tester, {
      'desk': {'tess': <String, Object>{}, 'mako': <String, Object>{}},
    });
    // The rows say it while they are there.
    expect(heading('Staff'), findsOneWidget);
    expect(weight(), isNot(FontWeight.bold));

    await tapOn(tester, _row('Staff'));
    expect(heading('Staff, 2 in calls, 1 mentions, 1 unread'), findsOneWidget);
    expect(_row('2 in calls'), findsOneWidget);
    expect(_row('1'), findsOneWidget);
    expect(weight(), FontWeight.bold);

    await tell(tester, {});
    expect(heading('Staff, 1 mentions, 1 unread'), findsOneWidget);
    handle.dispose();
  });

  testDesktop('screen readers and the keyboard can close a group', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await it.open(tester);
    final heading = find.bySemanticsLabel('Staff');
    Matcher isOpen(bool open) => isSemantics(
      isHeader: true,
      isButton: true,
      hasTapAction: true,
      hasExpandedState: true,
      isExpanded: open,
    );
    expect(tester.getSemantics(heading), isOpen(true));
    Focus.of(tester.element(_row('Staff'))).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expectRows(gone: ['desk', 'notes']);
    expect(tester.getSemantics(heading), isOpen(false));
    handle.dispose();
  });

  testDesktop('the menu and the + of a closed group still work', (
    tester,
  ) async {
    await it.open(tester);
    await tapOn(tester, _row('Staff'));
    await tester.tap(_row('Staff'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('Make a text channel in Staff'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expectRows(gone: ['desk', 'notes']);
    await tapOn(tester, find.byTooltip('Make a channel in Staff'));
    expect(find.byType(Dialog), findsOneWidget);
  });

  testDesktop('a group opens for the spacer that someone adds to it', (
    tester,
  ) async {
    await it.open(tester);
    await tapOn(tester, _row('Staff'));
    await tester.tap(_row('Staff'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Add a spacer'));
    expectRows(shown: ['desk', 'notes']);
  });

  testDesktop('a group without channels has nothing to close', (tester) async {
    final handle = tester.ensureSemantics();
    final server = _server();
    it.api.serverList = [
      server.withChannels([
        for (final channel in server.channels)
          if (channel.groupId == null) channel,
      ]),
    ];
    await it.open(tester);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Staff')),
      isSemantics(isHeader: true, isButton: false, hasExpandedState: false),
    );
    handle.dispose();
  });

  testDesktop('a channel can be dragged into a closed group', (tester) async {
    await it.open(tester);
    await tapOn(tester, _row('Staff'));
    final gesture = await tester.startGesture(
      tester.getCenter(_row('roadmap')),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveBy(const Offset(0, 10));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(_row('Staff')));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(it.api.log.join('\n'), contains('staff'));
    expectRows(gone: ['desk', 'notes']);
  });
}
