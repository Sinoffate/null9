import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/voice_sound.dart';
import 'package:null9/screens/channel_list.dart';

import '../permissions/open_app.dart';

void main() {
  late OpenApp app;
  setUp(() => app = OpenApp());

  Future<void> openFor(WidgetTester tester, String name) async {
    await tester.tap(
      find.descendant(of: find.byType(ChannelList), matching: find.text(name)),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    await tapOn(tester, find.widgetWithText(MenuItemButton, 'Settings'));
  }

  Iterable<String> sent() =>
      app.api.log.where((line) => line.startsWith('save'));

  testDesktop('changes several things at once, and sends only those', (
    tester,
  ) async {
    await app.open(tester);
    await openFor(tester, 'Staff room');
    expect(isEnabled(tester, 'Save'), isFalse);
    await tester.enterText(field('Channel name'), 'Crew room');
    await tester.enterText(field('What it is for'), 'Planning the week');
    await tapOn(tester, find.byType(DropdownButtonFormField<SoundMode>));
    await tapOn(tester, find.text('Opus for music').last);
    await tapOn(tester, button('Save'));
    expect(sent(), [
      'save null room {"name":"Crew room","topic":"Planning the week",'
          '"sound":{"mode":"music","kbps":96}}',
    ]);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testDesktop('someone who may only change the sound sees only that', (
    tester,
  ) async {
    app.api.serverList = [
      serverWith(
        ownerId: 'mako',
        hasParts: true,
        held: {'view_channel', 'connect', 'change_channel_sound'},
      ),
    ];
    await app.open(tester);
    await openFor(tester, 'Staff room');
    expect(field('Channel name'), findsNothing);
    await tapOn(tester, find.byType(DropdownButtonFormField<SoundMode>));
    await tapOn(tester, find.text('Opus for music').last);
    await tapOn(tester, button('Save'));
    expect(sent(), ['save null room {"sound":{"mode":"music","kbps":96}}']);
  });

  testDesktop('has nothing to save once a change is taken back', (
    tester,
  ) async {
    await app.open(tester);
    await openFor(tester, 'netcode');
    await tester.enterText(field('Channel name'), 'nets');
    await tester.pumpAndSettle();
    expect(isEnabled(tester, 'Save'), isTrue);
    await tester.enterText(field('Channel name'), 'netcode ');
    await tester.pumpAndSettle();
    expect(isEnabled(tester, 'Save'), isFalse);
  });

  testDesktop('a channel keeps a name', (tester) async {
    await app.open(tester);
    await openFor(tester, 'netcode');
    await tester.enterText(field('Channel name'), ' ');
    await tester.pumpAndSettle();
    await tapOn(tester, button('Save'));
    expect(find.text('Type a name first.'), findsOne);
    expect(sent(), isEmpty);
  });

  testDesktop('leads to who can see it, but never loses a change', (
    tester,
  ) async {
    await app.open(tester);
    await openFor(tester, 'Staff room');
    expect(find.text('The same as in Staff'), findsOne);
    await tester.enterText(field('Channel name'), 'Crew room');
    await tester.pumpAndSettle();
    expect(isEnabled(tester, 'Permissions'), isFalse);
    await tester.enterText(field('Channel name'), 'Staff room');
    await tester.pumpAndSettle();
    await tapOn(tester, button('Permissions'));
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.textContaining('This channel follows Staff.'), findsOne);
  });

  testDesktop('shows the group after a move, and keeps what was typed', (
    tester,
  ) async {
    await app.open(tester);
    await openFor(tester, 'netcode');
    expect(find.text('No group'), findsOne);
    await tester.enterText(field('What it is for'), 'Packets');
    await tester.pumpAndSettle();
    await tapOn(tester, button('Move'));
    await tapOn(tester, find.widgetWithText(RadioListTile<String?>, 'Staff'));
    final before = app.session.server!;
    app.api.serverList = [
      before.withChannels([
        for (final channel in before.channels)
          if (channel.id == 'netcode')
            const Channel(
              id: 'netcode',
              name: 'netcode',
              kind: ChannelKind.text,
              groupId: 'staff',
              permissions: all,
            )
          else
            channel,
      ]),
    ];
    await tapOn(tester, button('Move').last);
    expect(find.text('No group'), findsNothing);
    expect(find.text('Packets'), findsOne);
    await tapOn(tester, button('Save'));
    expect(sent().last, 'save null netcode {"topic":"Packets"}');
  });

  testWidgets('opens from the top of a channel on a phone', (tester) async {
    await app.open(tester, size: phone);
    await tapOn(tester, find.text('netcode'));
    await tapOn(tester, find.byTooltip('Channel settings'));
    expect(find.text('Settings for netcode'), findsOne);
    await tapOn(tester, button('Permissions'));
    expect(find.text('Channel permissions'), findsWidgets);
  });

  testDesktop('is not there for who does not manage the channel', (
    tester,
  ) async {
    app.api.serverList = [
      serverWith(ownerId: 'x', held: {'view_channel', 'manage_roles'}),
    ];
    await app.open(tester);
    expect(find.byTooltip('Channel settings'), findsNothing);
  });
}
