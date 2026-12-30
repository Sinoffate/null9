import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/profiles/profile_window.dart';
import 'package:null9/screens/people_sidebar.dart';
import 'package:null9/screens/settings_view.dart';
import 'package:null9/status/person_status.dart';
import 'package:null9/status/status_look.dart';
import 'package:null9/status/status_window.dart';
import 'package:null9/theme/look.dart';

import '../interfaces/command_line_test.dart' as command_line;
import '../permissions/open_app.dart';

const _offline = ApiException(ApiProblem.offline, 'No answer.');

Member _with(Member member, PersonStatus status) => Member(
  id: member.id,
  username: member.username,
  displayName: member.displayName,
  roleIds: member.roleIds,
  status: status,
);

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
  });

  const exam = PersonStatus(
    availability: Availability.doNotDisturb,
    words: 'Back after the exam',
  );
  void give(Map<String, PersonStatus> statuses) => it.api.memberList = [
    for (final member in people)
      _with(member, statuses[member.id] ?? member.status),
  ];

  void presence(List<String> online, {List<String> idle = const []}) =>
      it.live.push({
        'type': 'presence',
        'server_id': 's1',
        'online': online,
        'calls': <String, Object>{},
        if (idle.isNotEmpty) 'idle': idle,
        'activities': {
          'mako': {'name': 'Hollow Hills', 'since': 1},
        },
      });

  final sidebar = find.byType(PeopleSidebar);
  Finder inList(String text) =>
      find.descendant(of: sidebar, matching: find.text(text));
  Finder sign(IconData icon, {Finder? of}) =>
      find.descendant(of: of ?? sidebar, matching: find.byIcon(icon));
  const moon = Icons.bedtime, bar = Icons.do_not_disturb_on;
  final you = find.byTooltip('You');
  final window = find.byType(StatusWindow);

  for (final isRoomy in [true, false]) {
    testDesktop('others show their status, ${isRoomy ? 'roomy' : 'tight'}', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      it.settings.look = Look.standard.copyWith(
        spacing: isRoomy ? Spacing.roomy : Spacing.compact,
      );
      give({
        'mako': exam,
        'vee': const PersonStatus(
          availability: Availability.away,
          emoji: '🌴',
          words: 'On holiday',
        ),
      });
      await it.open(tester);
      presence(['ann', 'mako', 'tess'], idle: ['tess']);
      await tester.pumpAndSettle();

      expect(sign(bar), findsOneWidget);
      // Tess uses none of their devices. Vee is offline, so only the words are left.
      expect(sign(moon), findsOneWidget);
      expect(inList('Back after the exam'), findsOneWidget);
      expect(inList('🌴 On holiday'), findsOneWidget);
      // The words come before the game.
      expect(inList('Playing Hollow Hills'), findsNothing);
      expect(
        find.semantics.byLabel(
          RegExp(r'Mako, do not disturb[^]*Back after the exam'),
        ),
        findsOne,
      );
      expect(
        find.semantics.byLabel(RegExp('Vee, away', multiLine: true)),
        findsNothing,
      );

      // Someone is back.
      presence(['ann', 'mako', 'tess']);
      await tester.pumpAndSettle();
      expect(sign(moon), findsNothing);

      await tapOn(tester, inList('Mako'));
      final profile = find.byType(ProfileWindow);
      for (final text in [
        'Do not disturb',
        'Back after the exam',
        'Playing Hollow Hills',
      ]) {
        expect(
          find.descendant(of: profile, matching: find.text(text)),
          findsOneWidget,
        );
      }
      semantics.dispose();
    });
  }

  testDesktop('nothing of it shows while the switch is off', (tester) async {
    it.settings.triesNext = false;
    give({'mako': exam});
    it.api.account = it.api.account.withStatus(exam);
    await it.open(tester);
    presence(['ann', 'mako', 'tess'], idle: ['tess']);
    await tester.pumpAndSettle();
    expect(find.byIcon(moon), findsNothing);
    expect(find.byIcon(bar), findsNothing);
    expect(find.text('Back after the exam'), findsNothing);
    expect(inList('Playing Hollow Hills'), findsOneWidget);
    await tapOn(tester, inList('Mako'));
    expect(find.text('Do not disturb'), findsNothing);
    await tapOn(tester, find.text('Close'));

    await tapOn(tester, you);
    expect(find.text('Sign out'), findsOneWidget);
    expect(find.text('Away'), findsNothing);
    expect(find.text('Write a status…'), findsNothing);
    await tapOn(tester, you);
    await tapOn(tester, find.text('Settings'));
    expect(
      find.descendant(
        of: find.byType(SettingsList),
        matching: find.text('Status'),
      ),
      findsNothing,
    );
  });

  testDesktop('an older server leaves it out of the menu and settings', (
    tester,
  ) async {
    const ann = Account(
      id: 'ann',
      username: 'ann',
      displayName: 'Ann',
      hasStatuses: false,
    );
    it.api.account = ann;
    await it.open(tester);
    await tapOn(tester, you);
    expect(find.text('Sign out'), findsOneWidget);
    expect(find.text('Away'), findsNothing);
    await tapOn(tester, you);
    await tapOn(tester, find.text('Settings'));
    expect(find.text('Status'), findsNothing);
  });

  testDesktop('a choice counts at once, and comes back if it fails', (
    tester,
  ) async {
    await it.open(tester);
    presence(['ann']);
    await tester.pumpAndSettle();
    await tapOn(tester, you);
    await tapOn(tester, find.text('Do not disturb'));
    expect(it.api.statuses.single.availability, Availability.doNotDisturb);
    // At the top, and in the list.
    expect(sign(bar, of: you), findsOneWidget);
    expect(sign(bar), findsOneWidget);

    it.api.failure = _offline;
    await tapOn(tester, you);
    await tapOn(tester, find.text('Online'));
    expect(find.text('Your status was not saved. Try again.'), findsOneWidget);
    expect(sign(bar, of: you), findsOneWidget);
  });

  testDesktop('nothing can be chosen without a connection', (tester) async {
    await it.open(tester);
    it.live.failure = Exception('gone');
    it.live.drop();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(you);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('You are offline'), findsOneWidget);
    expect(isEnabled(tester, 'Away'), isFalse);
    expect(isEnabled(tester, 'Sign out'), isTrue);
  });

  testDesktop('words of their own, with an emoji, for an hour', (tester) async {
    await it.open(tester);
    presence(['ann']);
    await tester.pumpAndSettle();
    await tapOn(tester, you);
    await tapOn(tester, find.text('Write a status…'));
    expect(isEnabled(tester, 'Save'), isFalse);
    expect(find.text('Remove it'), findsNothing);
    expect(find.textContaining('After 1 hour, '), findsOneWidget);

    final words = field('Your words, up to 128 characters');
    await tester.enterText(words, 'a' * 130);
    await tester.pump();
    expect(find.text('2 too many'), findsOneWidget);
    expect(isEnabled(tester, 'Save'), isFalse);
    await tester.enterText(words, 'a' * 120);
    await tester.pump();
    expect(find.text('8 left'), findsOneWidget);
    await tester.enterText(words, ' Lunch ');
    await tester.pump();
    expect(find.textContaining('left'), findsNothing);
    await tapOn(tester, find.bySemanticsLabel('Choose an emoji').last);
    await tester.enterText(
      find.descendant(
        of: find.widgetWithText(AlertDialog, 'Choose an emoji'),
        matching: find.byType(EditableText),
      ),
      '🍜',
    );
    await tester.pumpAndSettle();
    await tapOn(tester, find.byKey(const ValueKey('🍜')));
    // As others will see it.
    expect(
      find.descendant(of: window, matching: find.text('🍜 Lunch')),
      findsOneWidget,
    );

    // What was typed stays if it does not work out.
    it.api.failure = _offline;
    await tapOn(tester, find.text('Save'));
    expect(find.text('Your status was not saved. Try again.'), findsOneWidget);
    it.api.failure = null;
    await tapOn(tester, find.text('Save'));
    expect(window, findsNothing);
    final sent = it.api.statuses.single;
    expect((sent.emoji, sent.words), ('🍜', 'Lunch'));
    final minutes = sent.endsAt!.difference(DateTime.now()).inMinutes;
    expect(minutes, inInclusiveRange(58, 60));
    expect(inList('🍜 Lunch'), findsOneWidget);

    // A choice keeps the words, and the cross removes only them.
    await tapOn(tester, you);
    await tapOn(tester, find.text('Away'));
    expect(it.api.statuses.last.line, '🍜 Lunch');
    await tapOn(tester, you);
    await tapOn(tester, find.byTooltip('Remove your words'));
    expect(
      it.api.statuses.last,
      const PersonStatus(availability: Availability.away),
    );
    expect(find.text('Write a status…'), findsOneWidget);
  });

  testDesktop('words can stay, end at a chosen time, or be removed', (
    tester,
  ) async {
    it.api.account = it.api.account.withStatus(const PersonStatus(words: 'Hi'));
    await it.open(tester);
    Future<void> openWindow() async {
      await tapOn(tester, you);
      await tapOn(tester, find.widgetWithText(MenuItemButton, 'Hi'));
    }

    Future<void> choose(String end) async {
      await tapOn(
        tester,
        find.byWidgetPredicate((one) => one is DropdownButtonFormField),
      );
      await tapOn(tester, find.textContaining(end).last);
    }

    await openWindow();
    expect(find.text('Never'), findsOneWidget);
    await choose('At the end of the day');
    await tapOn(tester, find.text('Save'));
    final now = DateTime.now();
    expect(
      it.api.statuses.last.endsAt,
      DateTime(now.year, now.month, now.day + 1),
    );

    await openWindow();
    await choose('Choose a time');
    // The person changed their mind.
    await tapOn(tester, find.text('Cancel').last);
    expect(find.text('Tomorrow, 12:00 AM'), findsOneWidget);
    await choose('Choose a time');
    await tapOn(tester, find.text('OK'));
    await tapOn(tester, find.text('OK'));
    await tapOn(tester, find.text('Save'));
    expect(
      it.api.statuses.last.endsAt,
      DateTime(now.year, now.month, now.day + 1),
    );

    await openWindow();
    await tapOn(tester, find.text('Remove it'));
    expect(it.api.statuses.last, const PersonStatus());
  });

  testDesktop('words that are over are not sent again', (tester) async {
    it.api.account = it.api.account.withStatus(
      PersonStatus(
        words: 'Hi',
        endsAt: DateTime.now().subtract(const Duration(minutes: 1)),
      ),
    );
    await it.open(tester);
    await tapOn(tester, you);
    await tapOn(tester, find.widgetWithText(MenuItemButton, 'Hi'));
    expect(find.text('Choose a time that is still to come.'), findsOneWidget);
    expect(isEnabled(tester, 'Save'), isFalse);
    await tapOn(tester, find.text('Cancel'));
    await tapOn(tester, you);
    // The server would refuse them, and they would keep the person from being away.
    await tapOn(tester, find.text('Away'));
    expect(
      it.api.statuses.single,
      const PersonStatus(availability: Availability.away),
    );
  });

  testDesktop('being away by itself is off until it is turned on', (
    tester,
  ) async {
    var idle = const Duration(hours: 1);
    it.idleTime = () async => idle;
    await it.open(tester);
    List<Object?> told() => [
      for (final message in it.live.socket.sent)
        if (message case {'type': 'idle', 'idle': final idle}) idle,
    ];
    await tester.pump(const Duration(minutes: 11));
    expect(told(), isEmpty);

    await tapOn(tester, find.text('Settings'));
    await tapOn(tester, find.text('Status'));
    await tapOn(tester, find.text('Show when you are away'));
    for (var n = 0; n < 125; n++) {
      await tester.pump(const Duration(seconds: 5));
    }
    expect(told(), [true]);
    idle = Duration.zero;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(told(), [true, false]);

    // The switch for what is coming also ends it.
    idle = const Duration(hours: 1);
    for (var n = 0; n < 125; n++) {
      await tester.pump(const Duration(seconds: 5));
    }
    expect(told().last, true);
    it.settings.triesNext = false;
    await tester.pumpAndSettle();
    expect(told().last, false);
  });

  testWidgets('on a phone it opens from below, also with large text', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await it.open(tester, size: phone);
    presence(['ann']);
    await tester.pumpAndSettle();
    await tapOn(tester, you);
    expect(find.byType(BottomSheet), findsOneWidget);
    await tapOn(tester, find.text('Away'));
    expect(find.byType(BottomSheet), findsNothing);
    expect(sign(moon, of: you), findsOneWidget);

    await tapOn(tester, you);
    await tapOn(tester, find.text('Write a status…'));
    await tester.enterText(
      field('Your words, up to 128 characters'),
      'Lunch, and then a long walk in the forest behind the house',
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tapOn(tester, find.text('Save'));
    expect(it.api.statuses.last.availability, Availability.away);
    expect(it.api.statuses.last.words, startsWith('Lunch'));
    expect(tester.takeException(), isNull);
  });

  testDesktop('the command line has it too', (tester) async {
    it.settings.interface = commandLineInterface.id;
    await it.open(tester);
    await command_line.run(tester, '/away');
    expect(it.api.statuses.last.availability, Availability.away);
    expect(find.text('Others see that you are away.'), findsOneWidget);
    await command_line.run(tester, '/status Lunch, back at two');
    expect(it.api.statuses.last.words, 'Lunch, back at two');
    expect(it.api.statuses.last.availability, Availability.away);
    await command_line.run(tester, '/dnd');
    expect(it.api.statuses.last.words, 'Lunch, back at two');
    await command_line.run(tester, '/status ');
    expect(
      it.api.statuses.last,
      const PersonStatus(availability: Availability.doNotDisturb),
    );
    await command_line.run(tester, '/status ${'a' * 129}');
    expect(find.text('Too long by 1'), findsOneWidget);
    expect(it.api.statuses, hasLength(4));

    it.settings.triesNext = false;
    await tester.pumpAndSettle();
    await command_line.run(tester, '/online');
    expect(it.api.statuses, hasLength(4));
  });

  testWidgets('says a day only when it is not today', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (inner) {
            context = inner;
            return const SizedBox();
          },
        ),
      ),
    );
    final now = DateTime(2027, 1, 31, 14);
    String say(DateTime time) => dayAndTime(context, time, now: now);
    expect(say(DateTime(2027, 1, 31, 18)), '6:00 PM');
    expect(say(DateTime(2027, 2, 1, 18)), 'tomorrow, 6:00 PM');
    expect(say(DateTime(2027, 2, 2, 18)), 'Feb 2, 6:00 PM');
  });
}
