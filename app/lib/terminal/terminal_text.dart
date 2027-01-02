import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../call/keys/terminals.dart';
import '../theme/palette.dart';
import 'terminal_screen.dart';

/// How large the characters of a terminal are.
@immutable
class TerminalFont {
  factory TerminalFont(double size) => _known[size] ??= TerminalFont._(size);

  TerminalFont._(this.size)
    : width = _measure('0' * 20, style(size)) / 20,
      height = (size * 1.3).roundToDouble();

  static final _known = <double, TerminalFont>{};

  final double size;
  final double width;
  final double height;

  /// Someone who shares could send new characters without end. This has to be more than a
  /// screen holds, which is 30,000, or every picture would measure all of them again.
  static const mostSpaces = 40000;
  @visibleForTesting
  int get spaceCount => _spaces.length + _marked.length;
  final _spaces = <(int, bool), double>{};
  final _marked = <(String, bool), double>{};

  static TextStyle style(double size, {bool bold = false}) => TextStyle(
    inherit: false,
    fontFamily: Palette.codeFont,
    fontFamilyFallback: const [
      // For lines and boxes, which our own font lacks.
      'DejaVu Sans Mono',
      'Cascadia Mono',
      'Consolas',
      'Noto Sans Mono',
      'monospace',
    ],
    fontSize: size,
    height: 1.3,
    fontWeight: bold ? FontWeight.bold : FontWeight.normal,
    textBaseline: TextBaseline.alphabetic,
    // Signs that become one would no longer stand in their columns.
    fontFeatures: const [
      FontFeature.disable('liga'),
      FontFeature.disable('calt'),
    ],
  );

  static double _measure(String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  /// What a character from another font needs after it, so that the next one stands in its
  /// own column.
  double spaceAfter(int rune, int columns, {required bool bold}) {
    if (_spaces[(rune, bold)] case final known?) return known;
    if (_spaces.length >= mostSpaces) _spaces.clear();
    return _spaces[(rune, bold)] =
        columns * width -
        _measure(String.fromCharCode(rune), style(size, bold: bold));
  }

  /// The same for a character with marks on it.
  double spaceAfterMarked(String text, int columns, {required bool bold}) {
    if (_marked[(text, bold)] case final known?) return known;
    if (_marked.length >= mostSpaces) _marked.clear();
    return _marked[(text, bold)] =
        columns * width - _measure(text, style(size, bold: bold));
  }
}

/// One row of a terminal, drawn exactly as [runs] says. See `Color::rgb` in
/// `app/terminal_part/picture`.
TextSpan spanOf(List<TerminalRun> runs, TerminalFont font) => TextSpan(
  style: TerminalFont.style(font.size),
  children: [
    for (final run in runs) ..._spansOf(run, font),
    // What someone copies has a line for each row. It gets no room of its own.
    const TextSpan(text: '\n'),
  ],
);

Iterable<TextSpan> _spansOf(TerminalRun run, TerminalFont font) sync* {
  final style = TerminalFont.style(font.size, bold: run.bold).copyWith(
    color: Color(0xff000000 | run.color),
    backgroundColor: run.behind == _behind
        ? null
        : Color(0xff000000 | run.behind),
    decoration: run.underlined ? TextDecoration.underline : null,
    decorationColor: Color(0xff000000 | run.color),
  );
  if (run.isMarked) {
    final space = font.spaceAfterMarked(run.text, run.columns, bold: run.bold);
    yield TextSpan(
      text: run.text,
      style: style.copyWith(letterSpacing: space),
    );
    return;
  }
  var plain = StringBuffer();
  TextSpan takePlain() {
    final span = TextSpan(text: '$plain', style: style);
    plain = StringBuffer();
    return span;
  }

  for (final rune in run.text.runes) {
    // Our own font has all of these, equally wide.
    if (rune >= 0x20 && rune < 0x7f && !run.isWide) {
      plain.writeCharCode(rune);
      continue;
    }
    if (plain.isNotEmpty) yield takePlain();
    final space = font.spaceAfter(rune, run.isWide ? 2 : 1, bold: run.bold);
    yield TextSpan(
      text: String.fromCharCode(rune),
      style: style.copyWith(letterSpacing: space),
    );
  }
  if (plain.isNotEmpty) yield takePlain();
}

final int _behind = terminalNormal.$2;

/// The color of normal text, and the one behind it, as `NORMAL_TEXT` and `NORMAL_BEHIND` in
/// `app/terminal_part/picture`. A test compares them.
const terminalNormal = (0xeaf3f0, 0x0c1113);

/// The text of a terminal, with the lines that left at the top above it. It can be marked and
/// copied, and nothing in it is a link.
class TerminalText extends StatefulWidget {
  const TerminalText({
    super.key,
    required this.screen,
    required this.font,
    this.hasKeyboard = false,
    this.onSelected,
    this.padding = const EdgeInsets.all(8),
  });

  final TerminalScreen screen;
  final TerminalFont font;

  /// Whether what the person types goes into it. Then its cursor is filled.
  final bool hasKeyboard;

  /// Gets the text that is marked, or null.
  final ValueChanged<String?>? onSelected;
  final EdgeInsets padding;

  @override
  State<TerminalText> createState() => TerminalTextState();
}

class TerminalTextState extends State<TerminalText> {
  final _down = ScrollController();
  final _across = ScrollController();

  /// Whether the view goes along with the cursor.
  bool _follows = true;
  int _lineCount = 0;
  double? _room;

  TerminalScreen get _screen => widget.screen;

  @override
  void initState() {
    super.initState();
    _lineCount = _screen.lineCount;
    _screen.addListener(_changed);
  }

  @override
  void didUpdateWidget(TerminalText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.screen != _screen) {
      oldWidget.screen.removeListener(_changed);
      _lineCount = _screen.lineCount;
      _screen.addListener(_changed);
    }
    if (oldWidget.font != widget.font) _followSoon();
  }

  @override
  void dispose() {
    _screen.removeListener(_changed);
    _down.dispose();
    _across.dispose();
    super.dispose();
  }

  void _changed() {
    final more = _screen.lineCount - _lineCount;
    _lineCount = _screen.lineCount;
    if (!_follows && _down.hasClients) {
      // The list counts from its end, and what the person reads must not move.
      _down.position.correctBy(more * widget.font.height);
    }
    setState(() {});
    _followSoon();
  }

  void _followSoon() {
    if (!_follows) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _follows) _follow();
    });
  }

  /// How far from the end the list has to be, so that the cursor is in view.
  double _place() {
    final cursor = _screen.cursor;
    if (cursor == null || !_down.hasClients) return 0;
    final rows = _screen.rows;
    final height = widget.font.height;
    final below = rows.length - 1 - cursor.row;
    final room = _down.position.viewportDimension;
    if ((below + 1) * height + widget.padding.vertical <= room) return 0;
    // Empty rows need no room, but those with text do.
    final isEmptyBelow = rows.skip(cursor.row + 1).every((row) => row.isEmpty);
    final place = isEmptyBelow ? below * height : (below + 1) * height - room;
    return place.clamp(0, _down.position.maxScrollExtent);
  }

  void _follow() {
    if (_down.hasClients) {
      final place = _place();
      if ((_down.offset - place).abs() > 0.5) _down.jumpTo(place);
    }
    final cursor = _screen.cursor;
    if (cursor == null || !_across.hasClients) return;
    final width = widget.font.width;
    final left = cursor.column * width;
    final position = _across.position;
    final right = left + width + widget.padding.horizontal;
    if (left < position.pixels) {
      _across.jumpTo(left.clamp(0, position.maxScrollExtent));
    } else if (right > position.pixels + position.viewportDimension) {
      _across.jumpTo(
        (right - position.viewportDimension).clamp(0, position.maxScrollExtent),
      );
    }
  }

  bool _onScroll(UserScrollNotification news) {
    if (news.metrics.axis != Axis.vertical) return false;
    // While it stands still again, look where the person left it.
    final isBack =
        news.direction == ScrollDirection.idle &&
        (_down.offset - _place()).abs() < widget.font.height / 2;
    final follows =
        isBack || (_follows && news.direction == ScrollDirection.idle);
    if (follows != _follows) setState(() => _follows = follows);
    return false;
  }

  /// Where the cursor is drawn, from the corner of this widget. Null if it is not in view.
  Rect? get cursorBox {
    final cursor = _screen.cursor;
    if (cursor == null || !_down.hasClients || !_across.hasClients) return null;
    final font = widget.font;
    final bottom = _down.position.viewportDimension + _down.offset;
    final below = _screen.rows.length - cursor.row;
    return Rect.fromLTWH(
      widget.padding.left + cursor.column * font.width - _across.offset,
      bottom - widget.padding.bottom - below * font.height,
      font.width,
      font.height,
    );
  }

  /// Moves the view by some lines, up if [lines] is positive.
  void scrollBy(int lines) {
    if (!_down.hasClients) return;
    final position = _down.position;
    final place = (_down.offset + lines * widget.font.height).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    _down.jumpTo(place);
    final follows = place - _place() < widget.font.height / 2;
    if (follows != _follows) setState(() => _follows = follows);
  }

  /// Goes along with the cursor again.
  void backToNow() {
    if (_follows) return;
    setState(() => _follows = true);
    _follow();
  }

  @override
  Widget build(BuildContext context) {
    final font = widget.font;
    final rows = _screen.rows;
    final lines = _screen.lines;
    final width =
        max(1, _screen.columns) * font.width + widget.padding.horizontal;
    return ColoredBox(
      color: Color(0xff000000 | terminalNormal.$2),
      child: LayoutBuilder(
        builder: (context, box) {
          if (_room != box.maxHeight) {
            _room = box.maxHeight;
            _followSoon();
          }
          return Stack(
            fit: StackFit.expand,
            children: [
              SelectionArea(
                onSelectionChanged: (content) {
                  final text = content?.plainText;
                  widget.onSelected?.call(
                    text == null || text.trim().isEmpty ? null : text,
                  );
                },
                contextMenuBuilder: (context, state) =>
                    AdaptiveTextSelectionToolbar.buttonItems(
                      anchors: state.contextMenuAnchors,
                      // Nothing that would give the text to other apps.
                      buttonItems: [
                        for (final item in state.contextMenuButtonItems)
                          if (item.type == ContextMenuButtonType.copy ||
                              item.type == ContextMenuButtonType.selectAll)
                            item,
                      ],
                    ),
                child: Scrollbar(
                  controller: _across,
                  child: SingleChildScrollView(
                    controller: _across,
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: max(width, box.maxWidth),
                      child: NotificationListener<UserScrollNotification>(
                        onNotification: _onScroll,
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: ListView.builder(
                            controller: _down,
                            reverse: true,
                            shrinkWrap: true,
                            padding: widget.padding,
                            // With `itemExtent`, it would not notice that there are more.
                            itemExtentBuilder: (_, _) => font.height,
                            itemCount: rows.length + lines.length,
                            itemBuilder: (context, fromEnd) {
                              final row = rows.length - 1 - fromEnd;
                              if (row >= 0) {
                                return _Row(
                                  runs: rows[row],
                                  font: font,
                                  cursor: _screen.cursor?.row == row
                                      ? _screen.cursor!.column
                                      : null,
                                  isFilled: widget.hasKeyboard,
                                );
                              }
                              final line = lines[lines.length + row];
                              return line == null
                                  ? _MissingLines(font: font)
                                  : _Row(runs: line, font: font);
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (!_follows)
                Align(
                  alignment: Alignment.bottomRight,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: FilledButton.icon(
                      onPressed: backToNow,
                      icon: const Icon(Icons.keyboard_arrow_down),
                      label: const Text('Back to now'),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.runs,
    required this.font,
    this.cursor,
    this.isFilled = false,
  });

  final List<TerminalRun> runs;
  final TerminalFont font;

  /// The column of the cursor, if it is in this row.
  final int? cursor;
  final bool isFilled;

  @override
  Widget build(BuildContext context) {
    final text = Text.rich(
      spanOf(runs, font),
      softWrap: false,
      overflow: TextOverflow.clip,
      textDirection: TextDirection.ltr,
      // The size is chosen for the terminal itself.
      textScaler: TextScaler.noScaling,
    );
    final cursor = this.cursor;
    return ClipRect(
      child: cursor == null
          ? text
          : CustomPaint(
              foregroundPainter: _Cursor(
                Rect.fromLTWH(cursor * font.width, 0, font.width, font.height),
                isFilled: isFilled,
              ),
              child: text,
            ),
    );
  }
}

class _Cursor extends CustomPainter {
  const _Cursor(this.place, {required this.isFilled});

  final Rect place;
  final bool isFilled;

  @override
  void paint(Canvas canvas, Size size) {
    const colour = Color(0xff000000 | 0xeaf3f0);
    if (isFilled) {
      // The character below stays readable.
      canvas.drawRect(
        place,
        Paint()
          ..color = const Color(0xffffffff)
          ..blendMode = BlendMode.difference,
      );
    } else {
      canvas.drawRect(
        place.deflate(0.5),
        Paint()
          ..color = colour
          ..style = PaintingStyle.stroke,
      );
    }
  }

  @override
  bool shouldRepaint(_Cursor old) =>
      old.place != place || old.isFilled != isFilled;
}

/// Drawn by the app, so it is no part of what someone copies.
class _MissingLines extends StatelessWidget {
  const _MissingLines({required this.font});

  final TerminalFont font;

  @override
  Widget build(BuildContext context) => SelectionContainer.disabled(
    child: Row(
      spacing: font.width,
      children: [
        const SizedBox(width: 48, child: Divider(color: Color(0xff9fb0ae))),
        Text(
          'Lines are missing here',
          style: TextStyle(
            fontSize: min(font.size, 15),
            height: 1,
            color: const Color(0xff9fb0ae),
          ),
        ),
        const SizedBox(width: 48, child: Divider(color: Color(0xff9fb0ae))),
      ],
    ),
  );
}
