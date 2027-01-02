import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart' show Muted;
import '../pick_ban/pick_ban_words.dart' show shortTime;
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../tournaments/tournament_parts.dart' show Choices;
import 'prediction.dart';
import 'prediction_words.dart';
import 'predictions.dart';

const predictionIcon = Icons.help_outline;

/// Where people guess, and whoever asked says what happened. It shows [prediction], and sends
/// what the person does to [predictions].
class PredictionCard extends StatefulWidget {
  const PredictionCard({
    super.key,
    required this.predictions,
    required this.prediction,
    required this.me,
    required this.nameOf,
    required this.mayGuess,
    required this.isConnected,
    this.mayCallOff = false,
    this.isNamed = true,
    this.button,
  });

  final Predictions predictions;
  final Prediction prediction;

  /// The id of this person.
  final String me;
  final String Function(String id) nameOf;

  /// Whether they may write in the channel, which guessing needs.
  final bool mayGuess;
  final bool isConnected;

  /// Whether they may call off what someone else asked.
  final bool mayCallOff;

  /// Whether the card says that it is a prediction. A window says it above.
  final bool isNamed;

  /// Stands at the end of the first line.
  final Widget? button;

  @override
  State<PredictionCard> createState() => _PredictionCardState();
}

class _PredictionCardState extends State<PredictionCard> {
  static const _width = 620.0;
  static const _listWidth = 280.0;
  static const _warnAt = 10;
  static const _usualPoints = 25;

  /// The answer that the person pressed, before they guess or say what happened.
  int? _chosen;

  /// What they want to put on it. Null for everything.
  int? _wanted = _usualPoints;
  bool _isChanging = false;
  bool _isSending = false;

  /// What the server took, until it says so itself.
  OwnGuess? _sent;
  String? _problem;

  Prediction get _now => widget.prediction;
  PredictionWords get _words =>
      PredictionWords(_now, me: widget.me, nameOf: widget.nameOf);
  OwnGuess? get _own => _sent ?? _now.own;

  /// What can be put on an answer besides everything.
  List<int> get _steps => [
    for (final step in const [10, 25, 50])
      if (step < _now.available) step,
  ];

  /// What the person puts on their answer. They may have less by now than what they chose.
  int get _stake => min(_wanted ?? _now.available, _now.available);

  @override
  void didUpdateWidget(PredictionCard old) {
    super.didUpdateWidget(old);
    final before = old.prediction;
    if (identical(before, _now)) return;
    _sent = null;
    if (before.id != _now.id) {
      _chosen = null;
      _wanted = _usualPoints;
      _isChanging = false;
      _problem = null;
    } else if (!before.isClosed && _now.isClosed) {
      // Nothing is chosen at first when it comes to what happened.
      _chosen = null;
      _isChanging = false;
    }
    if (before.id == _now.id && before.result == null && _now.result != null) {
      _tell(_endInWords);
    }
  }

  String get _endInWords => [
    if (_now.result?.right case final right?) '${_text(right)}.',
    if (_words.end case final end?) StreamerScope.safeText(context, end),
  ].join(' ');

  void _tell(String words) => unawaited(
    SemanticsService.sendAnnouncement(
      View.of(context),
      words,
      TextDirection.ltr,
    ),
  );

  String _text(int answer) =>
      StreamerScope.safeText(context, _now.answers[answer].text);

  Future<void> _send(
    Future<String?> Function() send, {
    VoidCallback? then,
  }) async {
    final id = _now.id;
    setState(() {
      _isSending = true;
      _problem = null;
    });
    final problem = await send();
    if (!mounted) return;
    setState(() {
      _isSending = false;
      if (_now.id != id) return;
      _problem = problem;
      if (problem == null) then?.call();
    });
  }

  void _guess() {
    final guess = OwnGuess(answer: _chosen!, points: _stake);
    unawaited(
      _send(
        () => widget.predictions.guess(
          _now,
          answer: guess.answer,
          points: guess.points,
        ),
        then: () {
          final own = _now.own;
          // The news can be faster than the answer.
          if (own?.answer != guess.answer || own?.points != guess.points) {
            _sent = guess;
          }
          _isChanging = false;
        },
      ),
    );
  }

  void _change() => setState(() {
    final own = _own!;
    _chosen = own.answer;
    _wanted = own.points == _now.available ? null : own.points;
    _isChanging = true;
    _problem = null;
  });

  @override
  Widget build(BuildContext context) => EachSecond(
    now: widget.predictions.now,
    isOn: _now.result == null,
    onTick: _onTick,
    builder: (context, time) {
      final best = _now.result?.best ?? const [];
      final card = _Panel(children: _parts(time));
      Widget build(double width) {
        if (best.isEmpty) {
          return Align(
            alignment: AlignmentDirectional.topStart,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _width),
              child: card,
            ),
          );
        }
        final list = BestGuesses(
          best: best,
          me: widget.me,
          nameOf: widget.nameOf,
        );
        final isWide = width >= _width + _listWidth && !hasLargeText(context);
        return isWide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 16,
                children: [
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: _width),
                      child: card,
                    ),
                  ),
                  SizedBox(width: _listWidth, child: list),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [card, list],
              );
      }

      // A window has no room beside the card, and asks how high this is.
      return widget.isNamed
          ? LayoutBuilder(builder: (context, room) => build(room.maxWidth))
          : build(_width);
    },
  );

  void _onTick(DateTime before, DateTime now) {
    final left = _now.closesIn(now);
    if (left == null || _now.isClosed || _own != null || !widget.mayGuess) {
      return;
    }
    if (_words.isMine) return;
    if (left <= _warnAt && _now.closesIn(before)! > _warnAt) {
      _tell('$_warnAt seconds left to guess');
    }
  }

  List<Widget> _parts(DateTime time) {
    final now = _now;
    final waiting = widget.predictions.waiting(now);
    final problem = _problem ?? widget.predictions.problemWith(now);
    return [
      _head(time),
      if (now.result != null)
        ..._end()
      else if (now.isClosed) ...[
        if (waiting != null)
          ..._undo(waiting, time)
        else if (_words.isMine)
          ..._whatHappened()
        else ...[
          _Question(_question),
          ..._sums(),
          if (now.awaySecondsLeft == null)
            Muted('${widget.nameOf(now.startedBy)} says what happened.'),
        ],
      ] else ...[
        _Question(_question),
        if (_words.isMine)
          ..._forAsker()
        else if (!widget.mayGuess)
          const _Line(
            icon: Icons.visibility_outlined,
            text: 'You can see how it ends, but not guess.',
          )
        else if (_own != null && !_isChanging)
          ..._guessed(_own!)
        else
          ..._form(),
      ],
      if (!_words.isMine)
        if (now.waitsFor(time) case final wait? when now.result == null)
          Muted(
            '${widget.nameOf(now.startedBy)} is gone. If they don\'t come back '
            'within ${shortTime(wait)}, everyone gets their points back.',
            size: 15,
          ),
      if (!widget.isConnected && now.result == null)
        _Line(
          icon: Icons.sync,
          text: _isSending
              ? 'Reconnecting. What you chose has not arrived yet.'
              : 'Reconnecting.',
        ),
      if (problem != null && now.result == null) Problem(problem),
      if (widget.mayCallOff && !_words.isMine && now.result == null)
        Align(alignment: AlignmentDirectional.centerStart, child: _callOff()),
    ];
  }

  String get _question => StreamerScope.safeText(context, _now.question);

  Widget _head(DateTime time) {
    final left = _now.isClosed ? null : _now.closesIn(time);
    return Row(
      spacing: 8,
      children: [
        if (widget.isNamed) const Icon(predictionIcon, size: 20),
        Expanded(
          child: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (widget.isNamed)
                Semantics(
                  header: true,
                  child: const Text(
                    'Prediction',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              Muted(_words.state),
            ],
          ),
        ),
        if (left != null) _Time(left),
        if (_now.result != null)
          IconButton(
            tooltip: 'Put the prediction away',
            onPressed: () => widget.predictions.putAway(_now),
            icon: const Icon(Icons.close),
          ),
        ?widget.button,
      ],
    );
  }

  /// To choose an answer, and how many points to put on it.
  List<Widget> _form() {
    final available = _now.available;
    return [
      _options(label: _question),
      if (available > 0)
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              children: [
                const Text('Points on it', style: TextStyle(fontSize: 15)),
                Muted('You have $available this evening'),
              ],
            ),
            Semantics(
              label: 'Points on it',
              child: Choices<int>(
                all: {
                  // What someone put on it before can be none of the usual steps.
                  for (final step in {..._steps, _stake}.toList()..sort())
                    if (step < available) step: '$step',
                  available: 'All',
                },
                chosen: _stake,
                onChosen: (points) => setState(
                  () => _wanted = points == available ? null : points,
                ),
              ),
            ),
          ],
        ),
      // The server names everyone who guessed to the others who did, and can read all of it.
      const Muted(
        'Everyone who takes part sees your name in “Best guesses this evening”, '
        'with what you won or lost. That can tell which answer you chose. Whoever runs the server can read your guess.',
      ),
      _Ends(
        text: available > 0
            ? _words.guessed
            : 'You have no points left today. You can still guess.',
        children: [
          if (_isChanging)
            OutlinedButton(
              onPressed: _isSending
                  ? null
                  : () => setState(() => _isChanging = false),
              child: const Text('Keep it'),
            ),
          FilledButton(
            onPressed: _chosen == null || _isSending || !widget.isConnected
                ? null
                : _guess,
            child: const Text('Guess'),
          ),
        ],
      ),
    ];
  }

  /// All answers, of which one can be chosen.
  Widget _options({required String label}) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: label,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        for (final (at, answer) in _now.answers.indexed)
          _Option(
            text: _text(at),
            points: answer.points,
            isChosen: at == _chosen,
            onPressed: _isSending
                ? null
                : () => setState(() {
                    _chosen = at;
                    _problem = null;
                  }),
          ),
      ],
    ),
  );

  List<Widget> _guessed(OwnGuess own) => [
    Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      decoration: BoxDecoration(
        color: context.palette.main,
        borderRadius: context.palette.corners,
      ),
      child: Row(
        spacing: 12,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_text(own.answer), style: const TextStyle(fontSize: 16)),
                Muted(PredictionWords.onIt(own)),
              ],
            ),
          ),
          OutlinedButton(
            // What is left is only known once the server has said it.
            onPressed: widget.isConnected && _sent == null ? _change : null,
            child: const Text('Change', semanticsLabel: 'Change your guess'),
          ),
        ],
      ),
    ),
    Muted(_words.guessed),
  ];

  List<Widget> _forAsker() => [
    _Line(
      icon: Icons.visibility_outlined,
      text: _now.guessed == 0
          ? '${_words.guessed}.'
          : '${_words.guessed}. You see what they chose when it closes.',
    ),
    Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        FilledButton(
          onPressed: _isSending || !widget.isConnected
              ? null
              : () => unawaited(_send(() => widget.predictions.close(_now))),
          child: const Text('Close it now'),
        ),
        _callOff(),
      ],
    ),
  ];

  Widget _callOff() => OutlinedButton(
    onPressed: _isSending || !widget.isConnected
        ? null
        : () => unawaited(_send(() => widget.predictions.callOff(_now))),
    child: const Text('Call it off'),
  );

  List<Widget> _whatHappened() => [
    const _Question('What happened?'),
    Muted(_question, size: 15),
    _options(label: 'What happened?'),
    Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        FilledButton(
          onPressed: _chosen == null || _isSending || !widget.isConnected
              ? null
              : () => widget.predictions.settle(_now, _chosen!),
          child: const Text('This happened'),
        ),
        _callOff(),
      ],
    ),
  ];

  List<Widget> _undo(WaitingResult waiting, DateTime time) {
    final left = waiting.sentAt.difference(time);
    final seconds = (left.inMilliseconds / 1000).ceil();
    return [
      _Question(_text(waiting.answer)),
      Muted(_question, size: 15),
      _Ends(
        text: seconds > 0
            ? 'Everyone is told in $seconds ${seconds == 1 ? 'second' : 'seconds'}.'
            : 'Everyone is told now.',
        children: [
          if (seconds > 0)
            OutlinedButton(
              onPressed: () => widget.predictions.undo(_now),
              child: const Text('Undo'),
            ),
        ],
      ),
    ];
  }

  List<Widget> _end() {
    final right = _now.result!.right;
    final end = _words.end;
    final own = _now.own;
    final isRight =
        right != null && own?.answer == right && !_now.result!.isReturned;
    return [
      if (right != null) ...[
        _Question(_text(right)),
        Muted(_question, size: 15),
        ..._sums(),
      ],
      if (end != null)
        isRight
            ? _Line(icon: Icons.check_circle_outline, text: end)
            : Muted(StreamerScope.safeText(context, end), size: 15),
    ];
  }

  /// Where the points are, without names.
  List<Widget> _sums() {
    final all = _now.answers.fold(0, (sum, one) => sum + (one.points ?? 0));
    return [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          for (final (at, answer) in _now.answers.indexed)
            _Sum(
              text: _text(at),
              points: answer.points ?? 0,
              people: answer.people ?? 0,
              share: all == 0 ? 0 : (answer.points ?? 0) / all,
              isMine: _now.own?.answer == at,
              isRight: _now.result?.right == at,
            ),
        ],
      ),
    ];
  }
}

/// Builds again each second while it [isOn], for what counts down.
class EachSecond extends StatefulWidget {
  const EachSecond({
    super.key,
    required this.now,
    required this.builder,
    this.isOn = true,
    this.onTick,
  });

  final DateTime Function() now;
  final Widget Function(BuildContext context, DateTime now) builder;
  final bool isOn;
  final void Function(DateTime before, DateTime now)? onTick;

  @override
  State<EachSecond> createState() => _EachSecondState();
}

class _EachSecondState extends State<EachSecond> {
  Timer? _timer;
  late DateTime _last = widget.now();

  @override
  void initState() {
    super.initState();
    _count();
  }

  @override
  void didUpdateWidget(EachSecond old) {
    super.didUpdateWidget(old);
    if (old.isOn != widget.isOn) _count();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _count() {
    _timer?.cancel();
    if (!widget.isOn) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final before = _last;
      setState(() => _last = widget.now());
      widget.onTick?.call(before, _last);
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, widget.now());
}

/// What matters most about one, such as how long it is still open.
String? signOf(Prediction one, DateTime now) => switch (one) {
  Prediction(result: PredictionResult()) => 'Over',
  Prediction(isClosed: true) => 'Closed',
  _ => switch (one.closesIn(now)) {
    final left? => shortTime(left),
    null => null,
  },
};

/// A prediction in one line, beside something large. A press opens it.
class PredictionSign extends StatelessWidget {
  const PredictionSign({
    super.key,
    required this.prediction,
    required this.now,
    required this.onPressed,
    this.color,
  });

  final Prediction prediction;
  final DateTime Function() now;
  final VoidCallback onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) => EachSecond(
    now: now,
    isOn: prediction.result == null,
    builder: (context, time) {
      final text = signOf(prediction, time);
      return TextButton.icon(
        style: TextButton.styleFrom(foregroundColor: color),
        onPressed: onPressed,
        icon: const Icon(predictionIcon, size: 18),
        label: Text.rich(
          TextSpan(
            children: [
              const TextSpan(
                text: 'Prediction',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              if (text != null) TextSpan(text: ' $text'),
            ],
          ),
        ),
      );
    },
  );
}

/// How those did who guessed in a channel this evening. Only people who took part get it.
class BestGuesses extends StatelessWidget {
  const BestGuesses({
    super.key,
    required this.best,
    required this.me,
    required this.nameOf,
  });

  /// A stream can have very many.
  static const _shown = 10;

  final List<EveningGain> best;
  final String me;
  final String Function(String id) nameOf;

  @override
  Widget build(BuildContext context) {
    final own = best.indexWhere((one) => one.userId == me);
    final more = best.length - _shown;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 2,
      children: [
        Semantics(
          header: true,
          child: const Text(
            'Best guesses this evening',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
        ),
        for (final (at, one) in best.take(_shown).indexed)
          _line(context, at, one),
        if (own >= _shown) _line(context, own, best[own]),
        if (more > 0)
          Muted('${best.length} people have guessed here this evening.'),
      ],
    );
  }

  Widget _line(BuildContext context, int at, EveningGain one) {
    final isMe = one.userId == me;
    final name = nameOf(one.userId);
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: isMe ? context.palette.panel : null,
          borderRadius: context.palette.corners,
        ),
        child: Row(
          spacing: 10,
          children: [
            SizedBox(
              width: MediaQuery.textScalerOf(context).scale(20),
              child: Muted('${at + 1}'),
            ),
            PersonPicture(
              id: one.userId,
              name: name,
              size: 22,
              takesFocus: false,
            ),
            Expanded(
              child: Text(
                isMe ? '$name (you)' : name,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              one.gained > 0 ? '+${one.gained}' : '${one.gained}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    child: Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(
        color: context.palette.panel,
        borderRadius: context.palette.corners,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: children,
      ),
    ),
  );
}

class _Question extends StatelessWidget {
  const _Question(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
  );
}

class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 8,
    children: [
      Icon(icon, size: 20, color: context.palette.muted),
      Expanded(child: Text(text, style: const TextStyle(fontSize: 15))),
    ],
  );
}

/// Words, and at the end of the line what to press. With little room, that is below.
class _Ends extends StatelessWidget {
  const _Ends({required this.text, required this.children});

  final String text;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 12,
    runSpacing: 8,
    children: [
      Muted(text),
      Wrap(spacing: 10, runSpacing: 8, children: children),
    ],
  );
}

class _Time extends StatelessWidget {
  const _Time(this.seconds);

  final int seconds;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$seconds seconds left',
    excludeSemantics: true,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(Icons.timer_outlined, size: 20, color: context.palette.warning),
        Text(
          shortTime(seconds),
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );
}

double get _rowHeight =>
    defaultTargetPlatform == TargetPlatform.android ? 48 : 44;

/// An answer that can be chosen.
class _Option extends StatelessWidget {
  const _Option({
    required this.text,
    required this.isChosen,
    required this.onPressed,
    this.points,
  });

  final String text;
  final bool isChosen;
  final VoidCallback? onPressed;

  /// What is on it, once that may be seen.
  final int? points;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      enabled: onPressed != null,
      checked: isChosen,
      inMutuallyExclusiveGroup: true,
      onTap: onPressed,
      label: points == null ? text : '$text, $points points',
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        shape: RoundedRectangleBorder(
          borderRadius: palette.corners,
          side: isChosen
              ? BorderSide(color: palette.warning, width: 2)
              : BorderSide(color: palette.muted),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: _rowHeight),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                spacing: 12,
                children: [
                  Icon(
                    isChosen
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    size: 22,
                    color: isChosen ? palette.warning : palette.muted,
                  ),
                  Expanded(
                    child: Text(
                      text,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: isChosen ? FontWeight.bold : null,
                      ),
                    ),
                  ),
                  if (points case final points?)
                    Text(
                      '$points',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What is on an answer after it closed.
class _Sum extends StatelessWidget {
  const _Sum({
    required this.text,
    required this.points,
    required this.people,
    required this.share,
    required this.isMine,
    required this.isRight,
  });

  final String text;
  final int points, people;

  /// Of all points, from 0 to 1.
  final double share;
  final bool isMine, isRight;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      label: [
        text,
        '$points points from $people',
        if (isMine) 'your guess',
        if (isRight) 'this happened',
      ].join(', '),
      excludeSemantics: true,
      child: Container(
        foregroundDecoration: isRight
            ? BoxDecoration(
                border: Border.all(color: palette.warning, width: 2),
                borderRadius: palette.corners,
              )
            : null,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: palette.main,
          borderRadius: palette.corners,
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: FractionallySizedBox(
                alignment: AlignmentDirectional.centerStart,
                widthFactor: share,
                child: ColoredBox(
                  // Keeps the text readable in every theme.
                  color: palette.text.withValues(alpha: 0.16),
                ),
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: _rowHeight),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  spacing: 10,
                  children: [
                    if (isRight)
                      Icon(Icons.check, size: 20, color: palette.warning),
                    Expanded(
                      child: Text(
                        isMine ? '$text (you)' : text,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: isRight ? FontWeight.bold : null,
                        ),
                      ),
                    ),
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '$points',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          TextSpan(
                            text: ' from $people',
                            style: TextStyle(color: palette.text),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
