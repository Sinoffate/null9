import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/parts.dart' show phoneWidth;
import '../theme/palette.dart';
import 'table_text.dart';

/// Copies [rows] for a spreadsheet, and says so.
Future<void> copyAsTable(
  ScaffoldMessengerState messenger,
  List<List<String>> rows,
) async {
  final (:text, :marked) = forSpreadsheet(rows);
  await Clipboard.setData(ClipboardData(text: text));
  messenger.showSnackBar(
    SnackBar(
      content: Text(switch (marked) {
        0 => 'The table is copied.',
        1 =>
          'The table is copied. 1 cell begins like a formula and got a mark in '
              'front, so that nothing calculates by itself.',
        _ =>
          'The table is copied. $marked cells begin like a formula and got a '
              'mark in front, so that nothing calculates by itself.',
      }),
    ),
  );
}

/// Rows and columns with a heading. A press on a heading sorts them, only on this screen.
class TableView extends StatefulWidget {
  const TableView({
    super.key,
    required this.words,
    required this.cell,
    this.maySort = true,
  });

  /// What each cell says, without its formatting. The first row is the heading.
  final List<List<String>> words;

  /// Shows a cell, by its place in [words].
  final Widget Function(int row, int column) cell;

  /// Whether it can be sorted and copied. A preview can't.
  final bool maySort;

  @override
  State<TableView> createState() => _TableViewState();
}

class _TableViewState extends State<TableView> {
  final _scroll = ScrollController();
  final _table = GlobalKey();
  late final _copying = _CellsDelegate(_table);

  /// The column that it is sorted by, and whether the highest comes first.
  ({int column, bool isDown})? _sorted;

  /// The places of the rows in [TableView.words] as they are shown, without the heading.
  late List<int> _order;
  late List<NumberStyle?> _numbers;
  bool _isPointedAt = false;
  bool _hasFocus = false;
  bool _isWide = false;

  List<List<String>> get _words => widget.words;
  static bool get _isTouch => defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(TableView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.words;
    if (old.length != _words.length ||
        _words.indexed.any((row) => !listEquals(row.$2, old[row.$1]))) {
      if ((_sorted?.column ?? 0) >= _words.first.length) _sorted = null;
      _read();
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _copying.dispose();
    super.dispose();
  }

  Iterable<String> _column(int column) =>
      _words.skip(1).map((row) => row[column]);

  void _read() {
    _numbers = [
      for (var column = 0; column < _words.first.length; column++)
        styleOfNumbers(_column(column)),
    ];
    _sort();
  }

  void _sort() {
    _order = switch (_sorted) {
      (:final column, :final isDown) => [
        for (final place in sortedPlaces(
          _column(column).toList(),
          isDown: isDown,
        ))
          place + 1,
      ],
      null => [for (var row = 1; row < _words.length; row++) row],
    };
  }

  /// What a press on a heading does next. Numbers start with the highest, and words with A.
  ({int column, bool isDown})? _after(int column) {
    final startsDown = _numbers[column] != null;
    return switch (_sorted) {
      (column: final now, :final isDown) when now == column =>
        isDown == startsDown ? (column: column, isDown: !isDown) : null,
      _ => (column: column, isDown: startsDown),
    };
  }

  void _show(({int column, bool isDown})? sorted) => setState(() {
    _sorted = sorted;
    _sort();
  });

  String _nameOf(int column) => _words.first[column].isEmpty
      ? 'column ${column + 1}'
      : _words.first[column];

  String _way(({int column, bool isDown}) sorted) =>
      _numbers[sorted.column] != null
      ? sorted.isDown
            ? 'the highest first'
            : 'the lowest first'
      : sorted.isDown
      ? 'from Z to A'
      : 'from A to Z';

  void _move(double by) {
    final position = _scroll.position;
    unawaited(
      _scroll.animateTo(
        clampDouble(position.pixels + by, 0, position.maxScrollExtent),
        duration: MediaQuery.disableAnimationsOf(context)
            ? const Duration(milliseconds: 1)
            : const Duration(milliseconds: 120),
        curve: Curves.easeOut,
      ),
    );
  }

  static const _sides = 14.0;

  Widget _cell(int row, int column) => TableCell(
    child: Semantics(
      container: true,
      // Not every screen reader says it by itself.
      label: _words.first[column],
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: _sides,
          vertical: context.palette.smallGap + 3,
        ),
        child: Align(
          alignment: _numbers[column] != null
              ? Alignment.centerRight
              : Alignment.centerLeft,
          widthFactor: 1,
          heightFactor: 1,
          child: widget.cell(row, column),
        ),
      ),
    ),
  );

  Widget _heading(int column) {
    final isNumber = _numbers[column] != null;
    final sorted = _sorted?.column == column ? _sorted : null;
    final words = DefaultTextStyle.merge(
      style: const TextStyle(fontWeight: FontWeight.bold),
      child: widget.cell(0, column),
    );
    final inside = Container(
      constraints: BoxConstraints(minHeight: _isTouch ? 48 : 38),
      padding: const EdgeInsets.symmetric(horizontal: _sides, vertical: 6),
      child: Row(
        mainAxisAlignment: isNumber
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        spacing: 6,
        children: [
          Flexible(child: words),
          if (sorted != null)
            Icon(
              sorted.isDown ? Icons.expand_more : Icons.expand_less,
              size: 18,
            ),
        ],
      ),
    );
    if (!widget.maySort) {
      return TableCell(
        child: Semantics(role: SemanticsRole.columnHeader, child: inside),
      );
    }
    final next = _after(column);
    return TableCell(
      child: Semantics(
        role: SemanticsRole.columnHeader,
        child: Tooltip(
          message: next == null
              ? 'As it was sent'
              : 'Sort by ${_nameOf(column)}, ${_way(next)}',
          excludeFromSemantics: true,
          // Holding a finger on it selects words, as in the rest of the message.
          triggerMode: TooltipTriggerMode.manual,
          child: Semantics(
            button: true,
            value: sorted == null ? null : 'sorted, ${_way(sorted)}',
            child: InkWell(onTap: () => _show(next), child: inside),
          ),
        ),
      ),
    );
  }

  Widget _grid(BuildContext context) {
    final palette = context.palette;
    final width = MediaQuery.sizeOf(context).width;
    final isPinned = width < phoneWidth;
    final room = MediaQuery.textScalerOf(context).scale(1);
    TableColumnWidth upTo(double most) =>
        MinColumnWidth(const IntrinsicColumnWidth(), FixedColumnWidth(most));
    return _PinnedTable(
      key: _table,
      scroll: _scroll,
      isPinned: isPinned,
      background: palette.main,
      headBackground: palette.panel,
      headLine: palette.muted,
      border: TableBorder(horizontalInside: BorderSide(color: palette.line)),
      defaultColumnWidth: upTo(min(320 * room, width * 0.7)),
      columnWidths: {if (isPinned) 0: upTo(width / 3)},
      children: [
        TableRow(
          children: [
            for (var column = 0; column < _words.first.length; column++)
              _heading(column),
          ],
        ),
        for (final row in _order)
          TableRow(
            key: ValueKey(row),
            children: [
              for (var column = 0; column < _words.first.length; column++)
                _cell(row, column),
            ],
          ),
      ],
    );
  }

  Widget _scrolling(BuildContext context) {
    final palette = context.palette;
    final grid = _grid(context);
    final inside = NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) {
        final isWide = notification.metrics.maxScrollExtent > 0;
        if (isWide != _isWide) setState(() => _isWide = isWide);
        return true;
      },
      child: NotificationListener<ScrollNotification>(
        // The list of messages must not take it for its own.
        onNotification: (_) => true,
        child: SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          physics: const ClampingScrollPhysics(),
          // So that the bar covers no row.
          padding: EdgeInsets.only(bottom: _isWide && !_isTouch ? 10 : 0),
          child: SelectionContainer.maybeOf(context) == null
              ? grid
              : SelectionContainer(delegate: _copying, child: grid),
        ),
      ),
    );
    return Container(
      decoration: BoxDecoration(
        color: palette.main,
        borderRadius: palette.corners,
      ),
      foregroundDecoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: CallbackShortcuts(
          bindings: {
            if (_isWide) ...{
              const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                  _move(-80),
              const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                  _move(80),
            },
          },
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(scrollbars: false),
            child: _isTouch
                ? inside
                : Scrollbar(
                    controller: _scroll,
                    thumbVisibility: _isWide,
                    child: inside,
                  ),
          ),
        ),
      ),
    );
  }

  Widget _link(String text, VoidCallback onPressed) => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: context.palette.muted,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      minimumSize: Size(48, _isTouch ? 48 : 26),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    onPressed: onPressed,
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.normal,
        decoration: TextDecoration.underline,
      ),
    ),
  );

  void _copy() => unawaited(
    copyAsTable(ScaffoldMessenger.of(context), [
      _words.first,
      for (final row in _order) _words[row],
    ]),
  );

  /// What stands below the table.
  Widget? _below(BuildContext context) {
    final style = TextStyle(fontSize: 14, color: context.palette.muted);
    final sorted = _sorted;
    if (_isTouch) {
      if (!_isWide && sorted == null) return null;
      return Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (sorted != null) ...[
            Text('Sorted by ${_nameOf(sorted.column)}', style: style),
            _link('As it was sent', () => _show(null)),
          ] else
            Text('Swipe sideways. The first column stays.', style: style),
        ],
      );
    }
    // It keeps its room, or the messages would jump under the pointer.
    return Visibility(
      visible: sorted != null || _isPointedAt || _hasFocus,
      maintainSize: true,
      maintainState: true,
      maintainAnimation: true,
      child: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (sorted != null) ...[
            Text(
              'Sorted by ${_nameOf(sorted.column)}, only for you',
              style: style,
            ),
            _link('As it was sent', () => _show(null)),
          ],
          _link('Copy as a table', _copy),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final table = _scrolling(context);
    if (!widget.maySort) return table;
    return MouseRegion(
      onEnter: (_) => setState(() => _isPointedAt = true),
      onExit: (_) => setState(() => _isPointedAt = false),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: [
            table,
            if (_below(context) case final below?)
              // Nobody wants to copy it.
              SelectionContainer.disabled(child: below),
          ],
        ),
      ),
    );
  }
}

/// Copies what is selected in a table as rows with tabs.
class _CellsDelegate extends StaticSelectionContainerDelegate {
  _CellsDelegate(this._table);

  final GlobalKey _table;

  @override
  SelectedContent? getSelectedContent() {
    final table = _table.currentContext?.findRenderObject();
    if (table is! _RenderPinnedTable) return super.getSelectedContent();
    final cells = <(int, int), String>{};
    table.unpinnedWhile(() {
      for (final part in selectables) {
        final text = part.getSelectedContent()?.plainText ?? '';
        if (text.isEmpty) continue;
        final at = table.placeOf(
          MatrixUtils.transformRect(
            part.getTransformTo(table),
            part.boundingBoxes.first,
          ).center,
        );
        cells.update(at, (before) => '$before $text', ifAbsent: () => text);
      }
    });
    if (cells.isEmpty) return null;
    if (cells.length == 1) {
      return SelectedContent(plainText: cells.values.single);
    }
    final rows = [for (final (row, _) in cells.keys) row];
    final columns = [for (final (_, column) in cells.keys) column];
    final grid = [
      for (var row = rows.reduce(min); row <= rows.reduce(max); row++)
        [
          for (
            var column = columns.reduce(min);
            column <= columns.reduce(max);
            column++
          )
            cells[(row, column)] ?? '',
        ],
    ];
    return SelectedContent(plainText: forSpreadsheet(grid).text);
  }
}

/// A table in something that scrolls sideways. Its first column can stay in sight.
class _PinnedTable extends Table {
  _PinnedTable({
    super.key,
    required this.scroll,
    required this.isPinned,
    required this.background,
    required this.headBackground,
    required this.headLine,
    required super.border,
    required super.defaultColumnWidth,
    required super.columnWidths,
    required super.children,
  }) : super(
         textDirection: TextDirection.ltr,
         defaultVerticalAlignment: TableCellVerticalAlignment.middle,
       );

  final ScrollController scroll;
  final bool isPinned;
  final Color background;
  final Color headBackground;
  final Color headLine;

  @override
  RenderTable createRenderObject(BuildContext context) => _update(
    _RenderPinnedTable(
      scroll,
      columns: children.first.children.length,
      rows: children.length,
      columnWidths: columnWidths,
      defaultColumnWidth: defaultColumnWidth,
      textDirection: textDirection!,
      border: border,
      defaultVerticalAlignment: defaultVerticalAlignment,
    ),
  );

  @override
  void updateRenderObject(BuildContext context, RenderTable renderObject) {
    super.updateRenderObject(context, renderObject);
    _update(renderObject as _RenderPinnedTable);
  }

  _RenderPinnedTable _update(_RenderPinnedTable table) => table
    ..isPinned = isPinned
    ..background = background
    ..headBackground = headBackground
    ..headLine = headLine
    ..markNeedsPaint();
}

class _RenderPinnedTable extends RenderTable {
  _RenderPinnedTable(
    this._scroll, {
    required int super.columns,
    required int super.rows,
    required super.columnWidths,
    required super.defaultColumnWidth,
    required super.textDirection,
    required super.border,
    required super.defaultVerticalAlignment,
  });

  final ScrollController _scroll;
  bool isPinned = false;
  Color background = Colors.transparent;
  Color headBackground = Colors.transparent;
  Color headLine = Colors.transparent;
  bool _isUnpinned = false;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _scroll.addListener(_onScroll);
  }

  @override
  void detach() {
    _scroll.removeListener(_onScroll);
    super.detach();
  }

  void _onScroll() {
    if (!isPinned) return;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  static Offset _offsetOf(RenderBox cell) =>
      (cell.parentData! as BoxParentData).offset;

  static bool _isFirst(RenderObject cell) =>
      (cell.parentData! as TableCellParentData).x == 0;

  /// How far the first column moved, so that it stays where it was on screen.
  double get _shift {
    if (!isPinned || _isUnpinned || !_scroll.hasClients) return 0;
    final most = size.width - row(0).first.size.width;
    return clampDouble(_scroll.offset, 0, max(0, most));
  }

  /// Runs [body] as if nothing was pinned.
  void unpinnedWhile(VoidCallback body) {
    _isUnpinned = true;
    try {
      body();
    } finally {
      _isUnpinned = false;
    }
  }

  /// The row and the column at [place], while nothing is pinned.
  (int, int) placeOf(Offset place) {
    var at = rows - 1;
    while (at > 0 && getRowBox(at).top > place.dy) {
      at--;
    }
    final lefts = [for (final cell in row(0)) _offsetOf(cell).dx];
    return (at, max(0, lefts.lastIndexWhere((left) => left <= place.dx)));
  }

  @override
  void applyPaintTransform(RenderObject child, Matrix4 transform) {
    super.applyPaintTransform(child, transform);
    if (_isFirst(child)) transform.translateByDouble(_shift, 0, 0, 1);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final shift = _shift;
    if (shift == 0) return super.hitTestChildren(result, position: position);
    final width = row(0).first.size.width;
    final isOnFirst = position.dx >= shift && position.dx < shift + width;
    if (!isOnFirst) return super.hitTestChildren(result, position: position);
    for (final cell in column(0)) {
      final isHit = result.addWithPaintOffset(
        offset: _offsetOf(cell).translate(shift, 0),
        position: position,
        hitTest: (result, at) => cell.hitTest(result, position: at),
      );
      if (isHit) return true;
    }
    return false;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final shift = _shift;
    final tops = [for (var at = 0; at < rows; at++) getRowBox(at)];
    void fill(double left, double width) {
      for (final (at, box) in tops.indexed) {
        context.canvas.drawRect(
          Rect.fromLTWH(left, box.top, width, box.height).shift(offset),
          Paint()..color = at == 0 ? headBackground : background,
        );
      }
    }

    fill(0, size.width);
    for (var at = 0; at < rows; at++) {
      for (final cell in row(at).skip(1)) {
        context.paintChild(cell, offset + _offsetOf(cell));
      }
    }
    final first = row(0).first.size.width;
    // Over those that move below it.
    if (shift > 0) fill(shift, first);
    for (final cell in column(0)) {
      context.paintChild(cell, offset + _offsetOf(cell).translate(shift, 0));
    }
    final line = Paint()..strokeWidth = 1;
    final canvas = context.canvas;
    for (final (at, box) in tops.indexed.skip(1)) {
      final from = offset + box.topLeft;
      canvas.drawLine(
        from,
        from.translate(size.width, 0),
        line..color = at == 1 ? headLine : border!.horizontalInside.color,
      );
    }
    if (shift > 0) {
      final top = offset.translate(shift + first, 0);
      canvas.drawLine(
        top,
        top.translate(0, size.height),
        line..color = headLine,
      );
    }
  }
}
