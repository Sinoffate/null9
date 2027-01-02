import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/events/event_post.dart';
import 'package:null9/events/event_spots.dart';
import 'package:null9/events/planned_event.dart';
import 'package:null9/players/game_card.dart';
import 'package:null9/players/player_ask.dart';
import 'package:null9/players/players_card.dart';
import 'package:null9/players/spot_rows.dart';
import 'package:null9/screens/message_tile.dart';

import '../permissions/open_app.dart';
import 'player_ask_test.dart' show notice, spotNotice;

const _held = {...all, 'make_events', 'make_temporary_channels'};

/// Two gunners and a driller.
const _crew = <NewSpot>[
  (id: null, name: 'Gunner', places: 2),
  (id: null, name: 'Driller', places: 1),
];

void main() {
  late OpenApp it;

  ServerDetails server({
    Set<String> held = _held,
    bool hasPlayers = true,
    bool hasSpots = true,
  }) => serverWith(
    held: held,
    hasEvents: true,
    hasPlayers: hasPlayers,
    hasSpots: hasSpots,
    hasParts: true,
  );

  setUp(() {
    it = OpenApp();
    it.api.serverList = [server()];
    it.settings
      ..isTestVersion = true
      ..triesNext = true
      ..triesLater = true;
  });

  Message ask({
    String by = 'mako',
    String game = 'Deep Rock',
    int places = 4,
    DateTime? at,
    List<NewSpot> spots = const [],
  }) => it.api.post(
    'netcode',
    game,
    by: by,
    ask: NewAsk(
      places: spots.isEmpty
          ? places
          : spots.fold(0, (sum, s) => sum + s.places),
      startsAt: at,
      spots: spots,
    ),
  );

  Future<void> open(WidgetTester tester, {Size size = desktop}) async {
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await it.open(tester, size: size);
    if (size == phone) await tapOn(tester, find.text('netcode'));
    await tester.pumpAndSettle();
  }

  var seq = 2000;
  Future<void> hear(WidgetTester tester, Message message) async {
    it.live.event('message_updated', ++seq, message: message);
    await tester.pumpAndSettle();
  }

  Finder card(String text) => find.descendant(
    of: find.byType(PlayersCard),
    matching: find.text(text, findRichText: true),
  );

  List<String> asked() => [
    for (final line in it.api.log)
      if (RegExp('^(players|start|take back|spots|stand by|save|coming)')
          .hasMatch(line))
        line,
  ];

  group('the card', () {
    testDesktop('says who is in, and takes one press to be in', (tester) async {
      final id = ask().id;
      await open(tester);
      expect(card('Looking for players'), findsOneWidget);
      expect(card('Deep Rock'), findsOneWidget);
      expect(card('Now. It starts when it is full'), findsOneWidget);
      expect(card('1 of 4'), findsOneWidget);
      expect(find.textContaining('Update Null9'), findsNothing);
      await tapOn(tester, card("I'm in"));
      expect(card("You're in"), findsOneWidget);
      expect(card('2 of 4'), findsOneWidget);
      await tapOn(tester, card("I can't make it"));
      expect(card('1 of 4'), findsOneWidget);
      expect(asked(), ['players $id true', 'players $id false']);
    });

    testDesktop('can be started or taken back by whoever asked', (
      tester,
    ) async {
      final id = ask(by: 'ann').id;
      await open(tester);
      expect(isEnabled(tester, 'Start'), isFalse);
      expect(card("I'm in"), findsNothing);
      await hear(tester, it.api.players.set(id, people: ['ann', 'tess']));
      expect(isEnabled(tester, 'Start with 2'), isTrue);
      await tapOn(tester, card('Take it back'));
      await tapOn(tester, find.text('Keep it'));
      expect(asked(), isEmpty);
      await tapOn(tester, card('Start with 2'));
      expect(asked(), ['start $id null']);
      expect(card('It has started'), findsOneWidget);
    });

    testDesktop('joins the voice channel only when pressed', (tester) async {
      final id = ask().id;
      await open(tester);
      await hear(
        tester,
        it.api.players.set(
          id,
          people: ['mako', 'ann'],
          state: AskState.started,
          channelId: 'room',
        ),
      );
      expect(card('It has started'), findsOneWidget);
      expect(it.session.callChannel, isNull);
      await tapOn(tester, card('Join voice'));
      expect(it.session.callChannel?.id, 'room');
      // Its page took the place of the channel.
      await tapOn(tester, find.text('netcode').first);
      expect(card('You are there'), findsOneWidget);
    });

    testDesktop('says why there is no place', (tester) async {
      final id = ask(places: 2).id;
      await open(tester);
      await hear(tester, it.api.players.set(id, people: ['mako', 'tess']));
      expect(isEnabled(tester, 'Full'), isFalse);
      await hear(
        tester,
        it.api.players.set(id, people: ['mako'], mayJoin: false),
      );
      expect(isEnabled(tester, "I'm in"), isFalse);
      expect(card('You may not join voice channels here'), findsOneWidget);
      await hear(tester, it.api.players.set(id, state: AskState.takenBack));
      expect(card('Mako took it back'), findsOneWidget);
      expect(card("I'm in"), findsNothing);
    });

    testDesktop('someone who left the server is no longer in', (tester) async {
      final id = ask(places: 2).id;
      it.api.players.set(id, people: ['mako', 'tess']);
      await open(tester);
      expect(card('2 of 2'), findsOneWidget);
      it.api.memberList = [
        for (final one in people)
          if (one.id != 'tess') one,
      ];
      it.live.event('member_left', 101, user: 'tess');
      await tester.pumpAndSettle();
      expect(card('1 of 2'), findsOneWidget);
      expect(isEnabled(tester, "I'm in"), isTrue);
    });

    testDesktop('someone else was faster', (tester) async {
      final id = ask(places: 2).id;
      await open(tester);
      // The live update has not come yet.
      it.api.players.set(id, people: ['mako', 'tess']);
      await tapOn(tester, card("I'm in"));
      expect(card('Someone was faster. It is full now.'), findsOneWidget);
    });

    testDesktop('is plain text without the switch', (tester) async {
      ask();
      it.settings.triesLater = false;
      await open(tester);
      expect(find.byType(PlayersCard), findsNothing);
      expect(
        find.textContaining('Update Null9', findRichText: true),
        findsOneWidget,
      );
    });

    testDesktop('offers no editing', (tester) async {
      ask(by: 'ann');
      await open(tester);
      await tapOn(
        tester,
        find.descendant(
          of: find.byType(MessageTile),
          matching: find.byTooltip('Message options'),
        ),
      );
      expect(find.text('Delete'), findsOneWidget);
      expect(find.text('Edit'), findsNothing);
    });
  });

  group('spots', () {
    Finder row(String name) => find.descendant(
      of: find.byType(SpotRows),
      matching: find.ancestor(
        of: find.text(name),
        matching: find.byType(Container),
      ),
    );
    Finder inRow(String name, String text) =>
        find.descendant(of: row(name).first, matching: find.text(text));

    testDesktop('can be taken, changed and given back', (tester) async {
      final id = ask(spots: _crew).id;
      await open(tester);
      expect(inRow('Gunner', '1 of 2'), findsOneWidget);
      expect(card("I'm in"), findsNothing);
      await tapOn(tester, inRow('Driller', 'Take it'));
      expect(inRow('Driller', 'You'), findsOneWidget);
      await tapOn(tester, inRow('Gunner', 'Take it'));
      expect(inRow('Gunner', 'You'), findsOneWidget);
      await tapOn(tester, card("I can't make it"));
      expect(asked(), [
        'players $id true spot1',
        'players $id true spot0',
        'players $id false',
      ]);
    });

    testDesktop('someone else took it, and standing by', (tester) async {
      final id = ask(spots: _crew).id;
      await open(tester);
      final players = it.api.players;
      final tess = players.person('tess');
      players.set(
        id,
        people: ['mako', 'tess'],
        spots: [
          players.asks[id]!.spots!.first,
          Spot(id: 'spot1', name: 'Driller', places: 1, people: [tess]),
        ],
      );
      await tapOn(tester, inRow('Driller', 'Take it'));
      expect(
        card('Tess took Driller a moment before you. Gunner is still open.'),
        findsOneWidget,
      );
      await tapOn(tester, inRow('Driller', 'Stand by'));
      expect(inRow('Driller', 'Standing by'), findsOneWidget);
      expect(inRow('Driller', '1 of 1. You stand by'), findsOneWidget);
      await tapOn(tester, inRow('Driller', 'Standing by'));
      expect(asked().skip(1), [
        'stand by $id true spot1',
        'stand by $id false spot1',
      ]);
    });

    testDesktop('can be changed by whoever asked', (tester) async {
      final id = ask(by: 'ann', spots: _crew).id;
      await open(tester);
      await tapOn(tester, find.byTooltip('More about Deep Rock'));
      await tapOn(tester, find.text('Change the spots…'));
      expect(
        find.byTooltip('Remove Gunner'),
        findsOneWidget,
        reason: 'It is there, but Ann has it.',
      );
      await tapOn(tester, find.byTooltip('More places for Driller'));
      await tapOn(tester, find.text('Save'));
      expect(asked(), ['spots $id Gunner 2, Driller 2']);
    });
  });

  for (final size in [phone, desktop]) {
    testWidgets('everything fits in large text at ${size.width}', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      ask(by: 'ann', spots: _crew);
      ask(at: DateTime.now().add(const Duration(days: 2)));
      await open(tester, size: size);
      it.live.push({'type': 'players_notice', ...notice()});
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Not now'));
      await tapOn(tester, find.byTooltip('Add something'));
      await tapOn(tester, find.text('Ask for players'));
      await tapOn(tester, find.text('Add spots'));
      expect(tester.takeException(), isNull);
    });
  }

  group('asking', () {
    Future<void> openWindow(WidgetTester tester) async {
      await tapOn(tester, find.byTooltip('Add something'));
      await tapOn(tester, find.text('Ask for players'));
    }

    Future<void> type(WidgetTester tester, String label, String text) async {
      await tester.enterText(
        find.descendant(
          of: find.bySemanticsLabel(RegExp('^$label')),
          matching: find.byType(EditableText),
        ),
        text,
      );
      await tester.pumpAndSettle();
    }

    testDesktop('sends how many play', (tester) async {
      await open(tester);
      await openWindow(tester);
      expect(isEnabled(tester, 'Ask in netcode'), isFalse);
      await type(tester, 'Game', 'Valheim');
      await tapOn(tester, find.byTooltip('More players'));
      await tapOn(tester, find.text('Ask in netcode'));
      final sent = it.api.posted.last.players!;
      expect((sent.game, sent.places, sent.spots), ('Valheim', 5, null));
      // It remembers the number.
      await openWindow(tester);
      expect(find.text('5'), findsOneWidget);
    });

    testDesktop('sends spots, and saves them for the next time', (
      tester,
    ) async {
      await open(tester);
      await openWindow(tester);
      await type(tester, 'Game', 'Raid');
      await tapOn(tester, find.text('Add spots'));
      await type(tester, 'Name of spot 1', 'Tank');
      await tapOn(tester, find.text('Add a spot'));
      expect(isEnabled(tester, 'Ask in netcode'), isFalse);
      await type(tester, 'Name of spot 2', 'Healer');
      await tapOn(tester, find.text('Save these spots…'));
      final dialog = find.byType(AlertDialog).last;
      await tester.enterText(
        find.descendant(of: dialog, matching: find.byType(EditableText)),
        'Usual',
      );
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Save'));
      expect(asked(), ['save set Raid, Usual: Tank 1, Healer 1']);
      await tapOn(tester, find.text('Ask in netcode'));
      final sent = it.api.posted.last.players!;
      expect(sent.spotOf('ann')!.name, 'Tank');
      expect(sent.places, 2);

      await openWindow(tester);
      await type(tester, 'Game', 'raid');
      await tapOn(tester, find.text('Add spots'));
      await tapOn(tester, find.text('Usual'));
      expect(find.text('Healer'), findsWidgets);
    });

    testDesktop('keeps what was written when it did not work', (tester) async {
      await open(tester);
      await openWindow(tester);
      await type(tester, 'Game', 'Valheim');
      it.api.failure = const ApiException(ApiProblem.offline, 'Offline.');
      await tapOn(tester, find.text('Ask in netcode'));
      expect(find.text('Offline.'), findsOneWidget);
      it.api.failure = null;
      await tapOn(tester, find.text('Ask in netcode'));
      expect(it.api.posted.single.players!.game, 'Valheim');
    });

    testDesktop('is not there on an older server', (tester) async {
      it.api.serverList = [server(hasPlayers: false, hasSpots: false)];
      await open(tester);
      // There is nothing else to add here either.
      expect(find.byTooltip('Add something'), findsNothing);
    });
  });

  group('news about a game', () {
    Finder inCard(String text) => find.descendant(
      of: find.byType(GameCard),
      matching: find.textContaining(text),
    );

    testDesktop('joins from its card, and closes it', (tester) async {
      await open(tester);
      it.live.push({'type': 'players_notice', ...notice()});
      await tester.pumpAndSettle();
      expect(inCard('Deep Rock starts'), findsOneWidget);
      expect(inCard('Tess and you.'), findsOneWidget);
      await tapOn(tester, inCard('Join'));
      expect(it.session.callChannel?.id, 'room');
      expect(find.byType(GameCard), findsNothing);
    });

    testDesktop('goes by itself after a minute', (tester) async {
      await open(tester);
      it.live.push({'type': 'players_notice', ...notice()});
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(find.byType(GameCard), findsNothing);
    });

    testDesktop('takes an open spot', (tester) async {
      final id = ask(spots: _crew).id;
      await open(tester);
      it.live.push({
        'type': 'spot_notice',
        ...spotNotice({'message_id': id, 'spot_id': 'spot1'}),
      });
      await tester.pumpAndSettle();
      await tapOn(tester, inCard('Take it'));
      expect(asked(), ['players $id true spot1']);
      expect(find.text('You have Driller.'), findsOneWidget);
    });
  });

  group('an event', () {
    final start = DateTime.now().add(const Duration(days: 1));
    PlannedEvent raid({String? madeBy = 'mako'}) => PlannedEvent(
      id: 'e1',
      channelId: 'room',
      title: 'Raid',
      startsAt: start,
      madeBy: madeBy,
      mayChange: madeBy == 'ann',
      people: const ['tess', 'mako'],
      post: const EventPlacing(channelId: 'netcode', seq: 101),
      spots: const [
        Spot(
          id: 'tank',
          name: 'Tank',
          places: 1,
          people: [(id: 'mako', name: 'Mako')],
        ),
        Spot(id: 'healer', name: 'Healer', places: 2),
      ],
    );
    Finder shown(String text) =>
        find.descendant(of: find.byType(EventSpots), matching: find.text(text));

    Future<void> load(WidgetTester tester) async {
      await open(tester);
      await it.session.events.load('s1');
      await tester.pumpAndSettle();
    }

    testDesktop('takes people with a spot and without', (tester) async {
      it.api.planned = [raid()];
      await load(tester);
      expect(shown('Coming without a spot'), findsOneWidget);
      expect(shown('1 person'), findsOneWidget);
      await tapOn(tester, shown('Take it'));
      expect(shown('You'), findsOneWidget);
      await tapOn(tester, shown('Come without a spot'));
      expect(shown('2 people'), findsOneWidget);
      await tapOn(tester, shown('Stand by'));
      expect(asked(), [
        'coming e1 true healer',
        'coming e1 true null',
        'stand by at e1 true tank',
      ]);
    });

    testDesktop('is planned with spots, which stay unless changed', (
      tester,
    ) async {
      it.api.planned = [raid(madeBy: 'ann')];
      await load(tester);
      await tapOn(
        tester,
        find.descendant(
          of: find.byType(EventPost),
          matching: find.byTooltip('More'),
        ),
      );
      await tapOn(tester, find.textContaining('Change'));
      expect(find.text('Healer'), findsNWidgets(2));
      expect(find.textContaining("Tank can't go below 1"), findsOneWidget);
      expect(find.text('Without spots'), findsNothing);
      await tapOn(tester, find.byTooltip('More places for Healer'));
      await tapOn(tester, find.text('Save'));
      expect(it.api.planned.single.spots!.last.places, 3);
    });
  });
}
