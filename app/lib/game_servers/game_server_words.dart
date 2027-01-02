import 'package:material_ui/material_ui.dart';

import '../free_times/free_words.dart' show clockText;
import 'game_server.dart';
import 'game_servers.dart';

const gameServersIcon = Icons.dns_outlined;

/// Without an answer for this long, nothing old counts as true any more. The server takes
/// the same time.
const newsLast = Duration(minutes: 2);

/// How a game server that was restarted gets time to come back.
const _comesBackWithin = Duration(minutes: 5);

/// After this, a stop has nothing to do with the restart any more.
const _restartCounts = Duration(hours: 1);

/// How long a request for a restart may take to begin.
const _beginsWithin = Duration(minutes: 1);

enum GameServerLook { good, restarting, unsure, bad, off }

/// What to say about one game server.
@immutable
class GameServerSays {
  const GameServerSays(
    this.look,
    this.text, {
    this.detail,
    this.canJoin = false,
    this.canRestart = false,
  });

  final GameServerLook look;
  final String text;
  final String? detail;
  final bool canJoin;
  final bool canRestart;
}

/// Whether the numbers of [panel] are too old to be true at [now].
bool isOldNews(GameServerPanel panel, DateTime now) => switch (panel.askedAt) {
  final at? => now.difference(at) > newsLast,
  null => false,
};

GameServerSays gameServerSays(
  BuildContext context,
  GameServers all,
  String serverId,
  GameServer one,
) {
  final now = all.clockOf(serverId);
  final panel = all.of(serverId);
  final restart = one.lastRestart;
  final asked = all.askedFor(serverId, one);
  final isLate = asked != null && now.difference(asked) > _beginsWithin;
  final who = switch (restart) {
    GameRestart(:final at, :final byName)
        when now.difference(at) < _restartCounts =>
      '${byName ?? 'Someone'} restarted it at ${clockText(context, at)}',
    _ => null,
  };
  // Nothing came of it, and the last one that did was another.
  final note = isLate
      ? 'The restart did not begin. The program for it may be off'
      : who;

  final container = one.container;
  if (asked != null && !isLate ||
      container == GameContainer.restarting && !isLate) {
    return GameServerSays(
      GameServerLook.restarting,
      'Restarting',
      detail: asked == null
          ? who
          : 'You restarted it at ${clockText(context, asked)}',
    );
  }
  if (container == GameContainer.stopped) {
    final isOver = switch (restart) {
      GameRestart(:final at, :final hasWorked) =>
        now.difference(at) < _restartCounts &&
            (hasWorked == false || now.difference(at) > _comesBackWithin),
      null => false,
    };
    return isOver
        ? GameServerSays(
            GameServerLook.bad,
            'It did not start again',
            detail: '$who. Whoever runs this server has to look at the machine',
          )
        : GameServerSays(GameServerLook.off, 'Stopped', detail: who);
  }
  if (container == GameContainer.missing) {
    return const GameServerSays(
      GameServerLook.off,
      'Not found',
      detail: 'Whoever runs this server can look at the machine',
    );
  }
  final isOld =
      one.health == GameServerHealth.unknown ||
      panel != null && isOldNews(panel, now);
  if (isOld) {
    return GameServerSays(
      GameServerLook.unsure,
      'Not known',
      detail: switch (one.lastAnswerAt) {
        final at? => 'Last seen running at ${clockText(context, at)}',
        null => null,
      },
    );
  }
  // Null where the program went silent, or the host does not let the app do it.
  final canRestart = container == GameContainer.running;
  if (one.health == GameServerHealth.down) {
    return canRestart
        ? GameServerSays(
            GameServerLook.unsure,
            'It runs, but does not answer',
            detail: note,
            canRestart: true,
          )
        : GameServerSays(GameServerLook.unsure, switch (one.lastAnswerAt) {
            final at? => 'No answer since ${clockText(context, at)}',
            null => 'No answer',
          }, detail: 'It may be off, or still loading');
  }
  final most = one.mostPlayers;
  return GameServerSays(
    GameServerLook.good,
    switch (one.players) {
      null => 'It runs',
      0 => 'Nobody is playing',
      1 when most == null => '1 is playing',
      final count when most == null => '$count are playing',
      1 => '1 of $most is playing',
      final count => '$count of $most are playing',
    },
    detail:
        note ??
        (one.players == null ? "Null9 can't see how many are playing" : null),
    canJoin: true,
    canRestart: canRestart,
  );
}

/// [text] from a game server, which can hold anything, on one line.
String oneLine(String text) => text
    .replaceAll(
      // Also what would turn the direction of the words after it.
      RegExp(
        r'[\s\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2060-\u206f\ufeff]+',
      ),
      ' ',
    )
    .trim();

/// Such as "5 play", or null if nobody does.
String? playingText(Iterable<GameServer> all) {
  final count = all
      .where((one) => one.health == GameServerHealth.up)
      .fold(0, (sum, one) => sum + (one.players ?? 0));
  return switch (count) {
    0 => null,
    1 => '1 plays',
    _ => '$count play',
  };
}

/// Such as "Asked 12 seconds ago".
String askedText(DateTime at, DateTime now) {
  final seconds = now.difference(at).inSeconds;
  return switch (seconds) {
    <= 1 => 'Asked just now',
    < 120 => 'Asked $seconds seconds ago',
    _ => 'Asked ${seconds ~/ 60} minutes ago',
  };
}
