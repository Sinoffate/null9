import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'tournament_words.dart';

const tournamentIcon = Icons.emoji_events_outlined;

/// What this person may do in a tournament. The server checks all of it again.
class TournamentRights {
  TournamentRights(Session session, this.of)
    : _ownId = session.account.id,
      _channel = session.loadedChannel(of.channelId),
      _isTimedOut = session.server?.timedOutUntil != null;

  final Tournament of;
  final String _ownId;
  final Channel? _channel;
  final bool _isTimedOut;

  /// Whoever made it runs it, and so do those who may remove messages in its channel.
  bool get runsIt =>
      of.madeBy == _ownId || (_channel?.may('manage_messages') ?? false);

  bool get _mayWrite =>
      !_isTimedOut && (_channel?.may('send_messages') ?? false);

  bool get mayChange => runsIt && _mayWrite;

  /// Whether they can enter or correct the result of [match] now.
  bool mayEnter(TournamentMatch match) =>
      _mayWrite &&
      match.isKnown &&
      blockedBy(match) == null &&
      (runsIt ||
          of.playersReport && match.result == null && of.plays(_ownId, match));

  /// The match after [match] that has a result already, which would no longer be right.
  TournamentMatch? blockedBy(TournamentMatch match) =>
      switch (of.after(match)) {
        final after? when after.result != null => after,
        _ => null,
      };
}

extension TournamentSession on Session {
  TournamentWords wordsFor(Tournament tournament) => TournamentWords(
    tournament,
    ownId: account.id,
    nameOf: (id) => nameOf(id),
  );

  /// Who enters and corrects results, such as "Mako". Null for someone who left.
  String? runnerOf(Tournament tournament) => tournament.madeBy == account.id
      ? 'You'
      : memberOf(tournament.madeBy)?.displayName;

  /// The text channels of the server on screen where this person may start a tournament.
  List<Channel> get channelsForTournaments =>
      !showsTournaments || server!.timedOutUntil != null
      ? const []
      : [
          for (final channel in server!.channels)
            if (channel.kind == ChannelKind.text &&
                channel.may('view_channel') &&
                channel.may('send_messages'))
              channel,
        ];
}

/// The picture of a person, or a sign for a team and for someone who left.
class EntrantPicture extends StatelessWidget {
  const EntrantPicture(
    this.entrant, {
    super.key,
    required this.name,
    this.size = 22,
  });

  final Entrant entrant;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (entrant case Entrant(name: null, userIds: [final id])) {
      return PersonPicture(id: id, name: name, size: size);
    }
    // A guest. A team keeps its sign, also when everyone in it left.
    if (entrant case Entrant(name: final name?, userIds: [])) {
      return Avatar(id: name, name: name, size: size);
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: palette.line,
        borderRadius: Avatar.cornersOf(context, size),
      ),
      child: Icon(
        entrant.name == null ? Icons.person_off_outlined : Icons.group_outlined,
        size: size * 0.7,
        color: palette.text,
      ),
    );
  }
}

/// One of a few things to choose from, as buttons beside each other.
class Choices<T> extends StatelessWidget {
  const Choices({
    super.key,
    required this.all,
    required this.chosen,
    required this.onChosen,
    this.label,
  });

  final Map<T, String> all;
  final T chosen;
  final ValueChanged<T> onChosen;

  /// What is chosen, above the buttons.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          if (label case final label?)
            Text(label, style: const TextStyle(fontSize: 15)),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final MapEntry(key: value, value: text) in all.entries)
                Semantics(
                  selected: value == chosen,
                  inMutuallyExclusiveGroup: true,
                  child: OutlinedButton.icon(
                    style: value == chosen
                        ? OutlinedButton.styleFrom(
                            side: BorderSide(color: palette.warning, width: 2),
                            backgroundColor: palette.panel,
                          )
                        : null,
                    onPressed: () => onChosen(value),
                    icon: value == chosen
                        ? const Icon(Icons.check, size: 18)
                        : null,
                    label: Text(text),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
