import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/newcomers/joining_page.dart';
import 'package:null9/newcomers/models.dart';
import 'package:null9/screens/bar_tab.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/timeline_view.dart';

import '../permissions/open_app.dart';

Joining _at(
  JoinStep step, {
  String rulesId = 'r1',
  String rules = '',
  String question = '',
  DateTime? until,
}) => Joining(
  serverId: 's2',
  serverName: 'Friday raids',
  step: step,
  rulesId: rulesId,
  rules: rules,
  question: question,
  until: until,
);

const _in = Joining(
  serverId: 's2',
  serverName: 'Friday raids',
  step: JoinStep.isIn,
);

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
  });

  final rules = _at(JoinStep.rules, rules: 'Be kind.\n\nNo spoilers.');
  final ask = _at(JoinStep.ask, question: 'How do you know us?');
  final waiting = _at(JoinStep.waiting, until: DateTime(2027, 1, 16, 12));
  final refused = _at(JoinStep.refused, until: DateTime(2027, 1, 9, 12));

  void isMemberNow() => it.api.serverList = [
    ...it.api.serverList,
    const ServerDetails(id: 's2', name: 'Friday raids'),
  ];

  Future<void> useInvite(WidgetTester tester) async {
    await it.session.acceptInvite('c0de');
    await tester.pumpAndSettle();
  }

  Future<void> change(WidgetTester tester, List<Joining> now) async {
    it.api.newcomers.mine = now;
    it.live.push({'type': 'joining_changed', 'server_id': 's2'});
    await tester.pumpAndSettle();
  }

  testDesktop('leads from the rules to the question and to waiting', (
    tester,
  ) async {
    it.api.newcomers.mine = [rules];
    await it.open(tester);
    expect(find.byType(JoiningPage), findsNothing);
    expect(find.widgetWithText(BarTab, 'Friday raids'), findsOneWidget);
    await useInvite(tester);
    expect(it.api.log, contains('accept c0de, knows checks'));
    expect(find.text('The rules of Friday raids'), findsOneWidget);
    expect(find.text('Be kind.'), findsOneWidget);
    expect(find.text('No spoilers.'), findsOneWidget);
    // Nothing of another server stands beside it.
    expect(find.byType(ChannelList), findsNothing);

    it.api.newcomers.next = ask;
    await tapOn(tester, button('I accept the rules'));
    expect(it.api.log, contains('accept rules r1 of s2'));
    expect(find.text('A moderator has to let you in'), findsOneWidget);
    expect(find.textContaining('whose invite you have'), findsOneWidget);

    it.api.newcomers.next = waiting;
    await tester.enterText(field('How do you know us?'), ' Lou knows me ');
    await tapOn(tester, button('Ask to join'));
    expect(it.api.log, contains('ask s2: Lou knows me'));
    expect(find.text('You asked to join'), findsOneWidget);
    expect(find.textContaining('Sat, Jan 16'), findsOneWidget);
    // The other servers work as always.
    await tapOn(tester, find.widgetWithText(BarTab, 'nullHybrid'));
    expect(find.byType(JoiningPage), findsNothing);
    expect(find.byType(ChannelList), findsOneWidget);
    await tapOn(tester, find.widgetWithText(BarTab, 'Friday raids'));
    expect(find.text('You asked to join'), findsOneWidget);
  });

  testDesktop('opens the server when rules were all it asked', (tester) async {
    it.api.newcomers.mine = [rules];
    await it.open(tester);
    await useInvite(tester);
    it.api.newcomers.next = _in;
    isMemberNow();
    await tapOn(tester, button('I accept the rules'));
    expect(it.session.serverId, 's2');
    expect(find.byType(JoiningPage), findsNothing);
    expect(find.widgetWithText(BarTab, 'Friday raids'), findsOneWidget);
  });

  testDesktop('shows the newer rules if they changed meanwhile', (
    tester,
  ) async {
    it.api.newcomers.mine = [rules];
    await it.open(tester);
    await useInvite(tester);
    it.api.newcomers
      ..refusal = const ApiException(
        ApiProblem.conflict,
        'The rules have changed.',
        code: 'rules_changed',
      )
      ..mine = [_at(JoinStep.rules, rulesId: 'r2', rules: 'Be very kind.')];
    await tapOn(tester, button('I accept the rules'));
    expect(find.text('The rules have changed.'), findsOneWidget);
    expect(find.text('Be very kind.'), findsOneWidget);
    it.api.newcomers.next = waiting;
    await tapOn(tester, button('I accept the rules'));
    expect(it.api.log, contains('accept rules r2 of s2'));
  });

  testDesktop('opens the server once a moderator lets them in', (tester) async {
    it.api.newcomers.mine = [waiting];
    await it.open(tester);
    await useInvite(tester);
    isMemberNow();
    await change(tester, [_in]);
    expect(it.session.serverId, 's2');
    expect(find.byType(JoiningPage), findsNothing);
    expect(find.text('Friday raids let you in.'), findsOneWidget);
    expect(it.api.log, contains('seen s2'));
  });

  testDesktop('leaves what is open alone when a moderator lets them in', (
    tester,
  ) async {
    it.api.newcomers.mine = [waiting];
    await it.open(tester);
    isMemberNow();
    await change(tester, [_in]);
    expect(it.session.serverId, 's1');
    await tapOn(tester, find.text('Show'));
    expect(it.session.serverId, 's2');
  });

  testDesktop('takes a request back', (tester) async {
    it.api.newcomers.mine = [waiting];
    await it.open(tester);
    await useInvite(tester);
    await tapOn(tester, button('Take the request back'));
    expect(it.api.log, contains('give up s2'));
    expect(find.byType(JoiningPage), findsNothing);
    expect(find.widgetWithText(BarTab, 'Friday raids'), findsNothing);
  });

  testDesktop('a refusal goes once it is closed, but another one shows', (
    tester,
  ) async {
    it.api.newcomers.mine = [waiting];
    await it.open(tester);
    await useInvite(tester);
    await change(tester, [refused]);
    expect(find.text('Friday raids did not let you in'), findsOneWidget);
    expect(find.textContaining('Sat, Jan 9'), findsOneWidget);
    // They use the account for another server.
    expect(find.text('Delete my account…'), findsNothing);
    await tapOn(tester, button('Close'));
    expect(find.byType(JoiningPage), findsNothing);
    await change(tester, [refused]);
    expect(find.widgetWithText(BarTab, 'Friday raids'), findsNothing);
    await change(tester, [
      _at(JoinStep.refused, until: DateTime(2027, 2, 9, 12)),
    ]);
    expect(find.widgetWithText(BarTab, 'Friday raids'), findsOneWidget);
  });

  testDesktop('is the first thing someone without a server sees', (
    tester,
  ) async {
    it.api
      ..serverList = []
      ..newcomers.mine = [refused];
    await it.open(tester);
    expect(find.text('Friday raids did not let you in'), findsOneWidget);
    await tapOn(tester, button('Delete my account…'));
    expect(find.text('Delete my account…'), findsNothing);
    await tapOn(tester, button('Cancel'));
    await tapOn(tester, button('Close'));
    expect(find.text('You are not in a server yet'), findsOneWidget);
  });

  testWidgets('has a title and a way back on a phone', (tester) async {
    it.api.newcomers.mine = [rules];
    await it.open(tester, size: phone);
    await useInvite(tester);
    expect(find.text('Join Friday raids'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Back'));
    expect(find.byType(JoiningPage), findsNothing);
    expect(find.byType(ChannelList), findsOneWidget);
  });

  testDesktop('nothing of it shows before the next release', (tester) async {
    it.settings.triesNext = false;
    it.api.newcomers.mine = [waiting];
    await it.open(tester);
    await useInvite(tester);
    expect(it.api.log, contains('accept c0de'));
    expect(it.api.log, isNot(contains('joining')));
    expect(it.session.serverId, 's2');
  });

  group('someone new', () {
    testDesktop('reads for how long they only read', (tester) async {
      it.api.serverList = [
        serverWith(
          ownerId: 'mako',
          held: {'view_channel'},
          writesAt: DateTime.now().add(const Duration(minutes: 7, seconds: 30)),
        ),
      ];
      await it.open(tester);
      expect(find.byType(Composer), findsNothing);
      expect(
        find.textContaining('You can write and join calls in 8 minutes.'),
        findsOneWidget,
      );
      expect(it.session.onlyReadsAt(it.session.channel!.id), isTrue);
      it.api.serverList = [serverWith(ownerId: 'mako')];
      await it.session.reload();
      await tester.pumpAndSettle();
      expect(find.textContaining('You can write and join'), findsNothing);
    });
  });
}
