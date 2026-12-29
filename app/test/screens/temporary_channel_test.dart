import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/permissions/models.dart';

import '../permissions/open_app.dart';

const _maker = {
  'view_channel',
  'send_messages',
  'connect',
  'speak',
  'make_temporary_channels',
};
const _owner = {...all, 'make_temporary_channels'};

/// The group Games, with Workshop and the temporary channel Match 2.
ServerDetails _games({
  Set<String> held = _maker,
  Set<String>? onServer,
  Temporary match = const Temporary(madeBy: 'tess', maxPeople: 5),
  String name = 'Match 2',
}) => ServerDetails(
  id: 's1',
  name: 'nullHybrid',
  seq: 100,
  ownerId: 'mako',
  permissions: onServer ?? held.difference({'make_temporary_channels'}),
  roles: roles,
  groups: [
    Group(id: 'games', name: 'Games', permissions: held),
    const Group(id: 'work', name: 'Work', permissions: {'view_channel'}),
  ],
  channels: [
    Channel(
      id: 'workshop',
      name: 'Workshop',
      kind: ChannelKind.voice,
      groupId: 'games',
      followsGroup: true,
      permissions: held,
    ),
    Channel(
      id: 'match',
      name: name,
      kind: ChannelKind.voice,
      groupId: 'games',
      followsGroup: true,
      temporary: match,
      permissions: held,
    ),
    const Channel(
      id: 'netcode',
      name: 'netcode',
      kind: ChannelKind.text,
      groupId: 'work',
      permissions: {'view_channel'},
    ),
  ],
);

void main() {
  late OpenApp it;
  setUp(() => it = OpenApp()..api.serverList = [_games()]);

  final plus = find.byTooltip('Make a channel in Games');

  void callersAre(List<String> ids) => it.live.push({
    'type': 'presence',
    'server_id': 's1',
    'online': ids,
    'calls': {
      'match': {for (final id in ids) id: <String, Object?>{}},
    },
  });

  Future<void> choose(WidgetTester tester, String people) async {
    await tapOn(tester, find.byType(DropdownButtonFormField<int?>));
    await tapOn(tester, find.text(people).last);
  }

  group('in the list', () {
    testDesktop('show how many people are in them, live', (tester) async {
      await it.open(tester);
      expect(find.text('Temporary, 0 of 5'), findsOneWidget);
      callersAre(['tess', 'vee']);
      await tester.pumpAndSettle();
      expect(find.text('Temporary, 2 of 5'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          'Match 2, temporary voice channel, 2 of 5 people',
        ),
        findsOneWidget,
      );
    });

    testDesktop('count people without a limit', (tester) async {
      it.api.serverList = [_games(match: const Temporary())];
      await it.open(tester);
      expect(find.text('Temporary'), findsOneWidget);
      callersAre(['tess']);
      await tester.pumpAndSettle();
      expect(find.text('Temporary, 1 person'), findsOneWidget);
    });

    testDesktop('have a plus only where one may be made', (tester) async {
      await it.open(tester);
      expect(plus, findsOneWidget);
      expect(find.byTooltip('Make a channel in Work'), findsNothing);
      it.api.serverList = [
        _games(held: _maker.difference({'make_temporary_channels'})),
      ];
      it.live.event('access_changed', 101);
      await tester.pumpAndSettle();
      expect(plus, findsNothing);
    });

    testDesktop('can be made in a group that is still empty', (tester) async {
      it.api.serverList = [_games().withChannels(const [])];
      await it.open(tester);
      expect(plus, findsOneWidget);
    });

    testDesktop('can be made and changed with a right click', (tester) async {
      it.api.serverList = [_games(match: const Temporary(madeBy: 'ann'))];
      await it.open(tester);
      Future<void> rightClick(String text) async {
        await tester.tap(find.text(text).first, buttons: kSecondaryButton);
        await tester.pumpAndSettle();
      }

      await rightClick('Workshop');
      expect(find.text('Rename'), findsNothing);
      expect(find.textContaining('Make a voice channel'), findsNothing);
      await tapOn(tester, find.text('Make a temporary channel in Games'));
      expect(find.text('Go there now'), findsOneWidget);
      await tapOn(tester, button('Cancel'));

      await rightClick('Match 2');
      expect(find.text('How many people fit'), findsOneWidget);
      await tapOn(tester, find.text('Rename'));
      await tester.enterText(field('Name'), 'Final');
      await tapOn(tester, button('Save'));
      expect(it.api.log, contains('rename temporary match Final'));
    });

    testDesktop('are a click away', (tester) async {
      await it.open(tester);
      await tapOn(tester, find.text('Match 2'));
      expect(it.session.callChannel!.name, 'Match 2');
    });
  });

  group('making one', () {
    testDesktop('goes there, and says which call that ends', (tester) async {
      await it.open(tester);
      await it.session.joinCall(it.session.server!.channels.first);
      await tester.pumpAndSettle();
      await tapOn(tester, plus);
      expect(find.text('Make a temporary channel'), findsOneWidget);
      expect(
        find.textContaining('People who can see the voice channels in Games'),
        findsOneWidget,
      );
      expect(
        find.text('Go there now. You will leave Workshop'),
        findsOneWidget,
      );
      await tester.enterText(field('Name'), 'Match 3');
      await tapOn(tester, button('Make channel'));
      expect(it.api.log, contains('make temporary Match 3 in games for 5'));
      expect(find.text('Make a temporary channel'), findsNothing);
      expect(it.session.callChannel!.name, 'Match 3');
      expect(it.session.channel!.name, 'Match 3');
    });

    testDesktop('can leave you where you are', (tester) async {
      await it.open(tester);
      await tapOn(tester, plus);
      await tester.enterText(field('Name'), 'Match 3');
      await choose(tester, 'No limit');
      await tapOn(tester, find.text('Go there now'));
      await tapOn(tester, button('Make channel'));
      expect(it.api.log, contains('make temporary Match 3 in games for null'));
      expect(it.session.callChannel, isNull);
      expect(it.session.channel!.name, isNot('Match 3'));
      expect(find.text('Match 3'), findsOneWidget);
    });

    testDesktop('does not offer to go where you may not join', (tester) async {
      it.api.serverList = [
        _games(held: _maker.difference({'connect'})),
      ];
      await it.open(tester);
      await tapOn(tester, plus);
      expect(find.textContaining('Go there now'), findsNothing);
      await tester.enterText(field('Name'), 'Match 3');
      await tapOn(tester, button('Make channel'));
      expect(it.session.callChannel, isNull);
    });

    testDesktop('keeps what was typed when it is refused', (tester) async {
      await it.open(tester);
      await tapOn(tester, plus);
      await tapOn(tester, button('Make channel'));
      expect(find.text('Give the channel a name.'), findsOneWidget);
      await tester.enterText(field('Name'), 'Match 3');
      it.api.failure = const ApiException(
        ApiProblem.conflict,
        'This server has too many temporary channels.',
      );
      await tapOn(tester, button('Make channel'));
      expect(
        find.text('This server has too many temporary channels.'),
        findsOneWidget,
      );
      expect(find.text('Match 3'), findsOneWidget);
      expect(isEnabled(tester, 'Make channel'), isTrue);
      it.api.failure = null;
    });

    testWidgets('fills a phone and opens the channel', (tester) async {
      await it.open(tester, size: phone);
      await tapOn(tester, plus);
      expect(find.byTooltip('Back'), findsOneWidget);
      expect(find.text('Cancel'), findsNothing);
      await tester.enterText(field('Name'), 'Match 3');
      await tapOn(tester, button('Make channel'));
      expect(it.session.callChannel!.name, 'Match 3');
      expect(find.byTooltip('Options for Match 3'), findsOneWidget);
    });
  });

  group('for someone who may also make lasting ones', () {
    setUp(() => it.api.serverList = [_games(held: _owner, onServer: _owner)]);

    testDesktop('are a third choice, in the chosen group', (tester) async {
      await it.open(tester);
      await tapOn(tester, plus);
      expect(find.text('Make a channel'), findsWidgets);
      await tapOn(tester, find.text('Temporary voice'));
      expect(find.textContaining('cannot change between'), findsNothing);
      expect(find.text('Who can see it'), findsNothing);
      await tester.enterText(field('Channel name'), 'Match 3');
      await tapOn(tester, button('Make channel'));
      expect(it.api.log, contains('make temporary Match 3 in games for 5'));
      expect(it.session.callChannel!.name, 'Match 3');
    });

    testDesktop('leave the plus making a lasting one in the group', (
      tester,
    ) async {
      await it.open(tester);
      await tapOn(tester, plus);
      await tester.enterText(field('Channel name'), 'Lounge');
      await tapOn(tester, button('Make channel'));
      expect(it.api.log, contains('create Lounge voice'));
      expect(it.permissions.madeWith!.$1, 'games');
    });

    testDesktop('take no part in arranging the list', (tester) async {
      await it.open(tester);
      await tester.tap(find.text('Match 2').first, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Rename'), findsOneWidget);
      expect(find.text('Rename Match 2'), findsNothing);
      expect(find.textContaining('Move Match 2'), findsNothing);
      expect(find.text('Add a spacer below Match 2'), findsNothing);
      expect(find.text('Delete Match 2'), findsOneWidget);
    });

    testDesktop('are not offered without the permission', (tester) async {
      it.api.serverList = [_games(held: all, onServer: all)];
      await it.open(tester);
      await tapOn(tester, plus);
      expect(find.text('Temporary voice'), findsNothing);
    });

    testDesktop('have no choices that the server refuses', (tester) async {
      await it.openSettings(tester, 'Channel permissions');
      await tapOn(tester, find.byType(DropdownButtonFormField<Place>));
      await tapOn(tester, find.text('Match 2').last);
      expect(
        find.textContaining('This channel follows Games.', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('Give it its own settings'), findsNothing);
      await tapOn(tester, find.byTooltip('More for Match 2'));
      expect(find.text('Move to a group'), findsNothing);
      expect(find.text('Delete'), findsOneWidget);
    });
  });

  group('the menu', () {
    Future<void> openMenu(WidgetTester tester) async {
      await it.open(tester);
      await tapOn(tester, find.text('Match 2').first);
      await tapOn(tester, find.byTooltip('Options for Match 2'));
    }

    testDesktop('lets the maker rename and limit it', (tester) async {
      it.api.serverList = [
        _games(match: const Temporary(madeBy: 'ann', maxPeople: 7)),
      ];
      await openMenu(tester);
      await tapOn(tester, find.text('Rename'));
      await tester.enterText(field('Name'), 'Final');
      await tapOn(tester, button('Save'));
      expect(it.api.log, contains('rename temporary match Final'));
      await tapOn(tester, find.byTooltip('Options for Match 2'));
      await tapOn(tester, find.text('How many people fit'));
      expect(find.text('7 people'), findsOneWidget);
      expect(find.textContaining('takes nobody out'), findsOneWidget);
      await choose(tester, '3 people');
      await tapOn(tester, button('Save'));
      expect(it.api.log, contains('limit temporary match 3'));
    });

    testDesktop('is there for whoever manages the channel', (tester) async {
      it.api.serverList = [
        _games(held: _maker.union({'manage_channels'})),
      ];
      await openMenu(tester);
      expect(find.text('Rename'), findsOneWidget);
    });

    testDesktop('is hidden from others, and from a maker who may no longer', (
      tester,
    ) async {
      await it.open(tester);
      await tapOn(tester, find.text('Match 2').first);
      expect(find.byTooltip('Options for Match 2'), findsNothing);
      it.api.serverList = [
        _games(
          held: _maker.difference({'make_temporary_channels'}),
          match: const Temporary(madeBy: 'ann'),
        ),
      ];
      it.live.event('access_changed', 101);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Options for Match 2'), findsNothing);
    });
  });

  testDesktop('say that they are full, and offer nothing else', (tester) async {
    await it.open(tester);
    it.api.callFailure = const ApiException(
      ApiProblem.conflict,
      'That channel is full.',
    );
    await tapOn(tester, find.text('Match 2').first);
    expect(find.text('Match 2 is full.'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });

  testDesktop('can be allowed in a group, with a line on what it allows', (
    tester,
  ) async {
    it.api.serverList = [_games(held: _owner, onServer: _owner)];
    await it.openSettings(tester, 'Channel permissions');
    await tapOn(tester, find.byType(DropdownButtonFormField<Place>));
    await tapOn(tester, find.text('Workshop').last);
    expect(find.text('Make temporary voice channels'), findsNothing);
    await tapOn(tester, find.byType(DropdownButtonFormField<Place>));
    await tapOn(tester, find.text('Games (group)').last);
    expect(find.text('Make temporary voice channels'), findsOneWidget);
  });

  for (final size in [desktop, phone]) {
    testWidgets('are readable with large text at $size', (tester) async {
      final handle = tester.ensureSemantics();
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      it.api.serverList = [
        _games(name: 'A temporary channel with quite a long name'),
      ];
      await it.open(tester, size: size);
      expect(find.text('Temporary, 0 of 5'), findsOneWidget);
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await tapOn(tester, plus);
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      expect(tester.takeException(), isNull);
      handle.dispose();
    });
  }
}
