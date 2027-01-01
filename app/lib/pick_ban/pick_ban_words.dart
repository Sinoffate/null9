import 'order.dart';
import 'pick_ban.dart';

/// Such as "0:18".
String shortTime(int seconds) =>
    '${seconds ~/ 60}:${'${seconds % 60}'.padLeft(2, '0')}';

String teamName(int team) => 'Team ${team + 1}';

/// What a pick and ban says to one person.
class PickBanWords {
  PickBanWords(this.game, {required this.me, required this.nameOf});

  final PickBan game;

  /// Their id.
  final String me;
  final String Function(String id) nameOf;

  late final int? _myTeam = game.teamOf(me);
  PickBanStep? get _step => game.step;

  bool get isStarting => game.end == null && game.startsIn > 0;

  /// Whether whoever decides for the team whose turn it is has left the call.
  bool get isGone =>
      _step != null && !isStarting && game.teamNow!.freeIn != null;

  bool get isMyTurn =>
      _step != null && !isStarting && !isGone && game.teamNow!.decides == me;

  bool get isMyTeamsTurn => _step != null && _step!.team == _myTeam;

  /// Whether this person can decide from now on, for someone who is gone.
  bool get mayTakeOver => isGone && isMyTeamsTurn && _isFree;

  /// In the row of signs, before the time.
  String get sign => switch (_step) {
    null => title,
    _ when isStarting => title,
    _ when isMyTurn => 'Your turn',
    final step => '${teamName(step.team)} ${step.kind.does}',
  };

  String get title => switch ((game.end, _step)) {
    (PickBanEnd.stopped, _) => switch (game.endedBy) {
      final by? when by == me => 'You ended pick and ban',
      final by? => '${nameOf(by)} ended pick and ban',
      null => 'Pick and ban ended',
    },
    (_, null) =>
      game.maps.length == 1 ? 'This is your map' : 'These are your maps',
    (_, final step?) when isStarting => '${teamName(step.team)} begins',
    (_, final step?) when isMyTurn => 'Your turn. ${step.kind.title} a map',
    _ when isGone => '${nameOf(game.teamNow!.decides)} is gone',
    (_, final step?) => '${teamName(step.team)} ${step.kind.does} a map',
  };

  /// What stands under the title. Null if there is nothing to add.
  String? get detail {
    final step = _step;
    if (step == null) return null;
    if (isStarting) {
      final seconds = game.startsIn;
      return 'The first ${step.kind.name} starts in $seconds '
          '${seconds == 1 ? 'second' : 'seconds'}.';
    }
    if (isGone) {
      final team = teamName(step.team);
      final wait = game.waits ?? game.teamNow!.freeIn!;
      return _isFree
          ? 'Someone from $team can decide now.'
          : 'It waits for another ${shortTime(wait)}. Then someone from $team '
                'can decide, with the full time.';
    }
    if (_myTeam == null) return 'You can watch, but not choose.';
    if (isMyTurn) return null;
    if (isMyTeamsTurn) {
      final looks = game.looksAt;
      return '${nameOf(game.teamNow!.decides)} decides for your team'
          '${looks == null ? '' : ', and looks at ${game.names[looks]}'}.';
    }
    final next = game.steps.elementAtOrNull(game.current! + 1);
    return next?.team == _myTeam ? 'Your team ${next!.kind.does} next.' : null;
  }

  bool get _isFree => game.teamNow?.freeIn == 0;

  /// For a screen reader, at the start of this person's turn.
  String get spokenTurn => '$title, ${game.secondsLeft} seconds';

  /// Such as "Team 1 banned Viaduct". Null before the first choice.
  String? get lastChoice => switch (game.lastDone) {
    final step? =>
      '${teamName(step.team)} ${step.kind.did} ${game.names[step.name!]}',
    null => null,
  };

  /// That the last choice was nobody's. Null if somebody made it.
  String? get byChance => switch (game.lastDone) {
    PickBanStep(:final kind, :final name?, by: null) =>
      'Time was up. The server ${kind.did} ${game.names[name]} by chance.',
    _ => null,
  };

  /// What became of a name. Null while it is free.
  String? under(int name) {
    final map = game.maps.indexWhere((map) => map.name == name);
    final step = game.steps.where((step) => step.name == name).firstOrNull;
    if (step == null) return map < 0 ? null : 'Map ${map + 1}, the last one';
    final who = step.by == null
        ? 'by chance for ${teamName(step.team)}'
        : 'by ${teamName(step.team)}';
    return step.kind == StepKind.ban
        ? 'Banned $who'
        : 'Map ${map + 1}, picked $who';
  }

  /// How a map of the result came about, such as "Team 1 picked it".
  String howChosen(int? team) =>
      team == null ? 'The last one' : '${teamName(team)} picked it';

  /// The result, for a message in a channel.
  String get message => [
    'Pick and ban',
    for (final (at, map) in game.maps.indexed)
      '${at + 1}. ${game.names[map.name]} '
          '(${map.team == null ? 'the last one' : howChosen(map.team)})',
  ].join('\n');
}
