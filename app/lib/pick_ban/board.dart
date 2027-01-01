import 'dart:async';
import 'dart:math';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import 'order.dart';
import 'pick_ban.dart';
import 'pick_ban_words.dart';

/// Where two teams ban and pick, and everyone else in the call watches. It fills the room that
/// it gets. The server says what happens, and each new [game] replaces the one before.
class PickBanBoard extends StatefulWidget {
  const PickBanBoard({
    super.key,
    required this.game,
    required this.me,
    required this.nameOf,
    required this.mayPlay,
    required this.isConnected,
    required this.onLook,
    required this.onChoose,
    required this.onDecide,
    this.onPost,
    this.onAgain,
    this.onClose,
  });

  final PickBan game;

  /// The id of this person.
  final String me;
  final String Function(String id) nameOf;

  /// Whether they may write in the channel, which playing needs.
  final bool mayPlay;
  final bool isConnected;

  /// Shows a name to the person's team, before it is settled.
  final void Function(int step, int name) onLook;

  /// Settles a name for good. Answers with what went wrong, if anything did.
  final Future<String?> Function(int step, int name) onChoose;

  /// Decides for the team from now on. Answers like [onChoose].
  final Future<String?> Function() onDecide;

  /// What can follow at the end. What is null is not offered.
  final VoidCallback? onPost, onAgain, onClose;

  @override
  State<PickBanBoard> createState() => _PickBanBoardState();
}

class _PickBanBoardState extends State<PickBanBoard> {
  static const _stepWidth = 112.0;
  static const _gap = 6.0;
  static const _warnAt = 10;

  final _steps = ScrollController();
  Timer? _timer;

  /// Since the server said [PickBanBoard.game].
  int _seconds = 0;

  /// What this person pressed in this step.
  int? _chosen;
  bool _isSending = false;

  /// Why the last press did nothing, and the name that it was for.
  ({String text, int? name})? _problem;

  PickBan get _game => widget.game.after(Duration(seconds: _seconds));

  PickBanWords _wordsFor(PickBan game) =>
      PickBanWords(game, me: widget.me, nameOf: widget.nameOf);

  @override
  void initState() {
    super.initState();
    _count();
    WidgetsBinding.instance.addPostFrameCallback((_) => _showStep());
  }

  @override
  void didUpdateWidget(PickBanBoard old) {
    super.didUpdateWidget(old);
    if (identical(old.game, widget.game)) return;
    final before = _wordsFor(old.game.after(Duration(seconds: _seconds)));
    _seconds = 0;
    _count();
    if (old.game.id != widget.game.id ||
        old.game.current != widget.game.current) {
      _chosen = null;
      _problem = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _showStep());
    }
    _say(before, old.game);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _steps.dispose();
    super.dispose();
  }

  void _count() {
    _timer?.cancel();
    if (widget.game.end != null) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final before = _wordsFor(_game);
      setState(() => _seconds++);
      final now = _wordsFor(_game);
      if (!now.isMyTurn) return;
      if (!before.isMyTurn) return _tell(now.spokenTurn);
      if (before.game.secondsLeft > _warnAt &&
          now.game.secondsLeft == _warnAt) {
        _tell('$_warnAt seconds left');
      }
    });
  }

  /// Tells a screen reader what is new since [before].
  void _say(PickBanWords before, PickBan old) {
    final now = _wordsFor(widget.game);
    final isNew = old.id != widget.game.id;
    final news = [
      if (!isNew && now.lastChoice != before.lastChoice)
        ?now.byChance ?? now.lastChoice,
      if (now.isMyTurn &&
          (!before.isMyTurn || old.current != widget.game.current))
        now.spokenTurn
      else if (now.title != before.title)
        now.title,
    ];
    if (news.isNotEmpty) _tell(news.join('. ').replaceAll('..', '.'));
  }

  void _tell(String words) => unawaited(
    SemanticsService.sendAnnouncement(
      View.of(context),
      words,
      TextDirection.ltr,
    ),
  );

  void _showStep() {
    final current = widget.game.current;
    if (current == null || !_steps.hasClients) return;
    final place = _steps.position;
    final middle =
        current * (_stepWidth + _gap) -
        (place.viewportDimension - _stepWidth) / 2;
    final to = middle.clamp(0.0, place.maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) return _steps.jumpTo(to);
    unawaited(
      _steps.animateTo(
        to,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      ),
    );
  }

  void _look(int name) {
    setState(() {
      _chosen = name;
      _problem = null;
    });
    widget.onLook(widget.game.current!, name);
  }

  Future<void> _send(Future<String?> Function() send, {int? name}) async {
    final (id, step) = (widget.game.id, widget.game.current);
    setState(() {
      _isSending = true;
      _problem = null;
    });
    final problem = await send();
    if (!mounted) return;
    setState(() {
      _isSending = false;
      // It is old news once the next step is there.
      if (problem != null &&
          widget.game.id == id &&
          widget.game.current == step) {
        _problem = (text: problem, name: name);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final game = _game;
    final words = _wordsFor(game);
    if (game.end != null) return _End(widget, words);
    final canChoose = words.isMyTurn && widget.mayPlay && widget.isConnected;
    final chosen = switch (_chosen ?? game.looksAt) {
      final name? when words.isMyTurn && !game.isTaken(name) => name,
      _ => null,
    };
    return LayoutBuilder(
      builder: (context, room) {
        final isNarrow = room.maxWidth < 600 || hasLargeText(context);
        final inside = room.maxWidth - 32;
        final columns = max(
          1,
          inside ~/ (MediaQuery.textScalerOf(context).scale(1) * 220),
        );
        final rows = (game.names.length / columns).ceil();
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: context.palette.panel,
            borderRadius: context.palette.corners,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: CustomScrollView(
                  slivers: [
                    SliverList.list(
                      children: [
                        _teams(game, words, isNarrow),
                        const SizedBox(height: 14),
                        _order(game, inside),
                        const SizedBox(height: 14),
                        _heading(words),
                        const SizedBox(height: 14),
                      ],
                    ),
                    SliverList.builder(
                      itemCount: rows,
                      itemBuilder: (context, row) => Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 10,
                            children: [
                              for (var column = 0; column < columns; column++)
                                Expanded(
                                  child: switch (row * columns + column) {
                                    final name when name < game.names.length =>
                                      _Name(
                                        text: game.names[name],
                                        under: words.under(name),
                                        kind: game.steps
                                            .where((step) => step.name == name)
                                            .firstOrNull
                                            ?.kind,
                                        isChosen: name == chosen,
                                        onPressed:
                                            canChoose && !game.isTaken(name)
                                            ? () => _look(name)
                                            : null,
                                      ),
                                    _ => const SizedBox.shrink(),
                                  },
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (words.isMyTurn && widget.mayPlay)
                _settle(game, chosen, canChoose: canChoose),
            ],
          ),
        );
      },
    );
  }

  Widget _teams(PickBan game, PickBanWords words, bool isNarrow) {
    final time = _Time(
      seconds: game.secondsLeft,
      of: game.stepSeconds,
      size: 22,
    );
    final teams = [
      for (final team in const [0, 1])
        _Team(
          team: game.teams[team],
          name: teamName(team),
          isNext: game.step?.team == team,
          isMirrored: team == 1 && !isNarrow,
          decides: switch (game.teams[team].decides) {
            final id when id == widget.me => 'You decide',
            final id => '${widget.nameOf(id)} decides',
          },
          nameOf: widget.nameOf,
        ),
    ];
    return isNarrow
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Center(child: time),
              ...teams,
            ],
          )
        : Row(
            spacing: 18,
            children: [
              Expanded(child: teams[0]),
              time,
              Expanded(child: teams[1]),
            ],
          );
  }

  /// Every step, beside each other.
  Widget _order(PickBan game, double room) {
    final count = game.steps.length + (game.hasLast ? 1 : 0);
    final width = max(_stepWidth, (room - (count - 1) * _gap) / count);
    return SingleChildScrollView(
      controller: _steps,
      scrollDirection: Axis.horizontal,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: _gap,
          children: [
            for (final (at, step) in game.steps.indexed)
              SizedBox(
                width: width,
                child: _Step(
                  number: at + 1,
                  icon: step.kind == StepKind.ban ? Icons.close : Icons.check,
                  title: step.kind.title,
                  text: switch (step.name) {
                    final name? => game.names[name],
                    null => teamName(step.team),
                  },
                  team: teamName(step.team),
                  isNow: at == game.current,
                ),
              ),
            if (game.hasLast)
              SizedBox(
                width: width,
                child: _Step(
                  number: count,
                  icon: Icons.arrow_forward,
                  title: 'Last one',
                  text: 'What is left',
                  isNow: false,
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Whose turn it is, and what else there is to say.
  Widget _heading(PickBanWords words) {
    final problem = switch (_problem) {
      (:final name?, text: _) when words.game.isTaken(name) =>
        '${words.game.names[name]} is gone already. '
            '${words.game.step?.kind.title ?? 'Take'} another one.',
      final problem => problem?.text,
    };
    final forTeam = words.isMyTeamsTurn ? ' for your team' : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        if (!words.isStarting)
          if (words.byChance case final chance?)
            _Note(icon: Icons.shuffle, text: chance),
        if (words.isStarting)
          Row(
            spacing: 12,
            children: [
              const Icon(Icons.toll_outlined, size: 28),
              Expanded(child: _Title(words.title)),
            ],
          )
        else
          _Title(words.title),
        if (!widget.isConnected)
          _Note(
            icon: Icons.sync,
            text:
                'Reconnecting. ${shortTime(words.game.secondsLeft)} left'
                '$forTeam.',
          )
        else if (!widget.mayPlay)
          const _Note(
            icon: Icons.visibility_outlined,
            text: 'You can watch, but not choose.',
          )
        else if (words.detail case final detail?)
          Muted(detail, size: 15),
        if (problem != null) Problem(problem),
        if (words.isGone && words.isMyTeamsTurn && widget.mayPlay)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: OutlinedButton(
              onPressed: words.mayTakeOver && widget.isConnected && !_isSending
                  ? () => unawaited(_send(widget.onDecide))
                  : null,
              child: const Text('I will decide'),
            ),
          ),
      ],
    );
  }

  /// Stays in sight below the names.
  Widget _settle(PickBan game, int? chosen, {required bool canChoose}) {
    final kind = game.step!.kind;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          const Muted(
            'Without a choice, the server takes one by chance at 0:00.',
          ),
          FilledButton.icon(
            onPressed: chosen == null || !canChoose || _isSending
                ? null
                : () => unawaited(
                    _send(
                      () => widget.onChoose(game.current!, chosen),
                      name: chosen,
                    ),
                  ),
            icon: Icon(
              kind == StepKind.ban ? Icons.close : Icons.check,
              size: 18,
            ),
            label: Text(
              chosen == null
                  ? kind.title
                  : '${kind.title} ${game.names[chosen]}',
            ),
          ),
        ],
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      text,
      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 8,
    children: [
      Icon(icon, size: 18, color: context.palette.muted),
      Expanded(child: Text(text, style: const TextStyle(fontSize: 15))),
    ],
  );
}

/// What is left for a step, as a ring and in numbers.
class _Time extends StatelessWidget {
  const _Time({required this.seconds, required this.of, required this.size});

  final int seconds, of;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$seconds seconds left',
    excludeSemantics: true,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        SizedBox.square(
          dimension: size,
          child: CircularProgressIndicator(
            value: min(1, seconds / max(1, of)),
            strokeWidth: 4,
            color: context.palette.warning,
            backgroundColor: context.palette.line,
          ),
        ),
        Text(
          shortTime(seconds),
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );
}

/// The box of a team or a step. A line below marks the one whose turn it is.
class _Box extends StatelessWidget {
  const _Box({required this.isNow, required this.child});

  final bool isNow;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ClipRRect(
      borderRadius: palette.corners,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 7),
        decoration: BoxDecoration(
          color: palette.main,
          border: Border(
            bottom: BorderSide(
              width: 3,
              color: isNow ? palette.warning : palette.main,
            ),
          ),
        ),
        child: child,
      ),
    );
  }
}

class _Team extends StatelessWidget {
  const _Team({
    required this.team,
    required this.name,
    required this.decides,
    required this.isNext,
    required this.isMirrored,
    required this.nameOf,
  });

  final PickBanTeam team;
  final String name;
  final String decides;
  final bool isNext;

  /// With its name at the end of the line.
  final bool isMirrored;
  final String Function(String id) nameOf;

  @override
  Widget build(BuildContext context) {
    final parts = [
      Flexible(
        child: Column(
          crossAxisAlignment: isMirrored
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            Text(
              name,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            Muted(decides),
          ],
        ),
      ),
      Flexible(
        child: Semantics(
          label: [for (final id in team.people) nameOf(id)].join(', '),
          excludeSemantics: true,
          child: Wrap(
            alignment: isMirrored ? WrapAlignment.start : WrapAlignment.end,
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final id in team.people)
                Tooltip(
                  message: nameOf(id),
                  child: PersonPicture(
                    id: id,
                    name: nameOf(id),
                    size: 26,
                    takesFocus: false,
                  ),
                ),
            ],
          ),
        ),
      ),
    ];
    return _Box(
      isNow: isNext,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        spacing: 12,
        children: isMirrored ? parts.reversed.toList() : parts,
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({
    required this.number,
    required this.icon,
    required this.title,
    required this.text,
    required this.isNow,
    this.team,
  });

  final int number;
  final IconData icon;
  final String title;
  final String text;
  final String? team;
  final bool isNow;

  @override
  Widget build(BuildContext context) => Semantics(
    label: [
      'Step $number',
      title,
      if (team != null && team != text) team,
      text,
      if (isNow) 'now',
    ].join(', '),
    excludeSemantics: true,
    child: _Box(
      isNow: isNow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 2,
        children: [
          Row(
            spacing: 5,
            children: [
              Icon(icon, size: 14, color: context.palette.muted),
              Flexible(child: Muted(title)),
            ],
          ),
          Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    ),
  );
}

/// A name that can be chosen, or what became of it.
class _Name extends StatelessWidget {
  const _Name({
    required this.text,
    required this.under,
    required this.kind,
    required this.isChosen,
    required this.onPressed,
  });

  /// Not the accent, which can be the colour around the chosen name.
  static const _picked = Color(0xFF3FA36B);

  final String text;
  final String? under;
  final StepKind? kind;
  final bool isChosen;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isBanned = kind == StepKind.ban;
    final colour = switch (kind) {
      StepKind.ban => palette.panel,
      StepKind.pick => Color.alphaBlend(
        _picked.withValues(alpha: 0.3),
        palette.main,
      ),
      null => palette.main,
    };
    return MergeSemantics(
      child: Semantics(
        button: onPressed != null,
        selected: isChosen,
        child: Material(
          color: colour,
          shape: RoundedRectangleBorder(
            borderRadius: palette.corners,
            side: isChosen
                ? BorderSide(color: palette.warning, width: 3)
                : BorderSide(color: palette.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 64),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      text,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: isBanned ? palette.muted : palette.text,
                        decoration: isBanned
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    if (under case final under?)
                      Row(
                        spacing: 6,
                        children: [
                          Icon(
                            isBanned ? Icons.close : Icons.check,
                            size: 15,
                            color: isBanned ? palette.muted : palette.text,
                          ),
                          Expanded(
                            child: Text(
                              under,
                              style: TextStyle(
                                fontSize: 14,
                                color: isBanned ? palette.muted : palette.text,
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The result. Nothing of it is kept, unless someone posts it.
class _End extends StatelessWidget {
  const _End(this.board, this.words);

  final PickBanBoard board;
  final PickBanWords words;

  @override
  Widget build(BuildContext context) {
    final game = words.game;
    final isFinished = game.end == PickBanEnd.finished;
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: context.palette.panel,
            borderRadius: context.palette.corners,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                if (words.byChance case final chance? when isFinished)
                  _Note(icon: Icons.shuffle, text: chance),
                _Title(words.title),
                if (isFinished)
                  for (final (at, map) in game.maps.indexed)
                    _result(context, at, map),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    if (board.onPost case final post? when isFinished)
                      FilledButton.icon(
                        onPressed: post,
                        icon: const Icon(Icons.send_outlined, size: 18),
                        label: const Text('Post in a channel…'),
                      ),
                    if (board.onAgain case final again?)
                      OutlinedButton.icon(
                        onPressed: again,
                        icon: const Icon(Icons.repeat, size: 18),
                        label: const Text('Again'),
                      ),
                    if (board.onClose case final close?)
                      OutlinedButton(
                        onPressed: close,
                        child: const Text('Close'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _result(BuildContext context, int at, ({int name, int? team}) map) {
    final how = Muted(words.howChosen(map.team));
    final isLarge = hasLargeText(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: context.palette.main,
        borderRadius: context.palette.corners,
      ),
      child: MergeSemantics(
        child: Row(
          spacing: 14,
          children: [
            Muted('Map ${at + 1}'),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    words.game.names[map.name],
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (isLarge) how,
                ],
              ),
            ),
            if (!isLarge) how,
          ],
        ),
      ),
    );
  }
}
