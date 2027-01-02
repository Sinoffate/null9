import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/guests/guest_mark.dart';
import 'package:null9/guests/models.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/screens/command_line.dart';

import '../interfaces/fake_edge.dart';
import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

/// Guests on the screens of members.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(
    () => Future.wait([for (final font in SceneFont.values) font.load()]),
  );

  late OpenApp it;
  setUp(() {
    it = OpenApp()..watcher = FakeWatcher();
    it.api.serverList = [
      serverWith(held: {...all, 'take_out_members'}),
    ];
  });

  final until = DateTime.now().add(const Duration(hours: 2));

  void presence({
    Map<String, String> guests = const {'gus': 'Lou'},
    String? guestOf = 'ann',
    Map<String, Object> of = const {},
  }) => it.live.push({
    'type': 'presence',
    'server_id': 's1',
    'online': ['ann', 'tess'],
    'calls': {
      'room': {
        'ann': <String, Object>{},
        'tess': <String, Object>{},
        for (final id in guests.keys) id: of,
      },
    },
    'guests': {
      'room': {
        for (final MapEntry(key: id, value: name) in guests.entries)
          id: {
            'name': name,
            'guest_of': ?guestOf,
            'may_speak': true,
            'expires_at': until.toUtc().toIso8601String(),
          },
      },
    },
  });

  void show(Map<String, String> people) => it.calls.state.value = CallState(
    phase: CallPhase.inCall,
    code: '01234 56789 01234 56789 01234 56789',
    people: [
      for (final MapEntry(key: id, value: name) in people.entries)
        CallPerson(
          id: '$id:1',
          name: name,
          isMe: id == 'ann',
          isMuted: false,
          isEncrypted: true,
          deviceKey: 'key of $id',
        ),
    ],
  );

  Future<void> join(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    await it.session.joinCall(it.session.channelHere('room')!);
    presence();
    show({'ann': 'Ann', 'tess': 'Tess', 'gus': 'Lou'});
    await tester.pumpAndSettle();
  }

  final mark = find.byType(GuestMark);
  final menu = find.byTooltip('Options for Lou');

  testDesktop('the list of channels has the mark, also outside the call', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await it.open(tester);
    presence();
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: mark, matching: find.text('Guest of Ann')),
      findsOne,
    );
    expect(
      find.bySemanticsLabel(RegExp('^Lou, guest of Ann, in Staff room')),
      findsOne,
    );
    semantics.dispose();
  });

  testDesktop('the call has it beside the name, with the end', (tester) async {
    await join(tester);
    await tapOn(tester, find.text('Staff room').first);
    expect(mark, findsNWidgets(2));
    final time = TimeOfDay.fromDateTime(until)
        .format(tester.element(mark.first));
    expect(find.textContaining('Until $time'), findsOne);
  });

  testDesktop('the command line says it too', (tester) async {
    final semantics = tester.ensureSemantics();
    it.settings.interface = commandLineInterface.id;
    await join(tester);
    final list = find.byType(CallMeters);
    expect(find.descendant(of: list, matching: mark), findsOne);
    expect(find.bySemanticsLabel(RegExp('^Lou, guest of Ann')), findsWidgets);
    await tester.enterText(
      find.descendant(
        of: find.byType(CommandLine),
        matching: find.byType(EditableText),
      ),
      '/join staff',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Lou (guest of Ann)'), findsOne);
    semantics.dispose();
  });

  testDesktop('a long name gives way, and the word "Guest" does not', (
    tester,
  ) async {
    await it.open(tester);
    presence(guests: {'gus': 'Bartholomew the very long named friend of all'});
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(mark).width, greaterThan(80));
  });

  testDesktop('says for a moment that a guest came', (tester) async {
    await it.open(tester);
    await it.session.joinCall(it.session.channelHere('room')!);
    presence(guests: {});
    show({'ann': 'Ann', 'tess': 'Tess'});
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Staff room').first);
    expect(find.text('Lou came in'), findsNothing);
    presence();
    await tester.pump();
    await tester.pump();
    expect(find.text('Lou came in'), findsOne);
    await tester.pump(GuestArrivals.time);
    expect(find.text('Lou came in'), findsNothing);
  });

  testDesktop('the menu has only what works for a guest', (tester) async {
    await join(tester);
    await tapOn(tester, find.text('Staff room').first);
    await tapOn(tester, menu);
    for (final one in [
      'Volume for you',
      'Compare codes',
      'Mute for everyone',
      'Take out and end the pass…',
    ]) {
      expect(find.text(one), findsOne, reason: one);
    }
    for (final one in [
      'Move to a voice channel',
      'Poke',
      'Roles',
      'Time out',
    ]) {
      expect(find.text(one), findsNothing, reason: one);
    }
  });

  GuestPass pass(Map<String, String> guests) => GuestPass(
    id: 'p1',
    madeBy: 'ann',
    expiresAt: until,
    maxUses: 3,
    uses: guests.length,
    guests: [
      for (final MapEntry(key: id, value: name) in guests.entries)
        (id: id, name: name),
    ],
  );

  testDesktop('taking a guest out names who came with the same pass', (
    tester,
  ) async {
    await join(tester);
    it.permissions.passes['room'] = [
      pass({'gus': 'Lou', 'kim': 'Kim'}),
    ];
    await tapOn(tester, find.text('Staff room').first);
    await tapOn(tester, menu);
    await tapOn(tester, find.text('Take out and end the pass…'));
    expect(
      find.text(
        'The pass from Ann ends, and Kim came with it too. Both are taken out.',
      ),
      findsOne,
    );
    it.api.log.clear();
    await tapOn(tester, find.text('Take both out'));
    expect(it.api.log.first, contains('gus'));
  });

  testDesktop('taking a guest out works without seeing the passes', (
    tester,
  ) async {
    await join(tester);
    it.api.failure = ApiException.offline;
    await tapOn(tester, find.text('Staff room').first);
    await tapOn(tester, menu);
    await tapOn(tester, find.text('Take out and end the pass…'));
    expect(find.textContaining('Anyone else who came with it'), findsOne);
    expect(find.text('Take out'), findsOne);
  });

  testDesktop('codes can be compared, and nothing is remembered', (
    tester,
  ) async {
    await join(tester);
    it.calls.personCodes['gus:1'] = '1234 ' * 12;
    await tapOn(tester, find.text('Staff room').first);
    await tapOn(tester, menu);
    await tapOn(tester, find.text('Compare codes'));
    expect(find.textContaining("Null9 can't remember a guest"), findsOne);
    expect(find.text('Codes match'), findsNothing);
    expect(find.textContaining('Username'), findsNothing);
    await tapOn(tester, find.text('Close'));
    expect(it.session.knownDevices.verified, isEmpty);
  });

  for (final one in interfaces) {
    testDesktop('${one.name} shows who is a guest', (tester) async {
      final semantics = tester.ensureSemantics();
      if (one.isEdgeBar) FakeEdge();
      it.settings.interface = one.id;
      await join(tester, size: one.isEdgeBar ? desktop : one.leastSize);
      expect(tester.takeException(), isNull);
      expect(find.byIcon(guestIcon), findsWidgets);
      expect(
        find.bySemanticsLabel(RegExp('guest of Ann', caseSensitive: false)),
        findsWidgets,
      );
      semantics.dispose();
    });
  }
}
