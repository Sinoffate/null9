import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../screens/parts.dart' show phoneWidth;
import '../state/session.dart';
import '../theme/palette.dart';
import 'counter_words.dart';
import 'counters_scope.dart';

/// The picture of a stream in [child], with the counter that the person who streams put on
/// it. Each app draws it, so it is never part of the picture.
class CounterOnStream extends StatelessWidget {
  const CounterOnStream({
    super.key,
    required this.session,
    required this.channelId,
    required this.streamId,
    required this.child,
  });

  final Session session;
  final String channelId;

  /// Null while the picture is covered, or if the server doesn't know it as a stream.
  final String? streamId;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([session, session.streams, session.counters]),
    builder: (context, _) {
      final id = streamId;
      final stream = id == null ? null : session.streams.find(id);
      final shown = stream?.streamCounter;
      final isOffered = shown != null && session.hasCountersIn(channelId);
      return CountersUpToDate(
        session: session,
        channelId: isOffered ? channelId : null,
        child: CounterOver(
          counter: isOffered ? session.counters.onStream(stream!) : null,
          corner: shown?.corner ?? CounterCorner.topRight,
          onHide: () => session.counters.setHiddenOn(id!, isHidden: true),
          child: child,
        ),
      );
    },
  );
}

/// [counter] at one [corner] of [child].
class CounterOver extends StatefulWidget {
  const CounterOver({
    super.key,
    required this.counter,
    required this.corner,
    required this.onHide,
    required this.child,
  });

  /// Null for none.
  final Counter? counter;
  final CounterCorner corner;

  /// Takes it away for this person only.
  final VoidCallback onHide;
  final Widget child;

  @override
  State<CounterOver> createState() => _CounterOverState();
}

class _CounterOverState extends State<CounterOver> {
  /// Below this width, it would cover too much.
  static const _least = 320.0;

  /// Room for the controls and for what the app says about a picture.
  static const _controls = 56.0;

  bool _isPointerHere = false;
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    // A phone has no pointer. It has a switch below the picture.
    final isPhone = MediaQuery.sizeOf(context).width < phoneWidth;
    return MouseRegion(
      opaque: false,
      onEnter: (_) => setState(() => _isPointerHere = true),
      onExit: (_) => setState(() => _isPointerHere = false),
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (widget.counter case final counter?)
            LayoutBuilder(
              builder: (context, box) {
                if (box.maxWidth < _least) return const SizedBox.shrink();
                final size = (box.maxWidth / 48).clamp(14.0, 22.0);
                final edge = size * 0.7;
                final isTop =
                    widget.corner == CounterCorner.topLeft ||
                    widget.corner == CounterCorner.topRight;
                return Align(
                  alignment: switch (widget.corner) {
                    CounterCorner.topLeft => Alignment.topLeft,
                    CounterCorner.topRight => Alignment.topRight,
                    CounterCorner.bottomLeft => Alignment.bottomLeft,
                    CounterCorner.bottomRight => Alignment.bottomRight,
                  },
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      edge,
                      isTop ? max(edge, _controls) : edge,
                      edge,
                      edge,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: box.maxWidth * 0.6),
                      child: CounterChip(
                        counter: counter,
                        size: size,
                        onHide: isPhone ? null : widget.onHide,
                        showsHide: _isPointerHere || _isFocused,
                        onFocus: (isFocused) =>
                            setState(() => _isFocused = isFocused),
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// The name and the number, readable over any picture.
class CounterChip extends StatelessWidget {
  const CounterChip({
    super.key,
    required this.counter,
    required this.size,
    this.onHide,
    this.showsHide = false,
    this.onFocus,
  });

  final Counter counter;

  /// That of the name.
  final double size;

  /// Null where something else hides it.
  final VoidCallback? onHide;

  /// Whether the button for that can be seen. It can always be reached by keyboard.
  final bool showsHide;
  final ValueChanged<bool>? onFocus;

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
    maxScaleFactor: 1.3,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xCC000000),
        borderRadius: context.palette.corners,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: size * 0.7,
          vertical: size * 0.35,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Semantics(
                label: '${counterName(context, counter)}, ${counter.number}',
                excludeSemantics: true,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: size * 0.6,
                  children: [
                    Flexible(
                      child: Text(
                        counterName(context, counter),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: size, color: Colors.white),
                      ),
                    ),
                    Text(
                      '${counter.number}',
                      style: TextStyle(
                        fontSize: size * 1.4,
                        fontWeight: FontWeight.bold,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (onHide case final hide?)
              Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onFocusChange: onFocus,
                child: Opacity(
                  opacity: showsHide ? 1 : 0,
                  alwaysIncludeSemantics: true,
                  child: IconButton(
                    tooltip: 'Hide the counter',
                    color: Colors.white,
                    iconSize: size * 0.9,
                    constraints: BoxConstraints.tightFor(
                      width: size * 1.8,
                      height: size * 1.8,
                    ),
                    padding: EdgeInsets.zero,
                    style: IconButton.styleFrom(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.visibility_off_outlined),
                    onPressed: hide,
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Brings a counter back that this person hid. Nothing while it is there.
class ShowCounterButton extends StatelessWidget {
  const ShowCounterButton({
    super.key,
    required this.session,
    required this.stream,
  });

  final Session session;
  final Message stream;

  /// Whether the person hid a counter of [stream] that is still there.
  static bool isNeeded(Session session, Message stream) =>
      session.hasCountersIn(stream.channelId) &&
      session.counters.isHiddenOn(stream.id) &&
      session.counters.putOn(stream) != null;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Show the counter',
    icon: const Icon(counterIcon),
    onPressed: () => session.counters.setHiddenOn(stream.id, isHidden: false),
  );
}

/// The same for a phone, which has no pointer to find a button with.
class CounterSwitch extends StatelessWidget {
  const CounterSwitch({super.key, required this.session, required this.stream});

  final Session session;
  final Message stream;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.counters,
    builder: (context, _) =>
        !session.hasCountersIn(stream.channelId) ||
            session.counters.putOn(stream) == null
        ? const SizedBox.shrink()
        : SwitchListTile(
            title: const Text('Show the counter on this stream'),
            subtitle: const Text('Only you decide this for yourself'),
            value: !session.counters.isHiddenOn(stream.id),
            onChanged: (isShown) =>
                session.counters.setHiddenOn(stream.id, isHidden: !isShown),
          ),
  );
}
