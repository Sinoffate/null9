import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'markup.dart';
import 'spoilers.dart';

/// Which spoilers of one message are open.
class OpenSpoilers extends ChangeNotifier {
  final _open = <Spoiler>{};

  bool contains(Spoiler spoiler) => _open.contains(spoiler);

  void toggle(Spoiler spoiler) {
    if (!_open.remove(spoiler)) _open.add(spoiler);
    notifyListeners();
  }
}

/// A spoiler in a paragraph: which characters of it, and whether they can be read.
typedef SpoilerPlace = ({Spoiler spoiler, TextRange range, bool isOpen});

/// A paragraph with covers over its [places]. A cover is exactly as large as the text under
/// it, so that nothing moves when it opens.
class SpoilerText extends StatefulWidget {
  const SpoilerText({
    super.key,
    required this.text,
    required this.places,
    required this.onToggle,
  });

  /// Has to leave out what is covered from what a screen reader gets.
  final InlineSpan text;
  final List<SpoilerPlace> places;
  final void Function(Spoiler spoiler) onToggle;

  @override
  State<SpoilerText> createState() => _SpoilerTextState();
}

class _SpoilerTextState extends State<SpoilerText> {
  final _text = GlobalKey();
  late final _copying = _SpoilerCopying(
    () => _text.currentContext?.findRenderObject() as RenderParagraph?,
    () => [
      for (final place in widget.places)
        if (!place.isOpen) place.range,
    ],
  );
  Spoiler? _focused;

  @override
  void dispose() {
    _copying.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final canSelect = SelectionContainer.maybeOf(context) != null;
    final text = Builder(
      builder: (context) => MouseRegion(
        cursor: canSelect ? SystemMouseCursors.text : MouseCursor.defer,
        child: RichText(
          key: _text,
          text: TextSpan(
            style: DefaultTextStyle.of(context).style,
            children: [widget.text],
          ),
          textScaler: MediaQuery.textScalerOf(context),
          selectionRegistrar: SelectionContainer.maybeOf(context),
          selectionColor:
              DefaultSelectionStyle.of(context).selectionColor ??
              DefaultSelectionStyle.defaultColor,
        ),
      ),
    );
    return _Covers(
      covers: [
        for (final (:spoiler, :range, :isOpen) in widget.places)
          (
            range: range,
            isOpen: isOpen,
            color: isOpen ? palette.openSpoiler : palette.spoiler,
            border: spoiler == _focused ? palette.warning : null,
          ),
      ],
      corner: palette.corners.topLeft * 0.5,
      children: [
        if (canSelect)
          SelectionContainer(delegate: _copying, child: text)
        else
          text,
        for (final (:spoiler, range: _, :isOpen) in widget.places)
          SpoilerCover(
            key: ObjectKey(spoiler),
            isOpen: isOpen,
            onToggle: () => widget.onToggle(spoiler),
            onFocus: (isFocused) => setState(() {
              if (isFocused) {
                _focused = spoiler;
              } else if (_focused == spoiler) {
                _focused = null;
              }
            }),
          ),
      ],
    );
  }
}

/// What someone presses to see a spoiler, or to cover it again. It draws nothing itself.
class SpoilerCover extends StatelessWidget {
  const SpoilerCover({
    super.key,
    required this.isOpen,
    required this.onToggle,
    required this.onFocus,
  });

  final bool isOpen;
  final VoidCallback onToggle;

  /// Hears when the keyboard gets here, which has to show.
  final ValueChanged<bool> onFocus;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: isOpen ? 'Press to cover it again' : 'Spoiler. Press to show',
    triggerMode: TooltipTriggerMode.manual,
    excludeFromSemantics: true,
    child: Semantics(
      button: true,
      label: isOpen ? 'Cover the spoiler' : 'Spoiler, hidden',
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: onFocus,
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              onToggle();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onToggle,
          child: const SizedBox.expand(),
        ),
      ),
    ),
  );
}

/// Anything else in a spoiler, such as a block of code.
class SpoilerBlock extends StatefulWidget {
  const SpoilerBlock({
    super.key,
    required this.isOpen,
    required this.onToggle,
    required this.child,
  });

  final bool isOpen;
  final VoidCallback onToggle;
  final Widget child;

  @override
  State<SpoilerBlock> createState() => _SpoilerBlockState();
}

class _SpoilerBlockState extends State<SpoilerBlock> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Stack(
      children: [
        UnderCover(isCovered: !widget.isOpen, child: widget.child),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: widget.isOpen ? null : palette.spoiler,
              border: _isFocused
                  ? Border.all(color: palette.warning, width: 2)
                  : null,
              borderRadius: palette.corners,
            ),
            child: SpoilerCover(
              isOpen: widget.isOpen,
              onToggle: widget.onToggle,
              onFocus: (isFocused) => setState(() => _isFocused = isFocused),
            ),
          ),
        ),
      ],
    );
  }
}

/// Keeps the place of [child] without showing it to anyone, nor to a screen reader or the
/// clipboard.
class UnderCover extends StatelessWidget {
  const UnderCover({super.key, required this.isCovered, required this.child});

  final bool isCovered;
  final Widget child;

  @override
  Widget build(BuildContext context) => isCovered
      ? Visibility(
          visible: false,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: SelectionContainer.disabled(child: child),
        )
      : child;
}

/// Gives "[Spoiler]" for the covered part of a selection.
class _SpoilerCopying extends StaticSelectionContainerDelegate {
  _SpoilerCopying(this.paragraph, this.covered);

  final RenderParagraph? Function() paragraph;
  final List<TextRange> Function() covered;

  @override
  SelectedContent? getSelectedContent() {
    final text = StringBuffer();
    // A time in the middle splits a spoiler in two.
    TextRange? last;
    for (final part in selectables) {
      final selected = part.getSelectedContent()?.plainText;
      if (selected == null) continue;
      final range = part.getSelection();
      if (range == null ||
          !(paragraph()?.selectableBelongsToParagraph(part) ?? false)) {
        text.write(selected);
        continue;
      }
      final start = min(range.startOffset, range.endOffset);
      final end = start + selected.length;
      var done = start;
      for (final hidden in covered()) {
        final from = max(hidden.start, start), to = min(hidden.end, end);
        if (from >= to) continue;
        text.write(selected.substring(done - start, from - start));
        if (hidden != last) text.write(hiddenSpoiler);
        last = hidden;
        done = to;
      }
      text.write(selected.substring(done - start));
    }
    return text.isEmpty ? null : SelectedContent(plainText: '$text');
  }
}

typedef _Cover = ({TextRange range, bool isOpen, Color color, Color? border});

/// Lays each cover over its part of the first child, which holds one text.
class _Covers extends MultiChildRenderObjectWidget {
  const _Covers({
    required this.covers,
    required this.corner,
    required super.children,
  });

  final List<_Cover> covers;
  final Radius corner;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderCovers(covers, corner);

  @override
  void updateRenderObject(BuildContext context, _RenderCovers renderObject) =>
      renderObject
        ..covers = covers
        ..corner = corner;
}

class _CoverData extends ContainerBoxParentData<RenderBox> {
  /// Where it is, line by line, from the corner of the text.
  List<Rect> boxes = const [];
}

class _RenderCovers extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _CoverData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _CoverData> {
  _RenderCovers(this._covers, this._corner);

  List<_Cover> _covers;
  set covers(List<_Cover> value) {
    _covers = value;
    markNeedsLayout();
  }

  Radius _corner;
  set corner(Radius value) {
    if (value == _corner) return;
    _corner = value;
    markNeedsPaint();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _CoverData) child.parentData = _CoverData();
  }

  RenderBox get _text => firstChild!;

  Iterable<(_Cover, RenderBox, _CoverData)> get _each sync* {
    var child = childAfter(_text);
    for (final cover in _covers) {
      yield (cover, child!, child.parentData! as _CoverData);
      child = childAfter(child);
    }
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      _text.getMinIntrinsicWidth(height);

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _text.getMaxIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) =>
      _text.getMinIntrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _text.getMaxIntrinsicHeight(width);

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _text.getDryLayout(constraints);

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      defaultComputeDistanceToFirstActualBaseline(baseline);

  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) => _text.getDryBaseline(constraints, baseline);

  static RenderParagraph _paragraphIn(RenderObject object) {
    if (object is RenderParagraph) return object;
    late RenderObject only;
    object.visitChildren((child) => only = child);
    return _paragraphIn(only);
  }

  @override
  void performLayout() {
    _text.layout(constraints, parentUsesSize: true);
    size = _text.size;
    final paragraph = _paragraphIn(_text);
    for (final (cover, child, data) in _each) {
      final lines = <Rect>[];
      for (final box in paragraph.getBoxesForSelection(
        TextSelection(
          baseOffset: cover.range.start,
          extentOffset: cover.range.end,
        ),
        boxHeightStyle: ui.BoxHeightStyle.max,
      )) {
        final rect = box.toRect();
        if (rect.width <= 0) continue;
        // The parts of a line each have a box, by their style.
        if (lines.lastOrNull case final last?
            when rect.center.dy < last.bottom && rect.center.dy > last.top) {
          lines.last = last.expandToInclude(rect);
        } else {
          lines.add(rect);
        }
      }
      data.boxes = lines;
      final all = lines.isEmpty
          ? Rect.zero
          : lines.reduce((all, line) => all.expandToInclude(line));
      child.layout(BoxConstraints.tight(all.size));
      data.offset = all.topLeft;
    }
  }

  void _paintBoxes(Canvas canvas, Offset offset, {required bool isOpen}) {
    for (final (cover, _, data) in _each) {
      if (cover.isOpen != isOpen) continue;
      for (final box in data.boxes) {
        final shape = RRect.fromRectAndRadius(box.shift(offset), _corner);
        canvas.drawRRect(shape, Paint()..color = cover.color);
        if (cover.border case final color?) {
          canvas.drawRRect(
            shape.deflate(1),
            Paint()
              ..color = color
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2,
          );
        }
      }
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    _paintBoxes(context.canvas, offset, isOpen: true);
    context.paintChild(_text, offset);
    _paintBoxes(context.canvas, offset, isOpen: false);
    for (final (_, child, data) in _each) {
      context.paintChild(child, offset + data.offset);
    }
  }

  bool _hitCovers(
    BoxHitTestResult result,
    Offset position, {
    required bool isOpen,
  }) {
    for (final (cover, child, data) in _each) {
      if (cover.isOpen == isOpen &&
          data.boxes.any((box) => box.contains(position))) {
        return result.addWithPaintOffset(
          offset: data.offset,
          position: position,
          hitTest: (result, at) => child.hitTest(result, position: at),
        );
      }
    }
    return false;
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (_hitCovers(result, position, isOpen: false)) return true;
    // A link in an open spoiler comes first, and gets the press.
    final hitsText = _text.hitTest(result, position: position);
    return _hitCovers(result, position, isOpen: true) || hitsText;
  }
}
