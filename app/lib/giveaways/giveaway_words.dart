import 'package:material_ui/material_ui.dart';

import '../polls/poll_times.dart' show dayText;
import 'giveaway.dart';

/// "a key", or "a gift" where there is none.
String _thing(Giveaway giveaway) => giveaway.byHand ? 'gift' : 'key';

/// What stands above the name of the game.
String giveawaySign(Giveaway giveaway) {
  final Giveaway(:state, :winners, :keys) = giveaway;
  final thing = _thing(giveaway);
  if (state == GiveawayState.open || state == GiveawayState.calledOff) {
    return keys == 1 ? 'A $thing to give away' : '$keys keys to give away';
  }
  return switch (winners.length) {
    0 => 'Nobody got it',
    1 => 'A $thing was given away',
    final count => '$count keys were given away',
  };
}

String enteredText(int count) => switch (count) {
  0 => 'Nobody is in yet',
  1 => '1 person is in',
  _ => '$count people are in',
};

/// When one ends or ended, as in "tonight at 22:00" or "on 3 January at 22:00".
String untilText(BuildContext context, DateTime end, {bool isOver = false}) {
  final clock = TimeOfDay.fromDateTime(end).format(context);
  final day = dayText(end);
  return '${day == 'today' && end.hour >= 18 && !isOver ? 'tonight' : day} '
      'at $clock';
}

/// Who gives it away, and until when. [name] is null for the person themselves.
String giverText(BuildContext context, Giveaway giveaway, String? name) {
  final it = giveaway.keys == 1 ? 'it' : 'them';
  final who = name ?? 'You';
  if (giveaway.state == GiveawayState.calledOff) {
    return '$who wanted to give $it away';
  }
  final isOver = !giveaway.isOpen;
  final gives = isOver
      ? 'gave'
      : name == null
      ? 'give'
      : 'gives';
  return '$who $gives $it away, until '
      '${untilText(context, giveaway.endsAt, isOver: isOver)}';
}

/// "The key is" or "2 keys are".
String keysAre(int count) => count == 1 ? 'The key is' : 'The $count keys are';

/// A key without all but its end, so that two can be told apart. The signs between its parts
/// stay, and a short one is covered as a whole.
String coveredKey(String key) {
  final shown = key.length < 10 ? key.length : key.length - 3;
  return key.substring(0, shown).replaceAll(RegExp('[^- ]'), '•') +
      key.substring(shown);
}
