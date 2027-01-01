import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart';
import '../screens/menu_parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'bracket_view.dart';
import 'match_window.dart';
import 'models.dart';
import 'plan_window.dart';
import 'table_view.dart';
import 'tournament_parts.dart';
import 'tournament_words.dart';
import 'tournaments.dart';

/// The tournaments of the server on screen, or the one that is open.
class TournamentsTab extends StatelessWidget {
  const TournamentsTab({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([session, session.tournaments]),
    builder: (context, _) {
      final serverId = session.serverId;
      if (serverId == null || !session.showsTournaments) {
        return const SizedBox.shrink();
      }
      if (session.tournaments.openOn(serverId) case final id?) {
        return _Shown(
          key: ValueKey(id),
          in_: session.tournaments.whole,
          id: id,
          builder: (_) => _TournamentPage(session, serverId, id),
        );
      }
      return _Shown(
        key: ValueKey(serverId),
        in_: session.tournaments.lists,
        id: serverId,
        builder: (_) => _ListPage(session, serverId),
      );
    },
  );
}

/// Keeps an answer of the server up to date while it is on screen.
class _Shown extends StatefulWidget {
  const _Shown({
    super.key,
    required this.in_,
    required this.id,
    required this.builder,
  });

  final KeptFresh in_;
  final String id;
  final WidgetBuilder builder;

  @override
  State<_Shown> createState() => _ShownState();
}

class _ShownState extends State<_Shown> {
  @override
  void initState() {
    super.initState();
    widget.in_.show(widget.id);
  }

  @override
  void dispose() {
    widget.in_.hide(widget.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// While something loads, or says why it did not.
Widget _waiting(
  BuildContext context,
  KeptFresh in_,
  String id, {
  required String failed,
}) => Align(
  alignment: Alignment.topLeft,
  child: Padding(
    padding: context.palette.page(top: 12),
    child: in_.problemOf(id) == null
        ? const Text('Loading…')
        : ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Note(
              text: failed,
              action: OutlinedButton(
                onPressed: () => in_.retry(id),
                child: const Text('Try again'),
              ),
            ),
          ),
  ),
);

class _ListPage extends StatelessWidget {
  const _ListPage(this.session, this.serverId);

  final Session session;
  final String serverId;

  @override
  Widget build(BuildContext context) {
    final lists = session.tournaments.lists;
    final all = lists[serverId];
    if (all == null) {
      return _waiting(
        context,
        lists,
        serverId,
        failed: 'The tournaments could not be loaded.',
      );
    }
    if (all.isEmpty) return _nothing(context);
    final running = [...all.where((one) => !one.isOver)];
    final finished = [...all.where((one) => one.isOver)];
    return ListView(
      padding: context.palette.page(top: 12),
      children: [
        for (final (title, entries) in [
          ('Running', running),
          ('Finished', finished),
        ])
          if (entries.isNotEmpty) ...[
            Semantics(
              header: true,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Muted(title, size: 15),
              ),
            ),
            for (final entry in entries)
              Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _Entry(session, serverId, entry),
                  ),
                ),
              ),
            const SizedBox(height: 8),
          ],
      ],
    );
  }

  Widget _nothing(BuildContext context) {
    final palette = context.palette;
    final mayPlan = session.channelsForTournaments.isNotEmpty;
    return SingleChildScrollView(
      padding: palette.page(top: 40),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 430),
          child: Column(
            spacing: 12,
            children: [
              const Icon(tournamentIcon, size: 34),
              Text('No tournaments yet', style: palette.heading(18)),
              Text(
                mayPlan
                    ? 'Who is best? Find out with $fewestEntrants to '
                          '$mostEntrants people or teams.'
                    : 'When someone starts a tournament, it shows here.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, color: palette.muted),
              ),
              if (mayPlan)
                FilledButton.icon(
                  onPressed: () => unawaited(planTournament(context, session)),
                  icon: const Icon(Icons.add),
                  label: const Text('Plan a tournament'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry(this.session, this.serverId, this.entry);

  final Session session;
  final String serverId;
  final TournamentSummary entry;

  String _name(Entrant entrant) => entrantName(
    entrant,
    (id) => id == session.account.id ? 'You' : session.nameOf(id),
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final channel = session.loadedChannel(entry.channelId)?.name;
    final how = entry.kind == TournamentKind.loserIsOut
        ? '${entry.entrants} play, the loser is out'
        : '${entry.entrants} play each other';
    final (now, isOwn) = switch (entry) {
      TournamentSummary(isOver: true, winners: [final winner]) => (
        '${_name(winner)} won',
        false,
      ),
      TournamentSummary(isOver: true, :final winners) => (
        '${inOneLine([...winners.map(_name)])} share the first place',
        false,
      ),
      TournamentSummary(:final ownOpponent?) => (
        'You play ${_name(ownOpponent)} now',
        true,
      ),
      _ => ('${entry.played} of ${entry.matches} matches played', false),
    };
    void show() => session.tournaments.open(serverId, entry.id);
    final button = Text('Show', semanticsLabel: 'Show ${entry.title}');
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: palette.corners,
      ),
      child: Row(
        spacing: 16,
        children: [
          Icon(tournamentIcon, color: palette.muted),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                Semantics(
                  header: true,
                  child: Text(entry.title, style: palette.heading(17)),
                ),
                Muted([if (channel != null) '#$channel', how].join('  ')),
                Text(
                  now,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: isOwn || entry.isOver ? FontWeight.bold : null,
                    color: isOwn ? palette.warning : palette.text,
                  ),
                ),
              ],
            ),
          ),
          if (isOwn)
            FilledButton(onPressed: show, child: button)
          else
            OutlinedButton(onPressed: show, child: button),
        ],
      ),
    );
  }
}

class _TournamentPage extends StatelessWidget {
  const _TournamentPage(this.session, this.serverId, this.id);

  final Session session;
  final String serverId;
  final String id;

  /// Below this, a bracket shows one round at a time.
  static const _narrow = 700.0;

  void _back() => session.tournaments.close(serverId);

  @override
  Widget build(BuildContext context) {
    final whole = session.tournaments.whole;
    final tournament = whole[id];
    final Widget body;
    if (tournament != null) {
      body = LayoutBuilder(
        builder: (context, room) =>
            _body(context, tournament, room: room.biggest),
      );
    } else if (whole.isGone(id)) {
      body = Padding(
        padding: context.palette.page(top: 12),
        child: const Text(
          'This tournament is gone.',
          style: TextStyle(fontSize: 16),
        ),
      );
    } else {
      body = _waiting(
        context,
        whole,
        id,
        failed: 'The tournament could not be loaded.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(context, tournament),
        Expanded(child: body),
      ],
    );
  }

  Widget _heading(BuildContext context, Tournament? tournament) {
    final palette = context.palette;
    final words = tournament == null ? null : session.wordsFor(tournament);
    final channel = session.loadedChannel(tournament?.channelId ?? '')?.name;
    final runner = switch (tournament == null
        ? null
        : session.runnerOf(tournament)) {
      'You' => 'You run it',
      final name? => '$name runs it',
      null => null,
    };
    return Padding(
      padding: EdgeInsets.fromLTRB(palette.inset - 8, 8, palette.inset - 8, 8),
      child: Row(
        spacing: 8,
        children: [
          IconButton(
            tooltip: 'Back to all tournaments',
            icon: const Icon(Icons.arrow_back),
            onPressed: _back,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    tournament?.title ?? 'Tournament',
                    style: palette.heading(19),
                  ),
                ),
                if (words != null)
                  Muted(
                    [
                      if (channel != null) '#$channel ',
                      '${words.howMany}.',
                      '${words.how}.',
                      if (runner != null) '$runner.',
                    ].join(' '),
                  ),
              ],
            ),
          ),
          if (tournament != null) _more(context, tournament),
        ],
      ),
    );
  }

  Widget _more(BuildContext context, Tournament tournament) {
    final rights = TournamentRights(session, tournament);
    final isIn = tournament.hasPlayer(session.account.id);
    if (!isIn && !rights.runsIt) return const SizedBox.shrink();
    return MenuAnchor(
      menuChildren: menuGroups([
        [
          if (rights.mayChange)
            MenuRow(
              icon: tournament.playersReport
                  ? Icons.check_box_outlined
                  : Icons.check_box_outline_blank,
              text: 'Players can enter results',
              onPressed: () => unawaited(_letPlayers(context, tournament)),
            ),
          if (isIn)
            MenuRow(
              icon: Icons.person_remove_outlined,
              text: 'Take me out…',
              onPressed: () => unawaited(_leave(context)),
            ),
        ],
        [
          if (rights.runsIt)
            MenuRow(
              icon: Icons.delete_outline,
              text: 'Delete the tournament…',
              isHarmful: true,
              onPressed: () => unawaited(_delete(context, tournament)),
            ),
        ],
      ]),
      builder: (context, menu, _) => IconButton(
        tooltip: 'More',
        icon: const Icon(Icons.more_horiz),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }

  Future<void> _letPlayers(BuildContext context, Tournament tournament) =>
      attempt(
        context,
        session,
        () => session.tournaments.change(
          (api) => api.letPlayersReport(id, on: !tournament.playersReport),
        ),
      );

  Future<void> _leave(BuildContext context) => askFirst(
    context,
    session,
    title: 'Take yourself out?',
    text:
        'Your matches and results stay, without your name. You can\'t come '
        'back into this tournament.',
    action: 'Take me out',
    onAction: () async {
      await session.api.tournaments.leave(id);
      session.tournaments.changed(serverId, id);
    },
  );

  Future<void> _delete(BuildContext context, Tournament tournament) async {
    final isDone = await askFirst(
      context,
      session,
      title: 'Delete ${tournament.title}?',
      text: 'Everyone loses its matches and results. This can\'t be undone.',
      action: 'Delete',
      onAction: () => session.api.tournaments.delete(id),
    );
    if (!isDone) return;
    session.tournaments.changed(serverId, id);
    _back();
  }

  Widget _body(
    BuildContext context,
    Tournament tournament, {
    required Size room,
  }) {
    final isNarrow = room.width < _narrow;
    final words = session.wordsFor(tournament);
    void open(TournamentMatch match) =>
        unawaited(showMatch(context, session, id, match.number));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: context.palette.inset),
          // With large text it must leave room for the tournament.
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: room.height * 0.4),
            child: SingleChildScrollView(
              child: _Now(
                words: words,
                rights: TournamentRights(session, tournament),
                isNarrow: isNarrow,
                onOpen: open,
              ),
            ),
          ),
        ),
        Expanded(
          child: tournament.isBracket
              ? isNarrow
                    ? RoundsView(words: words, onOpen: open)
                    : BracketView(words: words, onOpen: open)
              : TableView(words: words, onOpen: open, isNarrow: isNarrow),
        ),
      ],
    );
  }
}

/// What the person can do now, or what happens next.
class _Now extends StatelessWidget {
  const _Now({
    required this.words,
    required this.rights,
    required this.isNarrow,
    required this.onOpen,
  });

  final TournamentWords words;
  final TournamentRights rights;
  final bool isNarrow;
  final void Function(TournamentMatch match) onOpen;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final match =
        words.ownNext ?? (rights.runsIt ? words.of.next.firstOrNull : null);
    final button = match == null || !rights.mayEnter(match)
        ? null
        : FilledButton.icon(
            onPressed: () => onOpen(match),
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: const Text('Enter the result'),
          );
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Row(
            spacing: 14,
            children: [
              const Icon(tournamentIcon),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        words.now,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (words.then case final then?) Muted(then, size: 15),
                    ],
                  ),
                ),
              ),
              if (!isNarrow) ?button,
            ],
          ),
          if (isNarrow) ?button,
        ],
      ),
    );
  }
}
