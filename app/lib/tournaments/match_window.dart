import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'tournament_parts.dart';
import 'tournament_words.dart';

/// Shows a match, and lets those who may enter or correct its result.
Future<void> showMatch(
  BuildContext context,
  Session session,
  String tournamentId,
  int number,
) => showDialog<void>(
  context: context,
  builder: (_) => _MatchWindow(session, tournamentId, number),
);

class _MatchWindow extends StatefulWidget {
  const _MatchWindow(this.session, this.tournamentId, this.number);

  final Session session;
  final String tournamentId;
  final int number;

  @override
  State<_MatchWindow> createState() => _MatchWindowState();
}

class _MatchWindowState extends State<_MatchWindow> {
  final _scores = (TextEditingController(), TextEditingController());

  Session get _session => widget.session;

  /// The person can look at another server while a result is on its way.
  late final String _serverId;

  /// Stays while the window closes, also if the tournament is gone.
  late Tournament _of;

  /// Who won, or null in it for a draw. Null as long as nothing is chosen.
  (int?,)? _winner;

  /// Someone else changed the match while this was open.
  bool _hasChanged = false;
  bool _isBusy = false;
  String? _problem;

  TournamentMatch get _match => _of.matches[widget.number];

  @override
  void initState() {
    super.initState();
    _serverId = _session.serverId!;
    _of = _session.tournaments.whole[widget.tournamentId]!;
    _session.tournaments.whole.show(widget.tournamentId);
    _session.tournaments.addListener(_onNews);
    _fill();
  }

  @override
  void dispose() {
    _session.tournaments
      ..removeListener(_onNews)
      ..whole.hide(widget.tournamentId);
    _scores.$1.dispose();
    _scores.$2.dispose();
    super.dispose();
  }

  void _fill() {
    final result = _match.result;
    _winner = result == null ? null : (result.winner,);
    _scores.$1.text = '${result?.scores?.$1 ?? ''}';
    _scores.$2.text = '${result?.scores?.$2 ?? ''}';
  }

  void _onNews() {
    final now = _session.tournaments.whole[widget.tournamentId];
    if (now == null) {
      if (_session.tournaments.whole.isGone(widget.tournamentId)) _close();
      return;
    }
    if (now == _of) return;
    final before = _match;
    setState(() => _of = now);
    // This window's own change closes it.
    if (_isBusy || _match.version == before.version) return;
    setState(_showChange);
  }

  void _showChange() {
    _hasChanged = true;
    _problem = null;
    _fill();
  }

  void _close() {
    // Another window can be on top of this one.
    if (ModalRoute.of(context) case final route? when route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  /// Both scores, or null as long as one is missing.
  (int, int)? get _typed {
    final first = int.tryParse(_scores.$1.text);
    final second = int.tryParse(_scores.$2.text);
    return first == null || second == null ? null : (first, second);
  }

  /// Chooses the one with the higher score. The person can still say otherwise, because in
  /// some games the lower one wins.
  void _onScore() => setState(() {
    _problem = null;
    final typed = _typed;
    if (typed == null) return;
    final (first, second) = typed;
    if (first != second) {
      _winner = ((first > second ? _match.sides.$1 : _match.sides.$2).entrant,);
    } else if (!_of.isBracket) {
      _winner = (null,);
    }
  });

  Future<void> _save(MatchResult? result) async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final tournaments = _session.tournaments;
    final match = _match;
    try {
      await tournaments.change(
        (api) => api.setResult(widget.tournamentId, match, result),
      );
      if (mounted) _close();
      return;
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        // The news about it can be faster than the refusal.
        if (_match.version != match.version) {
          _showChange();
        } else {
          _problem = error.message;
        }
      });
      // Someone was faster. What they entered shows as soon as it is here.
      if (error.problem == ApiProblem.conflict) {
        tournaments.changed(_serverId, widget.tournamentId);
      }
    }
  }

  void _enter() {
    final winner = _winner!;
    final hasScore = _scores.$1.text.isNotEmpty || _scores.$2.text.isNotEmpty;
    final typed = _typed;
    if (hasScore && typed == null) {
      return setState(() => _problem = 'Type both scores, or none.');
    }
    if (typed != null && (typed.$1 > mostScore || typed.$2 > mostScore)) {
      return setState(() => _problem = 'A score goes up to 1,000,000.');
    }
    unawaited(_save(MatchResult(winner: winner.$1, scores: typed)));
  }

  /// Who may put a wrong result right.
  String get _runner => _session.runnerOf(_of) ?? 'a moderator';

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final words = _session.wordsFor(_of);
      final rights = TournamentRights(_session, _of);
      final mayEnter = rights.mayEnter(_match);
      final isCorrecting = _match.result != null;
      final pair = words.pair(_match);
      return AlertDialog(
        title: Text(mayEnter && isCorrecting ? 'Correct: $pair' : pair),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              if (_of.isBracket) Muted(words.match(_match)),
              if (_hasChanged) _news(words, mayCorrect: mayEnter),
              if (mayEnter)
                ..._form(words, rights)
              else
                ..._facts(words, rights),
              if (_problem case final problem?) Problem(problem),
            ],
          ),
        ),
        actions: mayEnter
            ? [
                if (isCorrecting)
                  TextButton(
                    onPressed: _isBusy ? null : () => unawaited(_save(null)),
                    child: const Text('Take the result back'),
                  ),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: _isBusy || _winner == null ? null : _enter,
                  child: Text(isCorrecting ? 'Save' : 'Enter it'),
                ),
              ]
            : [
                FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Close'),
                ),
              ],
      );
    },
  );

  Widget _news(TournamentWords words, {required bool mayCorrect}) => Note(
    text: _match.result == null
        ? 'This match has just changed.'
        : 'Someone has just entered a result: ${words.result(_match)}. '
              '${mayCorrect ? 'You can correct it.' : 'If that is wrong, ask $_runner to correct it.'}',
  );

  /// For those who can only look at it.
  List<Widget> _facts(TournamentWords words, TournamentRights rights) => [
    for (final side in _match.bothSides)
      if (side.entrant case final entrant?)
        _About(entrant: _of.entrants[entrant], words: words, at: entrant),
    if (_match.result != null) ...[
      if (!_hasChanged)
        Text(words.result(_match), style: const TextStyle(fontSize: 16)),
      if (rights.blockedBy(_match) case final after? when rights.runsIt)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Icon(Icons.lock_outline, size: 18, color: context.palette.muted),
            Expanded(
              child: Muted(
                "It can't be changed any more, because ${words.pair(after)} has "
                'a result. Take that one back first.',
              ),
            ),
          ],
        ),
    ] else
      Muted(
        !_match.isKnown
            ? 'It is not known yet who plays.'
            : rights.runsIt
            ? "You can't write in this channel now, so you can't enter the result."
            : 'Not played yet. ${_session.runnerOf(_of) ?? 'A moderator'} '
                  'enters the result.',
      ),
  ];

  String _whatFollows(TournamentWords words, TournamentRights rights) {
    final after = _of.after(_match);
    if (_match.result?.winner case final winner? when after != null) {
      final other = after.bothSides.firstWhere(
        (side) => side.winnerOf != _match.number,
      );
      final loser = _match.bothSides
          .map((side) => side.entrant!)
          .firstWhere((entrant) => entrant != winner);
      final loserName = words.name(loser);
      return switch (other.entrant) {
        final other? =>
          'If $loserName won, $loserName meets ${words.name(other)} instead '
              'of ${words.name(winner)}.',
        null =>
          'If $loserName won, $loserName goes on instead of '
              '${words.name(winner)}.',
      };
    }
    if (_match.result != null) return 'Everyone sees the change at once.';
    final who = rights.runsIt ? 'You' : _session.runnerOf(_of) ?? 'A moderator';
    return after == null
        ? 'Everyone sees it at once. $who can correct it.'
        : 'Everyone sees it at once. $who can correct it until the next match '
              'has a result.';
  }

  List<Widget> _form(TournamentWords words, TournamentRights rights) => [
    const Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      spacing: 12,
      children: [
        Text('Who won?', style: TextStyle(fontSize: 15)),
        Flexible(child: Muted('Score, if you like')),
      ],
    ),
    for (final (at, side) in _match.bothSides.indexed)
      // As high as each other.
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            Expanded(
              child: _Side(
                name: words.nameOrYou(side.entrant!),
                picture: EntrantPicture(
                  _of.entrants[side.entrant!],
                  name: words.name(side.entrant!),
                  size: 30,
                ),
                isWinner: _winner == (side.entrant,),
                onTap: () => setState(() => _winner = (side.entrant,)),
              ),
            ),
            SizedBox(
              width: 92,
              child: Semantics(
                label: 'Score of ${words.name(side.entrant!)}',
                child: TextField(
                  controller: at == 0 ? _scores.$1 : _scores.$2,
                  textAlign: TextAlign.center,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(7),
                  ],
                  onChanged: (_) => _onScore(),
                  onSubmitted: (_) {
                    if (!_isBusy && _winner != null) _enter();
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    if (!_of.isBracket)
      _Side(
        name: 'A draw',
        picture: const SizedBox.square(
          dimension: 30,
          child: Icon(Icons.drag_handle),
        ),
        isWinner: _winner == (null,),
        sign: 'Chosen',
        onTap: () => setState(() => _winner = (null,)),
      ),
    Muted(_whatFollows(words, rights)),
  ];
}

/// One thing that can come out of a match.
class _Side extends StatelessWidget {
  const _Side({
    required this.name,
    required this.picture,
    required this.isWinner,
    required this.onTap,
    this.sign = 'Won',
  });

  final String name;
  final Widget picture;
  final bool isWinner;
  final VoidCallback onTap;
  final String sign;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: isWinner,
      child: Material(
        type: MaterialType.transparency,
        shape: RoundedRectangleBorder(
          borderRadius: palette.corners,
          side: isWinner
              ? BorderSide(color: palette.warning, width: 2)
              : BorderSide(color: palette.muted),
        ),
        child: InkWell(
          borderRadius: palette.corners,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                spacing: 12,
                children: [
                  picture,
                  Expanded(
                    child: Text(
                      name,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: isWinner ? FontWeight.bold : null,
                      ),
                    ),
                  ),
                  if (isWinner) ...[
                    Icon(Icons.check, size: 18, color: palette.warning),
                    ExcludeSemantics(
                      child: Text(
                        sign,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: palette.warning,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A side of the match, with everyone who is in it.
class _About extends StatelessWidget {
  const _About({required this.entrant, required this.words, required this.at});

  final Entrant entrant;
  final TournamentWords words;
  final int at;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      Row(
        spacing: 12,
        children: [
          if (entrant case Entrant(name: null, userIds: [final id]))
            PersonPicture(
              id: id,
              name: words.name(at),
              size: 30,
              opensProfile: true,
            )
          else
            EntrantPicture(entrant, name: words.name(at), size: 30),
          Expanded(
            child: Text(
              words.nameOrYou(at),
              style: const TextStyle(fontSize: 16),
            ),
          ),
        ],
      ),
      if (entrant.name != null && entrant.userIds.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(left: 42),
          child: Muted(
            inOneLine([for (final id in entrant.userIds) words.person(id)]),
          ),
        ),
    ],
  );
}
