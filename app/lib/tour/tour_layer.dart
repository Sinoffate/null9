import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'tour.dart';

const _margin = 8.0;

/// Between the card and the line around what it points at.
const _gap = 10.0;
const _line = 4.0;

/// Shows the [tour] above [child], which can be used meanwhile. It has no part that moves.
class TourLayer extends StatefulWidget {
  const TourLayer({
    super.key,
    required this.tour,
    required this.mayShow,
    required this.isPhone,
    required this.has,
    required this.onTestMicrophone,
    required this.child,
  });

  final Tour tour;

  /// Whether the channels of a server are on screen, and no call goes on. Null while they
  /// load, which is not the person's doing.
  final bool? mayShow;
  final bool isPhone;

  /// Whether this person may do what the note is about.
  final bool Function(TourStop stop) has;
  final VoidCallback onTestMicrophone;
  final Widget child;

  @override
  State<TourLayer> createState() => _TourLayerState();
}

class _TourLayerState extends State<TourLayer> {
  final _next = FocusNode(debugLabel: 'Next note of the tour');
  final _card = GlobalKey();

  /// What had the keyboard before the card did.
  FocusNode? _before;

  /// Whether a note is on screen, and what it points at. In an interface without the usual
  /// places it points at nothing.
  bool _isShown = false;
  Rect? _target;
  TourStop? _toldOf;

  /// The last one that the list was scrolled to.
  TourStop? _broughtUp;
  bool _looks = false;

  Tour get _tour => widget.tour;

  @override
  void initState() {
    super.initState();
    _tour.addListener(_onTour);
    _lookLater();
  }

  @override
  void didUpdateWidget(TourLayer old) {
    super.didUpdateWidget(old);
    if (old.tour == widget.tour) return;
    old.tour.removeListener(_onTour);
    _tour.addListener(_onTour);
    _lookLater();
  }

  @override
  void dispose() {
    _tour.removeListener(_onTour);
    _next.dispose();
    super.dispose();
  }

  void _onTour() {
    if (!_tour.hasBegun) _broughtUp = null;
    setState(() {});
    _lookLater();
  }

  /// Looks after each frame where things are, while there is something to show. This asks for
  /// no frame itself.
  void _lookLater() {
    if (_looks || !_tour.isOn) return;
    _looks = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _looks = false;
      if (!mounted) return;
      _look();
      _lookLater();
    });
  }

  void _look() {
    if (!_tour.isOn) return _hide();
    final box = context.findRenderObject();
    final isInFront = ModalRoute.isCurrentOf(context) ?? true;
    if (widget.mayShow == null || box is! RenderBox) return _hide();
    if (!widget.mayShow! || !isInFront) {
      // Whoever opens something or joins a call did not skip the rest.
      final wasShown = _isShown;
      final isList = _target == null;
      _hide();
      if (wasShown) isList ? _tour.end() : _tour.next();
      return;
    }
    // An edge bar can be too narrow for any words.
    if (box.size.width < 240 || box.size.height < 200) return _hide();
    final hasPlaces = _tour.placeOf(TourStop.settings) != null;
    // Some of them load a little later than the channels.
    if (_tour.at == 0) {
      final stops = [
        for (final stop in TourStop.values)
          if (widget.has(stop) && (!hasPlaces || _tour.placeOf(stop) != null))
            stop,
      ];
      if (!listEquals(stops, _tour.stops)) return _tour.begin(stops);
    }
    if (!hasPlaces) return _show(null);
    final stop = _tour.stop!;
    final place = _tour.placeOf(stop);
    if (place == null) return _hide();
    // Only once, or nobody could scroll away from it.
    if (_broughtUp != stop) {
      _broughtUp = stop;
      if (!_isInSight(place, isWhole: true)) {
        _hide();
        unawaited(Scrollable.ensureVisible(place, alignment: 0.3));
        // A list that is at its end already does not move, and asks for none.
        return WidgetsBinding.instance.scheduleFrame();
      }
    }
    _isInSight(place) ? _show(_rectOf(place, box)) : _hide();
  }

  static Rect _rectOf(BuildContext place, RenderBox within) {
    final box = place.findRenderObject()! as RenderBox;
    return MatrixUtils.transformRect(
      box.getTransformTo(within),
      Offset.zero & box.size,
    );
  }

  /// Whether the list around it, if there is one, was not scrolled away from it. Half of it
  /// is enough, unless it [isWhole].
  static bool _isInSight(BuildContext place, {bool isWhole = false}) {
    final box = place.findRenderObject()! as RenderBox;
    final view = RenderAbstractViewport.maybeOf(box);
    if (view is! RenderBox) return true;
    final within = view as RenderBox;
    final rect = _rectOf(place, within);
    if (isWhole) return rect.top >= 0 && rect.bottom <= within.size.height;
    return (Offset.zero & within.size).contains(rect.center);
  }

  void _show(Rect? target) {
    final stop = _tour.stop!;
    final isNew = !_isShown || _toldOf != stop;
    if (!isNew && target == _target) return;
    setState(() {
      _isShown = true;
      _target = target;
      _toldOf = stop;
    });
    if (!isNew) return;
    final n = _tour.at + 1, all = _tour.stops.length;
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        target == null
            ? [for (final stop in _tour.stops) _words(stop)].join(' ')
            : '$n of $all. ${stop.title}. ${_words(stop)}',
        Directionality.of(context),
      ),
    );
    if (_isTyping) return;
    final now = FocusManager.instance.primaryFocus;
    if (now != _next) _before = now;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _isShown) _next.requestFocus();
    });
  }

  /// An empty box for messages has the keyboard as soon as it opens.
  static bool get _isTyping {
    final text = FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<EditableText>();
    return text != null && text.controller.text.isNotEmpty;
  }

  bool get _hasKeyboard {
    final card = _card.currentContext;
    final now = FocusManager.instance.primaryFocus?.context;
    if (card == null || now == null) return false;
    var isInside = false;
    now.visitAncestorElements((one) => !(isInside = one == card));
    return isInside;
  }

  void _hide() {
    if (!_isShown) return;
    // Another page or window takes it for itself.
    if (_hasKeyboard && (ModalRoute.isCurrentOf(context) ?? true)) {
      final before = _before;
      if (before != null && before.context != null && before.canRequestFocus) {
        before.requestFocus();
      } else {
        _next.unfocus();
      }
    }
    _before = null;
    setState(() {
      _isShown = false;
      _target = null;
    });
  }

  String _words(TourStop stop) =>
      stop.words(isPhone: widget.isPhone, isList: _target == null);

  @override
  Widget build(BuildContext context) {
    // So that it is looked at again once a window in front of this closes.
    ModalRoute.isCurrentOf(context);
    final palette = context.palette;
    final target = _target;
    final isShown = _isShown && _tour.stop != null;
    final onList = _tour.stop != TourStop.write || widget.isPhone;
    final colour = onList ? palette.listAccent : palette.warning;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (isShown && target != null)
          Positioned.fromRect(
            rect: target.inflate(_line / 2),
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: colour, width: 2),
                  borderRadius: palette.corners,
                ),
              ),
            ),
          ),
        if (isShown)
          Positioned.fill(
            child: CustomMultiChildLayout(
              delegate: _BesideTarget(
                target?.inflate(_line),
                MediaQuery.paddingOf(context) + const EdgeInsets.all(_margin),
                min(
                  target == null ? 420 : 300,
                  300 * MediaQuery.textScalerOf(context).scale(1),
                ).toDouble(),
              ),
              children: [
                if (target != null)
                  LayoutId(
                    id: _Part.arrow,
                    child: IgnorePointer(
                      child: Transform.rotate(
                        angle: pi / 4,
                        child: ColoredBox(color: colour),
                      ),
                    ),
                  ),
                LayoutId(
                  id: _Part.card,
                  child: CallbackShortcuts(
                    key: _card,
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.escape):
                          _tour.end,
                    },
                    child: FocusTraversalGroup(child: _note(palette, colour)),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _note(Palette palette, Color colour) {
    final stop = _tour.stop!;
    final isList = _target == null;
    final isLast = isList || _tour.isLast;
    Widget sentence(TourStop stop) =>
        Text(_words(stop), style: TextStyle(fontSize: 15, color: palette.text));
    Widget title(String text) =>
        Semantics(header: true, child: Text(text, style: palette.heading(18)));
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Tour',
      child: Material(
        color: palette.panel,
        clipBehavior: Clip.antiAlias,
        elevation: 6,
        shape: RoundedRectangleBorder(
          borderRadius: palette.corners,
          side: BorderSide(color: colour, width: 2),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              if (isList) ...[
                title('Where things are'),
                for (final stop in _tour.stops) sentence(stop),
              ] else ...[
                Text(
                  '${_tour.at + 1} of ${_tour.stops.length}',
                  style: TextStyle(fontSize: 13, color: palette.muted),
                ),
                title(stop.title),
                sentence(stop),
              ],
              if (_tour.stops.contains(TourStop.talk) &&
                  (isList || stop == TourStop.talk))
                OutlinedButton(
                  onPressed: widget.onTestMicrophone,
                  child: const Text('Test your microphone'),
                ),
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: isLast
                      ? WrapAlignment.end
                      : WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (!isLast)
                      TextButton(
                        onPressed: _tour.end,
                        child: const Text('Skip'),
                      ),
                    FilledButton(
                      focusNode: _next,
                      onPressed: isLast ? _tour.end : _tour.next,
                      child: Text(isLast ? 'Done' : 'Next'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _Part { arrow, card }

/// Puts the card where it never covers what it points at, and in the middle without that.
class _BesideTarget extends MultiChildLayoutDelegate {
  _BesideTarget(this.target, this.edges, this.width);

  final Rect? target;
  final EdgeInsets edges;
  final double width;

  static const _arrow = 14.0;

  @override
  void performLayout(Size size) {
    final room = edges.deflateRect(Offset.zero & size);
    final width = min(this.width, room.width);
    final target = this.target;
    if (target == null) {
      final card = layoutChild(
        _Part.card,
        BoxConstraints(
          minWidth: width,
          maxWidth: width,
          maxHeight: room.height,
        ),
      );
      return positionChild(_Part.card, room.center - card.center(Offset.zero));
    }
    final above = target.top - _gap - room.top;
    final below = room.bottom - target.bottom - _gap;
    final right = room.right - target.right - _gap;
    final left = target.left - _gap - room.left;
    // What stands at an edge of the window has its card below or above it.
    final isBeside =
        max(left, right) >= width &&
        target.center.dy > room.top + 48 &&
        target.center.dy < room.bottom - 48;
    final card = layoutChild(
      _Part.card,
      BoxConstraints(
        minWidth: width,
        maxWidth: width,
        maxHeight: isBeside ? room.height : max(0, max(above, below)),
      ),
    );
    double within(double at, double length, double from, double to) =>
        at.clamp(from, max(from, to - length));
    final Offset place, tip;
    if (isBeside) {
      final isRight = right >= width;
      final top = within(
        target.center.dy - 32,
        card.height,
        room.top,
        room.bottom,
      );
      place = Offset(
        isRight ? target.right + _gap : target.left - _gap - width,
        top,
      );
      tip = Offset(
        isRight ? place.dx : place.dx + width,
        target.center.dy.clamp(top + _arrow, top + card.height - _arrow),
      );
    } else {
      final isBelow = below >= card.height;
      // A wide target has it near its start.
      final middle = min(target.center.dx, target.left + 80);
      final start = within(middle - width / 2, width, room.left, room.right);
      place = Offset(
        start,
        isBelow ? target.bottom + _gap : target.top - _gap - card.height,
      );
      tip = Offset(
        middle.clamp(start + _arrow, start + width - _arrow),
        isBelow ? place.dy : place.dy + card.height,
      );
    }
    positionChild(_Part.card, place);
    layoutChild(_Part.arrow, BoxConstraints.tight(const Size.square(_arrow)));
    positionChild(_Part.arrow, tip - const Offset(_arrow / 2, _arrow / 2));
  }

  @override
  bool shouldRelayout(_BesideTarget old) =>
      old.target != target || old.edges != edges || old.width != width;
}

/// Starts the tour again, but not during a call.
class TourAgain extends StatelessWidget {
  const TourAgain({super.key, required this.isInCall, required this.onStart});

  final bool isInCall;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      Semantics(
        header: true,
        child: Text('New here?', style: Theme.of(context).textTheme.titleLarge),
      ),
      const Text('A few notes show you where to talk, write and share.'),
      OutlinedButton(
        onPressed: isInCall ? null : onStart,
        child: const Text('Show the tour'),
      ),
      if (isInCall) const Text('You can see it when your call has ended.'),
    ],
  );
}
