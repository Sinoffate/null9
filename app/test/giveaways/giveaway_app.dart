import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/giveaways/giveaway.dart';
import 'package:null9/giveaways/own_giveaways.dart';
import 'package:null9/screens/message_tile.dart';

import '../direct/direct_app.dart';

export '../direct/direct_app.dart';

/// Not a real one.
const madeUpKey = 'MADE-UPKEY-FORTESTS';
const otherKey = 'OTHER-UPKEY-FORTESTS';
const game = 'Tower of Hats';
const Winner tessWins = (id: 'tess', name: 'Tess');
const Winner makoWins = (id: 'mako', name: 'Mako');

/// Ann, who may see and do what comes later, on a server that knows giveaways.
Future<OpenApp> openGiveaways(
  WidgetTester tester, {
  Size size = desktop,
  bool hasGiveaways = true,
  bool triesLater = true,
  Set<String> held = all,
  List<FakeChat> Function(FakeDirect direct)? chats,
  void Function(OpenApp it)? before,
}) async {
  final it = await openDirect(
    tester,
    size: size,
    chats: chats,
    before: (it) {
      it.api.serverList = [
        serverWith(
          held: held,
          hasGiveaways: hasGiveaways,
          maxFileBytes: 1000,
          hasParts: true,
        ),
      ];
      it.settings.triesLater = triesLater;
      before?.call(it);
    },
  );
  it.live.ready({'s1': 0});
  await tester.pumpAndSettle();
  if (size == phone) await tapOn(tester, find.text('netcode'));
  return it;
}

Giveaway gives({
  int keys = 1,
  bool byHand = false,
  GiveawayState state = GiveawayState.open,
  int entered = 0,
}) => Giveaway(
  game: game,
  endsAt: DateTime.now().add(const Duration(days: 1)),
  keys: keys,
  left: keys,
  byHand: byHand,
  state: state,
  entered: entered,
);

extension Giving on OpenApp {
  OwnGiveaways get own => session.giveaways;
  FakeGifts get gifts => direct!.gifts;
  KeptGiveaway get kept => own.all.single;

  /// Everything that went to the server.
  String get told => [...api.log, for (final m in api.posted) m.body].join(' ');

  /// Ann gives these keys away, as the window does it.
  Future<Message> give(WidgetTester tester, List<String> keys) async {
    final timeline = session.timeline!;
    timeline.draftGiveaway
      ..game = game
      ..keys = keys;
    await own.begin(timeline);
    await tester.pumpAndSettle();
    return api.posted.last;
  }

  int _seq() => 5000 + api.log.length + live.hashCode % 7 + _told++;

  /// The server says what became of a card.
  Future<void> says(WidgetTester tester, Message message) async {
    live
      ..event('message_updated', _seq(), message: message)
      ..push({'type': 'giveaways_changed', 'server_id': 's1'});
    await tester.pumpAndSettle();
  }

  /// The server draws these.
  Future<void> draw(
    WidgetTester tester,
    String messageId,
    List<Winner> winners,
  ) async {
    api.giveaways.next = winners;
    await says(tester, api.giveaways.draw(messageId));
  }
}

int _told = 0;

Finder onCard(String text) => find.descendant(
  of: find.byType(MessageTile),
  matching: find.text(text, findRichText: true),
);
