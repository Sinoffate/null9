import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api/live_updates.dart';
import '../api/models.dart';
import '../emoji/emoji_picture.dart';
import '../state/session.dart';

/// The picture of a stream in [child], with the reactions to it on top. Nothing of them can be
/// pressed, and they are never part of the picture.
class ReactionsOver extends StatelessWidget {
  const ReactionsOver({
    super.key,
    required this.session,
    required this.channelId,
    required this.streamId,
    this.hasControls = true,
    required this.child,
  });

  final Session session;
  final String channelId;

  /// Null for a share that the server doesn't know as a stream. It gets no reactions.
  final String? streamId;

  /// Whether controls can stand at the top of the picture.
  final bool hasControls;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      if (streamId case final id?)
        ListenableBuilder(
          listenable: session.streamReactions,
          builder: (context, _) =>
              session.streamReactions.isShown &&
                  session.hasStreamReactions(channelId)
              ? FloatingReactions(
                  key: ValueKey(id),
                  news: () => session.streamReactions.of(id),
                  own: () => session.emojiIn(channelId),
                  hasControls: hasControls,
                )
              : const SizedBox.shrink(),
        ),
    ],
  );
}

/// Emoji that rise at the right of a picture and fade away. They stay below its top edge,
/// where the controls are.
class FloatingReactions extends StatefulWidget {
  const FloatingReactions({
    super.key,
    required this.news,
    required this.own,
    this.hasControls = true,
  });

  /// Asked for once.
  final Stream<List<StreamReaction>> Function() news;

  /// The emoji of the server, once they are there.
  final EmojiList? Function() own;
  final bool hasControls;

  /// How many there are at once. Beyond that, only those that are there already count on. So a
  /// flood costs the computer no more than this.
  static const most = 12;

  @override
  State<FloatingReactions> createState() => _FloatingReactionsState();
}

class _Float {
  _Float(this.reaction, this.slot, this.rise) : count = reaction.count;

  final StreamReaction reaction;

  /// Its place among those that are there at once.
  final int slot;
  final AnimationController rise;
  int count;

  bool isLike(StreamReaction other) => _isSame(reaction, other);
}

/// The same picture, also of another message about it.
bool _isSame(StreamReaction one, StreamReaction other) =>
    one.emoji == other.emoji && one.customId == other.customId;

class _FloatingReactionsState extends State<FloatingReactions>
    with TickerProviderStateMixin {
  static const _lasts = Duration(seconds: 3);

  /// Room for the controls, and for what the app says about the picture there.
  static const _top = 64.0;
  static const _edge = 12.0;

  /// How long an emoji stands there after the last time it came, where nothing floats.
  static const _stands = Duration(seconds: 10);

  final _floats = <_Float>[];

  /// In place of those where nothing may move: each emoji once, the newest at the end.
  final _tallies = <_Tally>[];
  bool _isStill = false;
  late final StreamSubscription<void> _listening;

  @override
  void initState() {
    super.initState();
    _listening = widget.news().listen(_hear);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isStill = MediaQuery.disableAnimationsOf(context);
    if (isStill == _isStill) return;
    _isStill = isStill;
    _clear();
  }

  @override
  void dispose() {
    unawaited(_listening.cancel());
    _clear();
    super.dispose();
  }

  void _clear() {
    for (final float in _floats) {
      float.rise.dispose();
    }
    _floats.clear();
    for (final tally in _tallies) {
      tally.untilGone?.cancel();
    }
    _tallies.clear();
  }

  void _hear(List<StreamReaction> all) =>
      setState(() => all.forEach(_isStill ? _count : _add));

  void _count(StreamReaction reaction) {
    var tally = _tallies
        .where((one) => _isSame(one.reaction, reaction))
        .firstOrNull;
    if (tally == null) {
      if (_tallies.length >= FloatingReactions.most) {
        _tallies.removeAt(0).untilGone?.cancel();
      }
      _tallies.add(tally = _Tally(reaction));
    }
    final counted = tally;
    counted
      ..count += reaction.count
      ..untilGone?.cancel()
      ..untilGone = Timer(
        _stands,
        () => setState(() => _tallies.remove(counted)),
      );
  }

  void _add(StreamReaction reaction) {
    final isFull = _floats.length >= FloatingReactions.most;
    // One that is about to go would take the number with it.
    final same = _floats
        .where(
          (one) => one.isLike(reaction) && (isFull || one.rise.value < 0.5),
        )
        .lastOrNull;
    if (same != null) {
      same.count += reaction.count;
      return;
    }
    if (isFull) return;
    final taken = {for (final one in _floats) one.slot};
    final slot = Iterable<int>.generate(FloatingReactions.most)
        .firstWhere((slot) => !taken.contains(slot));
    final rise = AnimationController(
      vsync: this,
      duration: _lasts,
      // Nothing floats at all where the person wants less motion.
      animationBehavior: AnimationBehavior.preserve,
    );
    final float = _Float(reaction, slot, rise);
    _floats.add(float);
    rise
      ..addStatusListener((status) {
        if (status.isCompleted) _remove(float);
      })
      ..forward();
  }

  void _remove(_Float float) {
    setState(() => _floats.remove(float));
    // It is still telling its listeners.
    scheduleMicrotask(float.rise.dispose);
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: LayoutBuilder(
        builder: (context, box) {
          final width = min(
            240.0,
            box.maxWidth * (widget.hasControls ? 0.4 : 0.8),
          );
          final height = widget.hasControls
              ? min(box.maxHeight * 0.6, box.maxHeight - _top - _edge)
              : box.maxHeight - 2 * _edge;
          if (width < 60 || height < 60) return const SizedBox.shrink();
          final size = height < 150 ? 18.0 : 28.0;
          // One with a number of one digit is about this wide.
          final lanes = max(1, width ~/ (size * 1.6 + 22));
          if (_isStill) return _line(size, lanes);
          return Align(
            alignment: Alignment.bottomRight,
            child: Padding(
              padding: const EdgeInsets.only(right: _edge, bottom: _edge),
              child: SizedBox(
                width: width,
                height: height,
                // Only this is painted again while they move, and not the picture.
                child: RepaintBoundary(
                  child: Flow(
                    delegate: _Rising([
                      for (final one in _floats) (one.slot, one.rise),
                    ], lanes: lanes),
                    children: [
                      for (final one in _floats)
                        _Reaction(
                          key: ObjectKey(one),
                          reaction: one.reaction,
                          count: one.count,
                          own: widget.own(),
                          size: size,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ),
  );

  /// The newest of them beside each other, as many as fit.
  Widget _line(double size, int most) => Align(
    alignment: Alignment.bottomRight,
    child: Padding(
      padding: const EdgeInsets.only(right: _edge, bottom: _edge),
      child: RepaintBoundary(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: _Rising._gap,
          children: [
            for (final one in _tallies.skip(max(0, _tallies.length - most)))
              Flexible(
                child: _Reaction(
                  key: ObjectKey(one),
                  reaction: one.reaction,
                  count: one.count,
                  own: widget.own(),
                  size: size,
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// How often an emoji came where nothing floats.
class _Tally {
  _Tally(this.reaction);

  final StreamReaction reaction;
  int count = 0;
  Timer? untilGone;
}

/// Moves them without laying anything out again.
class _Rising extends FlowDelegate {
  _Rising(this.floats, {required this.lanes})
    : super(repaint: Listenable.merge([for (final one in floats) one.$2]));

  final List<(int, Animation<double>)> floats;
  final int lanes;

  static const _gap = 4.0;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      constraints.loosen();

  @override
  void paintChildren(FlowPaintingContext context) {
    final lane = context.size.width / lanes;
    for (final (i, (slot, rise)) in floats.indexed) {
      final size = context.getChildSize(i)!;
      final left = lane * (slot % lanes) + (lane - size.width) / 2;
      // Those of a later row begin below the edge, and so come a moment later.
      final row = (slot ~/ lanes) * (size.height + _gap);
      final ground = context.size.height - size.height;
      final t = rise.value;
      context.paintChild(
        i,
        transform: Matrix4.translationValues(
          left.clamp(0, max(0, context.size.width - size.width)).toDouble(),
          (ground + row) * (1 - t),
          0,
        ),
        opacity: t < 0.6 ? 1 : (1 - t) / 0.4,
      );
    }
  }

  @override
  bool shouldRepaint(_Rising old) =>
      lanes != old.lanes || !listEquals(old.floats, floats);
}

class _Reaction extends StatelessWidget {
  const _Reaction({
    super.key,
    required this.reaction,
    required this.count,
    required this.own,
    required this.size,
  });

  final StreamReaction reaction;
  final int count;
  final EmojiList? own;
  final double size;

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
    maxScaleFactor: 1.3,
    child: DecoratedBox(
      // Readable over any picture.
      decoration: BoxDecoration(
        color: count > 1 ? const Color(0xB3000000) : null,
        borderRadius: BorderRadius.circular(size),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: count > 1 ? 8 : 0),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 5,
          children: [
            Flexible(
              child: switch (own?.byId[reaction.customId]) {
                final emoji? => EmojiPicture(emoji, size: size * 1.35),
                null => Text(
                  reaction.emoji,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: size, color: Colors.white),
                ),
              },
            ),
            if (count > 1)
              Text(
                '$count',
                style: TextStyle(
                  fontSize: size * 0.6,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
