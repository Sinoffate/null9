import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart';
import '../pick_ban/pick_ban_words.dart' show shortTime;
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import 'bingo.dart';
import 'bingo_play.dart';
import 'bingo_words.dart';
import 'card_view.dart';

/// Bingo for one person: the question whether they play, their card, and what was called.
/// It fills the width that it gets, and scrolls if it is too high.
class BingoPanel extends StatefulWidget {
  const BingoPanel({
    super.key,
    required this.play,
    required this.nameOf,
    required this.mayPlay,
    required this.mayEnd,
    required this.isNew,
    required this.channel,
  });

  final BingoPlay play;
  final String Function(String id) nameOf;

  /// Whether they may write in the channel, which playing needs.
  final bool mayPlay;

  /// Whether they may end it for everyone.
  final bool mayEnd;

  /// Whether it began while this person was there, so that they are asked.
  final bool isNew;

  /// The name of the voice channel.
  final String channel;

  @override
  State<BingoPanel> createState() => _BingoPanelState();
}

class _BingoPanelState extends State<BingoPanel> {
  late bool _isAsked = widget.isNew;
  bool _isList = false;
  List<String> _headlines = const [];

  BingoPlay get _play => widget.play;
  BingoWords get _words => BingoWords(_play, widget.nameOf);

  @override
  void initState() {
    super.initState();
    _headlines = _words.headlines;
    _play.addListener(_onPlay);
  }

  @override
  void didUpdateWidget(BingoPanel old) {
    super.didUpdateWidget(old);
    if (old.play == widget.play) return;
    old.play.removeListener(_onPlay);
    _play.addListener(_onPlay);
    _isAsked = widget.isNew;
    _headlines = _words.headlines;
  }

  @override
  void dispose() {
    _play.removeListener(_onPlay);
    super.dispose();
  }

  void _onPlay() {
    final now = _words.headlines;
    final fresh = now.where((line) => !_headlines.contains(line));
    if (fresh.isNotEmpty) {
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          fresh.join('. '),
          TextDirection.ltr,
        ),
      );
    }
    setState(() => _headlines = now);
  }

  @override
  Widget build(BuildContext context) {
    final words = _words;
    final game = _play.game;
    if (game.end != null) return _scrolls([_end(words)]);
    final card = game.card;
    return LayoutBuilder(
      builder: (context, room) => _scrolls([
        if (card == null) _invitation(words) else _header(words),
        if (!_play.isConnected)
          const _Reconnecting(text: 'Reconnecting. Your marks are kept.'),
        if (_play.problem case final problem?) Problem(problem),
        ?_gone(words),
        ?_news(words),
        ?_called(words),
        if (card != null)
          CardView(
            play: _play,
            card: card,
            isList: _isList || _needsList(context),
            mayMark: widget.mayPlay,
            // The rest is for the header. With more above it, the panel scrolls.
            height: room.maxHeight - 110,
          ),
      ]),
    );
  }

  /// Fields would cut off the text, or say it in an odd order.
  bool _needsList(BuildContext context) =>
      hasLargeText(context) || MediaQuery.accessibleNavigationOf(context);

  Widget _scrolls(List<Widget> parts) => SingleChildScrollView(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: parts,
    ),
  );

  Widget _invitation(BingoWords words) {
    final game = _play.game;
    if (!widget.mayPlay) {
      return _Box(
        title: 'Bingo',
        menu: _menu(words),
        children: const [
          Row(
            spacing: 8,
            children: [
              Icon(Icons.visibility_outlined, size: 18),
              Expanded(
                child: Muted('You can see who wins, but not play.', size: 15),
              ),
            ],
          ),
        ],
      );
    }
    final isAsked = _isAsked && game.startedBy != _play.me;
    return _Box(
      title: isAsked
          ? 'Bingo with ${widget.nameOf(game.startedBy)}?'
          : 'Bingo is going on',
      menu: _menu(words),
      children: [
        Muted(
          isAsked ? words.about : 'You can still get a card of your own.',
          size: 15,
        ),
        // People in the call see who plays. Those who only watch are only counted.
        if (game.players == null)
          const Muted(
            'Others only see your name if you press “Bingo!”.',
            size: 15,
          ),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            FilledButton(
              onPressed: _whenReady(_play.getCard),
              child: const Text('Give me a card'),
            ),
            if (isAsked)
              OutlinedButton(
                onPressed: () => setState(() => _isAsked = false),
                child: const Text('Not now'),
              ),
          ],
        ),
      ],
    );
  }

  Widget _header(BingoWords words) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 12,
    runSpacing: 6,
    children: [
      Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        children: [
          const _Title('Bingo'),
          Muted(words.dealt),
          Muted(words.playing),
        ],
      ),
      Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        runSpacing: 6,
        children: [
          if (!_needsList(context))
            TextButton.icon(
              onPressed: () => setState(() => _isList = !_isList),
              icon: Icon(
                _isList ? Icons.grid_view : Icons.format_list_bulleted,
                size: 18,
              ),
              label: Text(_isList ? 'Show as a card' : 'Show as a list'),
            ),
          FilledButton(
            onPressed: _play.canCall ? _whenReady(_play.call) : null,
            child: const Text('Bingo!'),
          ),
          ?_menu(words),
        ],
      ),
    ],
  );

  /// What this person can do for everyone, also without a card. Null if that is nothing.
  Widget? _menu(BingoWords words) => !_mayDeal(words) && !widget.mayEnd
      ? null
      : MenuAnchor(
          menuChildren: [
            if (_mayDeal(words))
              MenuItemButton(
                leadingIcon: const Icon(Icons.shuffle),
                onPressed: _whenReady(_play.dealAgain),
                child: const Text('New cards for everyone'),
              ),
            if (widget.mayEnd)
              MenuItemButton(
                leadingIcon: const Icon(Icons.close),
                onPressed: _play.isConnected && !_play.isBusy
                    ? () => unawaited(_play.close())
                    : null,
                child: const Text('End bingo for everyone'),
              ),
          ],
          builder: (context, menu, _) => IconButton(
            tooltip: 'More for bingo',
            onPressed: () => menu.isOpen ? menu.close() : menu.open(),
            icon: const Icon(Icons.more_horiz),
          ),
        );

  bool _mayDeal(BingoWords words) => words.isJudge && widget.mayPlay;

  /// Null while a press could not do anything.
  VoidCallback? _whenReady(Future<void> Function() ask) =>
      widget.mayPlay && _play.isConnected && !_play.isBusy
      ? () => unawaited(ask())
      : null;

  Widget? _gone(BingoWords words) {
    final seconds = _play.keptSeconds;
    if (seconds == null || words.isJudge) return null;
    final isFree = seconds == 0;
    return _Box(
      title: '${widget.nameOf(_play.game.judge)} is gone',
      children: [
        Muted(
          isFree
              ? 'Someone else can say whether a line counts now.'
              : 'In ${shortTime(seconds)} someone else can say whether a line '
                    'counts.',
          size: 15,
        ),
        // People who only watch a stream can't.
        if (isFree && _play.game.players != null && widget.mayPlay)
          _start(
            OutlinedButton(
              onPressed: _whenReady(_play.becomeJudge),
              child: const Text('I will do it'),
            ),
          ),
      ],
    );
  }

  Widget? _news(BingoWords words) {
    final headline = words.news;
    final goOn = OutlinedButton(
      onPressed: _play.dismissNews,
      child: const Text('Go on'),
    );
    return switch (_play.news) {
      Won(:final person) => _Box(
        title: headline,
        children: [
          if (words.near case final near? when person != _play.me)
            Muted(near, size: 15),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              // New cards would take away a line that still waits.
              if (words.isJudge && widget.mayPlay && words.calling == null)
                FilledButton.icon(
                  onPressed: _whenReady(_play.dealAgain),
                  icon: const Icon(Icons.shuffle, size: 18),
                  label: const Text('New cards'),
                ),
              goOn,
            ],
          ),
        ],
      ),
      NotYet(:final person) => _Box(
        title: headline,
        children: [Muted(words.notYet(person), size: 15), _start(goOn)],
      ),
      StreamEnded() => _Box(
        children: [
          Text(
            words.streamEnded(widget.channel),
            style: const TextStyle(fontSize: 15),
          ),
          _start(goOn),
        ],
      ),
      null => null,
    };
  }

  /// The one line that everyone sees, and who says whether it counts.
  Widget? _called(BingoWords words) {
    final called = _play.game.called.firstOrNull;
    if (called == null) return null;
    return _Box(
      title: words.calling,
      picture: PersonPicture(
        id: called.by,
        name: widget.nameOf(called.by),
        size: 32,
        takesFocus: false,
      ),
      children: [
        for (final thing in called.line) _CalledThing(thing),
        if (words.isJudge && widget.mayPlay)
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: _whenReady(
                  () => _play.judge(called.by, counts: true),
                ),
                child: const Text('It counts'),
              ),
              OutlinedButton(
                onPressed: _whenReady(
                  () => _play.judge(called.by, counts: false),
                ),
                child: const Text('Not yet, go on'),
              ),
            ],
          )
        else
          Muted(
            '${widget.nameOf(_play.game.judge)} says whether it counts.',
            size: 15,
          ),
        if (words.next case final next?) Muted(next, size: 15),
      ],
    );
  }

  Widget _end(BingoWords words) => _Box(
    title: words.end,
    children: [
      if (_play.game.end == BingoEnd.timeUp)
        const Muted('Nobody marked anything for 10 minutes.', size: 15),
    ],
  );

  /// Not as wide as the box.
  Widget _start(Widget child) =>
      Align(alignment: AlignmentDirectional.centerStart, child: child);
}

class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      text,
      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
    ),
  );
}

/// Something to read or answer above the card.
class _Box extends StatelessWidget {
  const _Box({this.title, this.picture, this.menu, required this.children});

  final String? title;
  final Widget? picture;

  /// At the end of the line with the title.
  final Widget? menu;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.topStart,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: context.palette.panel,
          borderRadius: context.palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            if (title case final title?)
              Row(
                spacing: 12,
                children: [
                  if (picture case final picture?)
                    ExcludeSemantics(child: picture),
                  Expanded(child: _Title(title)),
                  ?menu,
                ],
              ),
            ...children,
          ],
        ),
      ),
    ),
  );
}

class _CalledThing extends StatelessWidget {
  const _CalledThing(this.thing);

  final Thing thing;

  @override
  Widget build(BuildContext context) {
    final isLarge = hasLargeText(context);
    final marks = Muted(markedIt(thing.marks));
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: context.palette.main,
          borderRadius: context.palette.corners,
        ),
        child: Row(
          spacing: 10,
          children: [
            const Icon(Icons.check, size: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(thing.text, style: const TextStyle(fontSize: 15)),
                  if (isLarge) marks,
                ],
              ),
            ),
            if (!isLarge) marks,
          ],
        ),
      ),
    );
  }
}

class _Reconnecting extends StatelessWidget {
  const _Reconnecting({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 8,
    children: [
      Icon(Icons.sync, size: 18, color: context.palette.muted),
      Expanded(child: Text(text, style: const TextStyle(fontSize: 15))),
    ],
  );
}
