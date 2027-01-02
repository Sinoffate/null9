import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/newcomers/models.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/screens/channel_list.dart';

import '../permissions/open_app.dart';

WaitingPerson _person(
  String id,
  String name, {
  String? invitedBy,
  String answer = '',
}) => WaitingPerson(
  id: id,
  name: name,
  username: id,
  askedAt: DateTime.now().subtract(const Duration(minutes: 1)),
  question: 'How do you know us?',
  answer: answer,
  invitedBy: invitedBy,
);

void main() {
  const approval = NewcomerChecks(needsApproval: true);
  late OpenApp it;

  void serve({
    Set<String> held = const {'view_channel', 'let_in_members'},
    NewcomerChecks? checks = approval,
  }) => it.api.serverList = [
    serverWith(
      ownerId: 'mako',
      held: held,
      hasParts: true,
      newcomerChecks: checks,
    ),
  ];

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
    serve();
    it.api.newcomers.people = [
      _person(
        'priya',
        'Priya',
        invitedBy: 'tess',
        answer: 'I raid with Tess on Fridays',
      ),
      _person('zed43', 'Zed'),
    ];
  });

  group('"Waiting to join"', () {
    testDesktop('has those who asked, with what helps to decide', (
      tester,
    ) async {
      await it.openSettings(tester, 'People');
      expect(find.text('Waiting to join'), findsOneWidget);
      expect(find.text('Priya'), findsOneWidget);
      expect(find.textContaining("@priya · Tess's invite"), findsOneWidget);
      expect(find.textContaining('@zed43 · With an invite'), findsOneWidget);
      expect(find.text('“I raid with Tess on Fridays”'), findsOneWidget);
      await tapOn(tester, find.text('Let in').first);
      expect(it.api.log, contains('let priya in'));
      expect(find.text('Priya is in now.'), findsOneWidget);
      expect(find.text('Priya'), findsNothing);
      // The keyboard goes on with the next one.
      expect(
        Focus.of(tester.element(find.text('Let in'))).hasPrimaryFocus,
        isTrue,
      );
      await tapOn(tester, find.text('Let in'));
      expect(find.text('Nobody is waiting.'), findsOneWidget);
      expect(
        Focus.of(tester.element(find.text('Waiting to join'))).hasPrimaryFocus,
        isTrue,
      );
      await tapOn(tester, find.text('Members'));
      expect(find.text('Find by name'), findsOneWidget);
    });

    testDesktop('says what another moderator did first', (tester) async {
      await it.openSettings(tester, 'People');
      it.api.newcomers.refusal = const ApiException(
        ApiProblem.conflict,
        'Someone else let them in already.',
        code: 'already_let_in',
      );
      await tapOn(tester, find.text('Let in').first);
      expect(find.text('Someone else let them in already.'), findsOneWidget);
      expect(find.text('Priya'), findsNothing);
    });

    testDesktop('refuses, and bans only if the person may', (tester) async {
      await it.openSettings(tester, 'People');
      await tapOn(tester, find.text('Refuse…').last);
      expect(find.text('Refuse Zed?'), findsOneWidget);
      expect(find.text('Refuse and ban'), findsNothing);
      await tapOn(tester, button('Refuse'));
      expect(it.api.log, contains('refuse zed43'));
      expect(find.text('Zed'), findsNothing);

      serve(held: {'view_channel', 'let_in_members', 'ban_members'});
      await it.session.reload();
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Refuse…'));
      await tapOn(tester, find.text('Refuse and ban'));
      await tapOn(tester, button('Refuse'));
      expect(it.api.log.where((one) => one.startsWith('ban priya')), [
        anything,
      ]);
      expect(it.api.log, isNot(contains('refuse priya')));
    });

    testDesktop('is not there for anyone else', (tester) async {
      serve(held: {'view_channel', 'kick_members'});
      await it.openSettings(tester, 'People');
      expect(find.text('Waiting to join'), findsNothing);
      expect(it.api.log, isNot(contains('waiting on s1')));
    });

    testWidgets('has a shorter name on a phone', (tester) async {
      await it.openSettings(tester, 'People', size: phone);
      expect(find.text('Waiting'), findsOneWidget);
      expect(find.text('Priya'), findsOneWidget);
    });
  });

  testDesktop('the list of channels counts them with the new reports', (
    tester,
  ) async {
    await it.open(tester);
    expect(
      find.bySemanticsLabel('Moderation, 2 waiting to join'),
      findsOneWidget,
    );
    await tapOn(tester, find.text('Moderation'));
    expect(
      find.bySemanticsLabel('Manage people, 2 waiting to join'),
      findsOneWidget,
    );
    it.api.newcomers.people = [];
    it.live.push({
      'type': 'newcomers_changed',
      'server_id': 's1',
      'is_new': false,
    });
    await tester.pumpAndSettle();
    expect(find.byType(CountBadge), findsNothing);
  });

  group('the settings', () {
    setUp(() {
      serve(
        held: {'view_channel', 'let_in_members', 'edit_welcome'},
        checks: const NewcomerChecks(),
      );
      it.api.newcomers.people = [];
    });

    testDesktop('turn each check on', (tester) async {
      await it.openSettings(tester, 'Welcome');
      expect(find.text('New people'), findsOneWidget);
      // It comes after the next release.
      expect(find.text('Message of the day'), findsNothing);
      expect(isEnabled(tester, 'Save'), isFalse);
      await tapOn(tester, find.text('Rules to accept'));
      await tapOn(tester, button('Save'));
      expect(find.text('Write the rules first.'), findsOneWidget);
      await tester.enterText(field('The rules'), 'Be kind.');
      await tapOn(tester, find.text('A moderator lets them in'));
      await tester.enterText(
        field('A question for them, if you want one'),
        'How do you know us?',
      );
      await tapOn(tester, find.text('Wait before writing'));
      await tapOn(tester, button('Show how it looks'));
      expect(find.text('The rules of nullHybrid'), findsOneWidget);
      expect(find.text('A moderator has to let you in'), findsOneWidget);
      expect(find.textContaining('in 10 minutes'), findsOneWidget);
      expect(isEnabled(tester, 'I accept the rules'), isFalse);
      await tapOn(tester, button('Close'));
      await tapOn(tester, button('Save'));
      expect(
        it.api.log,
        contains(
          'set checks {has_rules: true, rules: Be kind., needs_approval: true, '
          'question: How do you know us?, wait_minutes: 10}',
        ),
      );
      expect(isEnabled(tester, 'Save'), isFalse);
    });

    testDesktop('ask before letting in those who wait', (tester) async {
      it.api.newcomers
        ..now = approval
        ..people = [_person('priya', 'Priya'), _person('zed43', 'Zed')];
      await it.openSettings(tester, 'Welcome');
      await tapOn(tester, find.text('A moderator lets them in'));
      await tapOn(tester, button('Save'));
      expect(find.text('Let 2 people in?'), findsOneWidget);
      expect(it.api.log.where((one) => one.startsWith('set checks')), isEmpty);
      await tapOn(tester, button('Turn it off and let them in'));
      expect(
        it.api.log.where((one) => one.startsWith('set checks')),
        hasLength(1),
      );
    });

    testDesktop('are not there on an older server', (tester) async {
      serve(
        held: {'view_channel', 'kick_members', 'edit_welcome'},
        checks: null,
      );
      await it.open(tester);
      await tapOn(tester, find.text('Server settings'));
      expect(settingsPage('Welcome'), findsNothing);
    });
  });

  group('an invite', () {
    const held = {'view_channel', 'let_in_members', 'create_invites'};

    testDesktop('can let people straight in', (tester) async {
      serve(held: held);
      await it.openSettings(tester, 'Invites');
      await tapOn(tester, find.text('Let them straight in'));
      await tapOn(tester, button('Make invite'));
      expect(it.api.log.join('\n'), contains(', straight in'));
    });

    testDesktop('has no such choice while nobody has to wait', (tester) async {
      serve(held: held, checks: const NewcomerChecks());
      await it.openSettings(tester, 'Invites');
      expect(find.text('Let them straight in'), findsNothing);
    });

    testDesktop('says so in the list', (tester) async {
      serve(held: held);
      it.permissions.open = [
        Invite(
          id: 'i1',
          code: 'c0de',
          expiresAt: DateTime.now().add(const Duration(days: 1)),
          maxUses: 1,
          skipsApproval: true,
        ),
      ];
      await it.openSettings(tester, 'Invites');
      expect(find.text('For 1 person, lets them straight in'), findsOneWidget);
    });
  });

  testDesktop('the rules can be read again', (tester) async {
    serve(checks: const NewcomerChecks(hasRules: true));
    it.api.newcomers.now = const NewcomerChecks(
      hasRules: true,
      rules: 'Be kind.',
    );
    await it.open(tester);
    await tester.longPress(find.text('nullHybrid').first);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Rules'));
    expect(find.text('The rules of nullHybrid'), findsOneWidget);
    expect(find.text('Be kind.'), findsOneWidget);
  });
}
