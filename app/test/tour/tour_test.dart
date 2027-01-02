import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/timeline_view.dart';
import 'package:null9/screens/voice_pages.dart';
import 'package:null9/tour/tour.dart';

import '../fake_call_service.dart';
import '../permissions/open_app.dart';

final _next = find.widgetWithText(FilledButton, 'Next');
final _done = find.widgetWithText(FilledButton, 'Done');
final _skip = find.widgetWithText(TextButton, 'Skip');
Finder _step(int n, int all) => find.text('$n of $all');
final _tour = find.textContaining(RegExp(r'^\d of \d$'));

/// The card with the note.
final _card = find
    .ancestor(of: _tour, matching: find.byType(SingleChildScrollView))
    .first;

const _streaming = {...all, 'start_streams'};

OpenApp _newcomer({
  Set<String> held = _streaming,
  bool hasVoice = true,
  OpenApp? on,
}) {
  final it = on ?? OpenApp();
  it.settings.metPerson(isNew: true);
  it.api.serverList = [serverWith(held: held, hasVoice: hasVoice)];
  return it;
}

/// Android can't share a screen yet.
class _PhoneApp extends OpenApp {
  final _calls = FakeCallService(
    shareSupport: const ShareSupport(screens: false, windows: false),
  );

  @override
  FakeCallService get calls => _calls;
}

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Where the note points.
Rect _place(WidgetTester tester, TourStop stop) => tester.getRect(
  find.byWidgetPredicate((one) => one is TourTarget && one.stop == stop).first,
);

void main() {
  for (final (name, size) in [
    ('a small window', const Size(1024, 640)),
    ('a large window', desktop),
  ]) {
    testDesktop('four notes in $name cover nothing they point at', (
      tester,
    ) async {
      final it = _newcomer();
      await it.open(tester, size: size);
      for (final (n, stop) in TourStop.values.indexed) {
        expect(_step(n + 1, 4), findsOneWidget);
        expect(find.text(stop.words(isPhone: false)), findsOneWidget);
        final card = tester.getRect(_card);
        expect(card.overlaps(_place(tester, stop)), isFalse, reason: '$stop');
        expect((Offset.zero & size).contains(card.topLeft), isTrue);
        expect((Offset.zero & size).contains(card.bottomRight), isTrue);
        expect(_skip, n == 3 ? findsNothing : findsOneWidget);
        await _press(tester, n == 3 ? _done : _next);
      }
      expect(_tour, findsNothing);
      expect(it.settings.isTourDue, isFalse);
      expect(it.session.callChannel, isNull);
      expect(it.api.log.where((line) => line.contains('send')), isEmpty);
    });
  }

  testDesktop('whoever had an account before gets none', (tester) async {
    final it = OpenApp();
    await it.open(tester);
    expect(_tour, findsNothing);
    it.settings.metPerson(isNew: true);
    expect(it.settings.isTourDue, isFalse);
  });

  testDesktop('it counts as seen once the first note is there', (tester) async {
    final it = _newcomer();
    expect(it.settings.isTourDue, isTrue);
    await it.open(tester);
    expect(_step(1, 4), findsOneWidget);
    expect(it.settings.isTourDue, isFalse);
  });

  testDesktop('it leaves out what this person may not do', (tester) async {
    final it = _newcomer(held: {'view_channel'});
    await it.open(tester);
    expect(_step(1, 1), findsOneWidget);
    expect(find.text('Settings'), findsNWidgets(2));
    await _press(tester, _done);
    expect(_tour, findsNothing);
  });

  testDesktop('a server without voice has no note about it', (tester) async {
    final it = _newcomer(hasVoice: false);
    await it.open(tester);
    expect(_step(1, 2), findsOneWidget);
    expect(find.text('Test your microphone'), findsNothing);
  });

  testDesktop('the card has the keyboard, and gives it back', (tester) async {
    final it = _newcomer();
    await it.open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_step(2, 4), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_tour, findsNothing);
    final box = find.descendant(
      of: find.byType(Composer),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(box).focusNode.hasFocus, isTrue);
  });

  testDesktop('it never takes the keyboard from someone who types', (
    tester,
  ) async {
    final it = _newcomer();
    await it.open(tester);
    final box = find.descendant(
      of: find.byType(Composer),
      matching: find.byType(EditableText),
    );
    await tester.enterText(box, 'Hello');
    await _press(tester, _next);
    expect(_step(2, 4), findsOneWidget);
    final focus = tester.widget<EditableText>(box).focusNode;
    expect(focus.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_step(2, 4), findsOneWidget, reason: 'Escape was not for the card');
  });

  testDesktop('a call is no "Skip", and the next note waits for its end', (
    tester,
  ) async {
    final it = _newcomer();
    await it.open(tester);
    await it.session.joinCall(
      it.session.server!.channels.firstWhere(
        (one) => one.kind == ChannelKind.voice,
      ),
    );
    await tester.pumpAndSettle();
    expect(_tour, findsNothing);
    await it.session.leaveCall();
    await tester.pumpAndSettle();
    expect(_step(2, 4), findsOneWidget);
  });

  testDesktop('a dialog is none either', (tester) async {
    final it = _newcomer();
    await it.open(tester);
    await _press(tester, find.text('Invite people'));
    expect(_tour, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_step(2, 4), findsOneWidget);
  });

  testDesktop('the microphone test opens, and the tour goes on after it', (
    tester,
  ) async {
    final it = _newcomer();
    await it.open(tester);
    await _press(tester, find.text('Test your microphone'));
    expect(find.byType(SoundPage), findsOneWidget);
    expect(_tour, findsNothing);
    await _press(tester, find.byTooltip('Close settings'));
    expect(_step(2, 4), findsOneWidget);
  });

  testDesktop('the settings show it again, but not during a call', (
    tester,
  ) async {
    final it = _newcomer();
    await it.open(tester);
    await _press(tester, _skip);
    expect(_tour, findsNothing);

    Future<void> openHelp() async {
      await _press(tester, find.byTooltip('Null9 settings'));
      await _press(tester, settingsPage('Help'));
      await _press(tester, find.text('Starting'));
    }

    await openHelp();
    await tapOn(tester, find.text('Show the tour'));
    expect(_step(1, 4), findsOneWidget);
    await _press(tester, _skip);

    await it.session.joinCall(
      it.session.server!.channels.firstWhere(
        (one) => one.kind == ChannelKind.voice,
      ),
    );
    await tester.pumpAndSettle();
    await _press(tester, find.byTooltip('Null9 settings'));
    await _press(tester, settingsPage('Help'));
    expect(isEnabled(tester, 'Show the tour'), isFalse);
  });

  testDesktop('a voice channel far down the list is brought in sight', (
    tester,
  ) async {
    final it = _newcomer();
    Channel channel(String id, ChannelKind kind, {String? group}) => Channel(
      id: id,
      name: id,
      kind: kind,
      groupId: group,
      permissions: _streaming,
    );
    it.api.serverList = [
      ServerDetails(
        id: 's1',
        name: 'nullHybrid',
        seq: 100,
        ownerId: 'ann',
        permissions: _streaming,
        roles: roles,
        groups: const [
          Group(id: 'staff', name: 'Staff', permissions: _streaming),
        ],
        channels: [
          for (var n = 1; n <= 40; n++) channel('text $n', ChannelKind.text),
          channel('desk', ChannelKind.voice, group: 'staff'),
        ],
      ),
    ];
    await it.open(tester, size: const Size(1024, 640));
    expect(_step(1, 4), findsOneWidget);
    final list = tester.getRect(find.byType(ChannelList));
    expect(list.contains(_place(tester, TourStop.talk).center), isTrue);
  });

  testDesktop('another interface has one window with all of it', (
    tester,
  ) async {
    final it = _newcomer();
    it.settings.interface = commandLineInterface.id;
    await it.open(tester);
    expect(_tour, findsNothing);
    for (final stop in TourStop.values) {
      expect(
        find.text(stop.words(isPhone: false, isList: true)),
        findsOneWidget,
      );
    }
    expect(_next, findsNothing);
    await _press(tester, _done);
    expect(find.text('Where things are'), findsNothing);
  });

  for (final (name, size) in [
    ('upright', phone),
    ('sideways', const Size(844, 390)),
    ('small', const Size(320, 568)),
  ]) {
    testWidgets('a phone held $name has three notes beside their places', (
      tester,
    ) async {
      final it = _newcomer(on: _PhoneApp());
      await it.open(tester, size: size);
      final stops = [TourStop.talk, TourStop.write, TourStop.settings];
      for (final (n, stop) in stops.indexed) {
        expect(_step(n + 1, 3), findsOneWidget);
        final card = tester.getRect(_card);
        final place = _place(tester, stop);
        expect(place.bottom, lessThanOrEqualTo(size.height), reason: '$stop');
        expect(card.overlaps(place), isFalse, reason: '$stop');
        expect((Offset.zero & size).contains(card.topLeft), isTrue);
        expect((Offset.zero & size).contains(card.bottomRight), isTrue);
        await _press(tester, n == 2 ? _done : _next);
      }
      expect(_tour, findsNothing);
    });
  }

  testDesktop('a screen reader hears each note', (tester) async {
    final heard = <String>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
      SystemChannels.accessibility,
      (message) async {
        if (message case {
          'type': 'announce',
          'data': {'message': final String words},
        }) {
          heard.add(words);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
        SystemChannels.accessibility,
        null,
      ),
    );
    final it = _newcomer();
    await it.open(tester);
    await _press(tester, _next);
    expect(heard, [
      for (final (n, stop) in [TourStop.talk, TourStop.write].indexed)
        '${n + 1} of 4. ${stop.title}. ${stop.words(isPhone: false)}',
    ]);
  });
}
