import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/costs/cost_parts.dart';
import 'package:null9/costs/costs_view.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../permissions/open_app.dart';
import 'fake_cost_api.dart';

ServerDetails _server({
  Set<String> held = all,
  bool hasCosts = true,
  bool hasTasks = false,
}) {
  final server = serverWith(held: held);
  return ServerDetails(
    id: server.id,
    name: server.name,
    seq: server.seq,
    ownerId: 'mako',
    permissions: server.permissions,
    roles: server.roles,
    groups: server.groups,
    channels: server.channels,
    hasPins: true,
    hasTasks: hasTasks,
    hasCosts: hasCosts,
  );
}

Finder _amount(String label) => find.descendant(
  of: find.byWidgetPredicate((w) => w is MoneyField && w.label == label),
  matching: find.byType(EditableText),
);

void main() {
  late OpenApp opened;
  late FakeCostApi costs;

  setUp(() {
    opened = OpenApp();
    opened.api
      ..serverList = [_server()]
      ..viewerIds['netcode'] = {'ann', 'tess', 'mako', 'vee'};
    opened.settings
      ..isTestVersion = true
      ..triesNext = true
      ..triesLater = true;
    costs = opened.api.costs;
  });

  /// The server says that something about a list changed.
  Future<void> hear(
    WidgetTester tester,
    FakeCostList list, {
    bool isAsk = false,
  }) {
    opened.live.push({
      'type': isAsk ? 'cost_list_asked' : 'costs_changed',
      'server_id': 's1',
      'channel_id': list.channelId,
      'list_id': list.id,
    });
    return tester.pumpAndSettle();
  }

  Future<void> openCosts(WidgetTester tester, {Size size = desktop}) async {
    await opened.open(tester, size: size);
    if (size == phone) await tapOn(tester, find.text('netcode').first);
    await tapOn(tester, find.byTooltip('Kept here'));
    await tapOn(tester, find.text('Costs'));
  }

  Future<void> choose(WidgetTester tester, String menu, String entry) async {
    await tapOn(tester, find.byTooltip(menu).first);
    await tapOn(tester, find.text(entry));
  }

  Future<void> type(WidgetTester tester, Finder field, String text) async {
    await tester.enterText(field, text);
    await tester.pumpAndSettle();
  }

  group('nothing hints at it', () {
    for (final (why, prepare) in <(String, void Function())>[
      ('without the switch', () => opened.settings.triesLater = false),
      (
        'on an older server',
        () => opened.api.serverList = [_server(hasCosts: false)],
      ),
    ]) {
      testDesktop(why, (tester) async {
        prepare();
        costs.add('Friday evenings');
        await opened.open(tester);
        await tapOn(tester, find.byTooltip('Kept here'));
        expect(find.text('Costs'), findsNothing);
        expect(opened.api.log, isNot(contains('costs of netcode')));
      });
    }

    testDesktop('to someone who is on no list', (tester) async {
      costs.add('Friday evenings', joined: ['tess', 'mako']);
      await opened.open(tester);
      await tapOn(tester, find.byTooltip('Kept here'));
      expect(find.text('Costs'), findsNothing);
    });
  });

  testDesktop('a list shows who owes whom, and each cost', (tester) async {
    final list = costs.add('Friday evenings', asked: {'vee': 'ann'});
    costs
      ..addCost(list, 'Pizza', 4600)
      ..addCost(
        list,
        'Server',
        1200,
        by: 'mako',
        repeatsOn: DateTime(2099, 1, 27),
      );
    await openCosts(tester);
    expect(find.text('You get back'), findsOneWidget);
    // 46 by three, less her part of the server.
    expect(find.text('€26.66'), findsOneWidget);
    expect(find.text('Tess owes you'), findsOneWidget);
    expect(find.text('€19.33'), findsOneWidget);
    expect(find.text('Mako owes you'), findsOneWidget);
    expect(find.text('€7.33'), findsOneWidget);
    expect(find.text('Waiting for a yes from Vee'), findsOneWidget);
    expect(find.textContaining('You paid, 29 December'), findsOneWidget);
    expect(
      find.text('Every month. The next one is on 27 January 2099'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Only the 3 of you see this list. Whoever runs this server can read '
        'it too.',
      ),
      findsOneWidget,
    );

    await tapOn(tester, find.text('Pizza'));
    expect(find.text('Your part'), findsOneWidget);
    expect(find.text('€15.34'), findsOneWidget);
    expect(find.text('Part of Tess'), findsOneWidget);
  });

  testDesktop('someone who was asked says yes', (tester) async {
    final list = costs.add(
      'Friday evenings',
      joined: ['tess', 'mako'],
      asked: {'ann': 'tess'},
    );
    await openCosts(tester);
    expect(
      find.textContaining('Tess asks you to join this list of shared costs'),
      findsOneWidget,
    );
    expect(find.textContaining('in euro'), findsOneWidget);
    expect(
      find.textContaining('so can whoever runs this server'),
      findsOneWidget,
    );
    expect(opened.api.log, isNot(contains('costs ${list.id}')));
    await tapOn(tester, find.text('Join the list'));
    expect(list.joined, contains('ann'));
    expect(find.text('Nothing is written down yet.'), findsOneWidget);
  });

  testDesktop('someone who was asked says no', (tester) async {
    final list = costs.add('Friday', joined: ['tess'], asked: {'ann': 'tess'});
    await openCosts(tester);
    await tapOn(tester, find.text('No, thanks'));
    expect(list.asked, isEmpty);
    expect(list.joined, ['tess']);
    expect(find.text('You are on no list here'), findsOneWidget);
    expect(find.text('You are no longer on this list'), findsNothing);
  });

  testDesktop('the card of someone who asks opens the list', (tester) async {
    await opened.open(tester);
    final list = costs.add(
      'Friday evenings',
      channelId: 'roadmap',
      joined: ['tess'],
      asked: {'ann': 'tess'},
    );
    await hear(tester, list, isAsk: true);
    expect(
      find.text('Tess asks you to join a list of shared costs'),
      findsOneWidget,
    );
    await tapOn(tester, find.text('Look at it'));
    expect(find.text('Look at it'), findsNothing);
    expect(find.text('Join the list'), findsOneWidget);
    expect(opened.session.channel?.id, 'roadmap');
  });

  testDesktop('a cost is written down in equal parts', (tester) async {
    final list = costs.add('Friday evenings');
    await openCosts(tester);
    await tapOn(tester, find.text('Write down a cost'));
    await type(tester, field('What'), 'Pizza');
    expect(isEnabled(tester, 'Write it down'), isFalse);
    await type(tester, _amount('How much'), '1.000');
    expect(isEnabled(tester, 'Write it down'), isFalse);
    await type(tester, _amount('How much'), '46,00');
    expect(find.text('€15.34'), findsOneWidget);
    expect(find.text('€15.33'), findsNWidgets(2));
    await tapOn(tester, find.widgetWithText(PersonBox, 'Mako'));
    expect(find.text('€23.00'), findsNWidgets(2));
    await tapOn(tester, find.text('Write it down'));
    expect(list.entries.single.shares, {'ann': 2300, 'tess': 2300});
    expect(find.text('Pizza'), findsOneWidget);
    expect(find.text('You paid, today'), findsOneWidget);
    expect(find.text('Tess owes you'), findsOneWidget);
  });

  testDesktop('parts that are not equal have to add up', (tester) async {
    final list = costs.add('Friday evenings', joined: ['ann', 'tess']);
    await openCosts(tester);
    await tapOn(tester, find.text('Write down a cost'));
    await type(tester, field('What'), 'Pizza');
    await type(tester, _amount('How much'), '20');
    await tapOn(tester, find.text('Not in equal parts…'));
    await type(tester, _amount('Part of You'), '12');
    await type(tester, _amount('Part of Tess'), '6.50');
    expect(find.text('€1.50 of €20.00 is still missing.'), findsOneWidget);
    expect(isEnabled(tester, 'Write it down'), isFalse);
    await type(tester, _amount('Part of Tess'), '9');
    expect(find.text('The parts are €1.00 more than €20.00.'), findsOneWidget);
    await type(tester, _amount('Part of Tess'), '8');
    await tapOn(tester, find.text('Write it down'));
    expect(list.entries.single.shares, {'ann': 1200, 'tess': 800});
  });

  testDesktop('a lost answer does not write a cost down twice', (tester) async {
    final list = costs.add('Friday evenings');
    await openCosts(tester);
    await tapOn(tester, find.text('Write down a cost'));
    await type(tester, field('What'), 'Pizza');
    await type(tester, _amount('How much'), '46');
    costs.losesAnswer = true;
    await tapOn(tester, find.text('Write it down'));
    expect(find.textContaining('The cost was not written down'), findsOne);
    await tapOn(tester, find.text('Try again'));
    expect(list.entries, hasLength(1));
    expect(costs.nonces, hasLength(1));
    expect(find.text('Pizza'), findsOneWidget);
  });

  testDesktop('a cost is changed, stopped and deleted', (tester) async {
    final list = costs.add('Friday evenings');
    costs
      ..addCost(list, 'Not mine', 900, by: 'mako')
      ..addCost(list, 'Server', 1200, repeatsOn: DateTime(2099, 1, 27));
    await openCosts(tester);
    await choose(tester, 'Options of this cost', 'Change it…');
    await type(tester, _amount('How much'), '15');
    await tapOn(tester, find.text('Save'));
    expect(list.entries.first.amount, 1500);
    expect(find.textContaining(', changed'), findsOneWidget);

    await choose(tester, 'Options of this cost', 'Stop repeating');
    expect(list.entries.first.repeatsOn, isNull);

    await choose(tester, 'Options of this cost', 'Delete it…');
    await tapOn(tester, button('Delete'));
    expect(list.entries.single.what, 'Not mine');

    // Only whoever wrote or paid it may do that.
    await tapOn(tester, find.byTooltip('Options of this cost'));
    expect(find.text('This is not right…'), findsOneWidget);
    expect(find.text('Change it…'), findsNothing);
    expect(find.text('Delete it…'), findsNothing);
  });

  testDesktop('a cost that someone doubts does not count', (tester) async {
    final list = costs.add('Friday evenings');
    final entry = costs.addCost(list, 'Pizza', 4600, by: 'mako');
    await openCosts(tester);
    expect(find.text('You owe'), findsOneWidget);
    await choose(tester, 'Options of this cost', 'This is not right…');
    await type(
      tester,
      field('Why? You can leave this empty'),
      'I was not there.',
    );
    await tapOn(tester, find.text('Say so'));
    expect(
      find.text('You said this is not right: I was not there.'),
      findsOneWidget,
    );
    expect(find.text('It doesn\'t count for now.'), findsOneWidget);
    expect(find.text('All even'), findsOneWidget);
    await tapOn(tester, find.text('It is right now'));
    expect(find.text('You owe'), findsOneWidget);

    costs.objection(list, entry.id, 'tess', '');
    await hear(tester, list);
    expect(find.text('Tess says this is not right.'), findsOneWidget);
  });

  testDesktop('someone pays back, and can take it back', (tester) async {
    final list = costs.add('Friday evenings', joined: ['ann', 'tess']);
    costs.addCost(list, 'Pizza', 4000, by: 'tess');
    await openCosts(tester);
    expect(find.text('To Tess'), findsOneWidget);
    await tapOn(tester, find.text('I paid it back…'));
    await type(tester, _amount('How much'), '5');
    costs.losesAnswer = true;
    await tapOn(tester, find.text('Tell Tess'));
    await tapOn(tester, find.text('Try again'));
    expect(list.payments, hasLength(1));
    expect(
      find.text('You said that you paid Tess €5.00. Waiting for Tess.'),
      findsOneWidget,
    );
    // It doesn't count yet, and the rest can still be paid.
    expect(find.text('€20.00'), findsOneWidget);
    await tapOn(tester, find.text('I paid it back…'));
    expect(
      tester.widget<EditableText>(_amount('How much')).controller.text,
      '15.00',
    );
    await tapOn(tester, find.text('Cancel'));
    await tapOn(tester, find.text('Take it back'));
    expect(list.payments, isEmpty);
  });

  testDesktop('a payment counts once it is confirmed', (tester) async {
    final list = costs.add('Friday evenings', joined: ['ann', 'tess']);
    costs
      ..addCost(list, 'Pizza', 4000)
      ..addPayment(list, 2000, from: 'tess', to: 'ann');
    await openCosts(tester);
    expect(find.text('Tess says they paid you €20.00'), findsOneWidget);
    expect(find.text('Tess owes you'), findsOneWidget);
    await tapOn(tester, find.text('I got it'));
    expect(list.payments.single.isReceived, isTrue);
    expect(find.text('All even'), findsOneWidget);

    await tapOn(tester, find.text('Paid back'));
    expect(find.text('Tess paid you'), findsOneWidget);
    await choose(tester, 'Options of this payment', 'It did not arrive');
    expect(list.payments, isEmpty);
  });

  testDesktop('a payment that did not arrive goes', (tester) async {
    final list = costs.add('Friday evenings', joined: ['ann', 'tess']);
    costs
      ..addCost(list, 'Pizza', 4000)
      ..addPayment(list, 2000, from: 'tess', to: 'ann');
    await openCosts(tester);
    await tapOn(tester, find.text('Not yet'));
    expect(list.payments, isEmpty);
    expect(find.text('I got it'), findsNothing);
    expect(
      find.text('Tess can say so again once it is there.'),
      findsOneWidget,
    );
  });

  testDesktop('people who left stand in one sum', (tester) async {
    final list = costs.add('Friday evenings')..fromPeopleWhoLeft['ann'] = 1533;
    await openCosts(tester);
    expect(find.text('People who left'), findsOneWidget);
    await tapOn(tester, find.text('Let it go…'));
    await tapOn(tester, button('Let it go'));
    expect(list.fromPeopleWhoLeft, isEmpty);
    expect(find.text('People who left'), findsNothing);
  });

  testDesktop('someone leaves, and hears what is open', (tester) async {
    final list = costs.add('Friday evenings', joined: ['tess', 'ann']);
    costs.addCost(list, 'Pizza', 4000, by: 'tess');
    await openCosts(tester);
    await tapOn(tester, find.byTooltip('Options of this list'));
    // Tess runs it.
    expect(find.text('Delete the list…'), findsNothing);
    await tapOn(tester, find.text('Leave the list…'));
    expect(find.text('Leave "Friday evenings"?'), findsOneWidget);
    expect(find.textContaining('You still owe Tess €20.00.'), findsOneWidget);
    await tapOn(tester, button('Leave the list'));
    expect(list.joined, ['tess']);
    expect(find.text('You are on no list here'), findsOneWidget);
    expect(find.text('You are no longer on this list'), findsNothing);
  });

  testDesktop('whoever was taken off sees nothing of it', (tester) async {
    final list = costs.add('Friday evenings', joined: ['tess', 'ann']);
    costs.addCost(list, 'Pizza', 4000, by: 'tess');
    await openCosts(tester);
    list.joined.remove('ann');
    await hear(tester, list);
    expect(find.text('You are no longer on this list'), findsOneWidget);
    expect(find.text('Pizza'), findsNothing);
    expect(find.text('Friday evenings'), findsNothing);
    // The next time, there is no tab.
    await tapOn(tester, find.byTooltip('Kept here'));
    await tapOn(tester, find.byTooltip('Kept here'));
    expect(find.text('Costs'), findsNothing);
  });

  testDesktop('whoever runs a list takes someone off it', (tester) async {
    final list = costs.add('Friday evenings', asked: {'vee': 'ann'});
    await openCosts(tester);
    await choose(tester, 'Options of this list', 'Who is on it');
    expect(find.text('Even, runs the list'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Take Mako off the list'));
    await tapOn(tester, button('Take them off'));
    expect(list.joined, ['ann', 'tess']);
    await tapOn(tester, find.text('Close').last);

    await choose(tester, 'Options of this list', 'Change the name…');
    await type(tester, field('Name'), 'Saturdays');
    await tapOn(tester, find.text('Save'));
    expect(find.text('Saturdays'), findsOneWidget);

    await choose(tester, 'Options of this list', 'Ask someone else…');
    await tapOn(tester, find.widgetWithText(PersonBox, 'Mako'));
    await tapOn(tester, find.text('Ask them'));
    expect(list.asked.keys, {'vee', 'mako'});

    await choose(tester, 'Options of this list', 'Delete the list…');
    await tapOn(tester, button('Delete the list'));
    expect(costs.all, isEmpty);
    expect(find.text('You are on no list here'), findsOneWidget);
  });

  testDesktop('the plus starts the first list', (tester) async {
    opened.api.serverList = [_server(hasTasks: true)];
    await opened.open(tester);
    await tapOn(tester, find.byTooltip('Add something'));
    expect(find.text('Write down a cost'), findsNothing);
    await tapOn(tester, find.text('Keep in this channel'));
    await tapOn(tester, find.text('Write down a cost'));
    expect(find.text('A list for shared costs'), findsOneWidget);
    await type(tester, field('Name'), 'Friday evenings');
    await tapOn(tester, find.widgetWithText(PersonBox, 'Tess'));
    await tapOn(tester, button('Ask them'));
    final list = costs.all.values.single;
    expect(list.joined, ['ann']);
    expect(list.asked, {'tess': 'ann'});
    expect(find.text('Waiting for a yes from Tess'), findsOneWidget);
    expect(find.byType(CostsView), findsOneWidget);
  });

  testDesktop('another list is one menu away', (tester) async {
    costs
      ..add('Friday evenings')
      ..add('Server', joined: ['ann', 'mako'], currency: 'USD');
    await openCosts(tester);
    await tapOn(tester, find.text('Friday evenings'));
    await tapOn(tester, find.text('Server'));
    expect(find.textContaining('Only the 2 of you'), findsOneWidget);
    await tapOn(tester, find.text('Write down a cost'));
    expect(find.text(r'$'), findsOneWidget);
    expect(find.text('Server'), findsWidgets);
  });

  testDesktop('older costs are one press away', (tester) async {
    costs.pageSize = 2;
    final list = costs.add('Friday evenings');
    for (var i = 1; i <= 5; i++) {
      costs.addCost(list, 'Pizza $i', 300);
    }
    await openCosts(tester, size: const Size(1440, 2400));
    expect(find.text('Pizza 3'), findsNothing);
    await tapOn(tester, find.text('Show earlier costs'));
    expect(find.text('Pizza 2'), findsOneWidget);
    await hear(tester, list);
    await tapOn(tester, find.text('Show earlier costs'));
    expect(find.text('Pizza 1'), findsOneWidget);
    expect(find.text('Show earlier costs'), findsNothing);
  });

  testDesktop('without a connection it only shows', (tester) async {
    final list = costs.add('Friday evenings');
    costs.addCost(list, 'Pizza', 4600, by: 'mako');
    await openCosts(tester);
    opened.live
      ..failure = Exception('no way there')
      ..drop();
    await tester.pumpAndSettle();
    expect(find.textContaining('Not connected. This is from'), findsOneWidget);
    expect(find.text('Pizza'), findsOneWidget);
    expect(isEnabled(tester, 'Write down a cost'), isFalse);
    expect(isEnabled(tester, 'I paid it back…'), isFalse);
  });

  testDesktop('something that did not work out is said', (tester) async {
    final list = costs.add('Friday', joined: ['tess'], asked: {'ann': 'tess'});
    await openCosts(tester);
    costs.failure = const ApiException(
      ApiProblem.conflict,
      'The list is full.',
    );
    await tapOn(tester, find.text('Join the list'));
    expect(find.text('The list is full.'), findsOneWidget);
    expect(list.joined, ['tess']);
  });

  testDesktop('someone who may not write can still settle', (tester) async {
    opened.api.serverList = [
      _server(held: {'view_channel'}),
    ];
    final list = costs.add('Friday evenings', joined: ['ann', 'tess']);
    costs.addCost(list, 'Pizza', 4000, by: 'tess');
    await openCosts(tester);
    expect(find.text('Write down a cost'), findsNothing);
    expect(isEnabled(tester, 'I paid it back…'), isTrue);
    await tapOn(tester, find.byTooltip('Options of this list'));
    expect(find.text('Ask someone else…'), findsNothing);
    expect(find.text('Leave the list…'), findsOneWidget);
  });

  testDesktop('streamer mode hides an invite in what others wrote', (
    tester,
  ) async {
    const invite = 'null9.example/#abcdef';
    final list = costs.add('Name $invite');
    costs.addCost(
      list,
      'What $invite',
      4600,
      by: 'mako',
      objections: {'tess': 'Why $invite'},
    );
    await openCosts(tester);
    expect(find.textContaining('abcdef'), findsNWidgets(3));
    StreamerMode.setUse(opened.settings, StreamerModeUse.always);
    await tester.pumpAndSettle();
    expect(find.textContaining('abcdef'), findsNothing);
    expect(find.textContaining('(invite hidden)'), findsNWidgets(3));
    await choose(tester, 'Options of this list', 'Leave the list…');
    expect(find.textContaining('abcdef'), findsNothing);
  });

  testWidgets('it fits a phone with large letters', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final list = costs.add('Friday evenings that never seem to end');
    costs
      ..addCost(list, 'Pizza with a name that is rather long', 123456789)
      ..addCost(list, 'Drinks', 4600, by: 'mako')
      ..addPayment(list, 123456, from: 'tess', to: 'ann');
    await openCosts(tester, size: phone);
    expect(find.text('Tess says they paid you €1,234.56'), findsOneWidget);
    await tapOn(tester, find.text('Write down a cost'));
    await type(tester, _amount('How much'), '123456.78');
    await tapOn(tester, find.text('Not in equal parts…'));
    expect(tester.takeException(), isNull);
  });

  testDesktop('the keyboard opens the parts of a cost', (tester) async {
    final list = costs.add('Friday evenings');
    costs.addCost(list, 'Pizza', 4600);
    await openCosts(tester);
    final ink = tester.element(find.text('Pizza'));
    Focus.of(ink).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Your part'), findsOneWidget);
  });
}
