import 'bingo.dart';
import 'bingo_play.dart';

/// What a round of bingo says to one person.
class BingoWords {
  BingoWords(this.play, this.nameOf) : game = play.game;

  final BingoPlay play;
  final Bingo game;
  final String Function(String id) nameOf;

  String get dealt => game.judge == play.me
      ? 'You dealt the cards'
      : '${nameOf(game.judge)} dealt the cards';

  String get playing => _people(game.playing, 'plays', 'play');

  /// Such as "Bad horror films, 4 by 4. 18 things to look out for."
  String get about {
    final size = '${game.size} by ${game.size}';
    return '${game.title.isEmpty ? size : '${game.title}, $size'}. '
        '${game.count} things to look out for.';
  }

  /// The one whose line waits to be judged first. Null without one.
  String? get caller => game.called.firstOrNull?.by;

  bool get isJudge => game.judge == play.me;

  /// That someone called. Null while no line waits.
  String? get calling => switch (caller) {
    null => null,
    final caller when caller == play.me => 'You have bingo',
    final caller => '${nameOf(caller)} has bingo',
  };

  /// What [BingoPlay.news] says in a few words.
  String? get news => switch (play.news) {
    null => null,
    Won(:final person) when person == play.me => 'You win',
    Won(:final person) => '${nameOf(person)} wins',
    NotYet() => 'Not yet',
    StreamEnded() => 'The stream has ended',
  };

  String get end => switch (game.endedBy) {
    final by? when by == play.me => 'You ended bingo',
    final by? => '${nameOf(by)} ended bingo',
    null => 'Bingo is over',
  };

  /// What a screen reader is told when it is new.
  List<String> get headlines =>
      game.end != null ? [end] : [?_spokenNews, ?calling];

  /// With the name, so that a second line that does not count is news too.
  String? get _spokenNews => switch (play.news) {
    NotYet(:final person) =>
      'Not yet for ${person == play.me ? 'you' : nameOf(person)}',
    _ => news,
  };

  /// Who called after the one that is judged now.
  String? get next => switch (game.called.skip(1).toList()) {
    [] => null,
    [final one] => '${_called(one.by)} called too. That line comes next.',
    final more =>
      '${more.map((one) => _called(one.by)).join(', ')} called too. '
          'Those lines come next.',
  };

  String _called(String id) => id == play.me ? 'You' : nameOf(id);

  /// How close this person was when someone else won. Null if that says nothing.
  String? get near {
    final missing = game.card?.missing(play.marked);
    return switch (missing) {
      null => null,
      0 => 'You have a full line too.',
      1 => 'You were one field away.',
      final fields => 'You were $fields fields away.',
    };
  }

  String notYet(String person) {
    final who = isJudge ? 'You say' : '${nameOf(game.judge)} says';
    return person == play.me
        ? '$who that your line does not count. Your card stays as it is.'
        : '$who that the line of ${nameOf(person)} does not count. '
              'Bingo goes on.';
  }

  String streamEnded(String channel) =>
      'The stream has ended. Its viewers no longer play. '
      '${_people(game.playing, 'in $channel still does', 'in $channel still do')}.';

  String _people(int count, String one, String many) =>
      count == 1 ? '1 person $one' : '$count people $many';
}

/// Such as "2 marked it", and "Nobody marked it" without anyone.
String markedIt(int marks) =>
    marks == 0 ? 'Nobody marked it' : '$marks marked it';
