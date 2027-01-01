import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../screens/call_places.dart';
import '../screens/parts.dart' show phoneWidth;
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../ui/phone_sheet.dart';
import 'file_list.dart' show sizeText;
import 'file_source.dart';
import 'line_link.dart';
import 'shown_text.dart';
import 'text_files.dart';
import 'text_preview.dart' show linesText;
import 'text_rows.dart';

/// Shows all of a text file, from [line] on if there is one.
Future<void> showTextPage(
  BuildContext context, {
  required FileSource api,
  required SharedFile file,
  required LineLink Function(SharedFile file, int line)? linkTo,
  required Widget save,
  int? line,
}) {
  final page = _TextWindow(
    page: _TextPage(
      api: api,
      file: file,
      linkTo: linkTo,
      save: save,
      line: line,
    ),
  );
  return CallPlaces.maybeOf(context) == null
      ? showDialog<void>(context: context, builder: (_) => page)
      : showCallWindow(context, page);
}

/// Fills the screen with [page]. On a phone the call's buttons stay below it.
class _TextWindow extends StatelessWidget {
  const _TextWindow({required this.page});

  final Widget page;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final isLow = size.height < 480;
    // Held sideways, a phone is wider than [phoneWidth].
    final isPhone =
        size.width < phoneWidth ||
        defaultTargetPlatform == TargetPlatform.android;
    final sheet = isPhone ? CallPlaces.maybeOf(context)?.sheet : null;
    // So that messages from below show in front of it, and not over the call.
    final body = ScaffoldMessenger(
      child: Scaffold(backgroundColor: context.palette.main, body: page),
    );
    return Dialog.fullscreen(
      backgroundColor: context.palette.main,
      child: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: sheet == null
                  ? body
                  : PhoneSheetPlace(sheet: sheet, child: body),
            ),
            if (sheet != null)
              CallBarBelow(isTyping: keyboard > 0, isLow: isLow),
          ],
        ),
      ),
    );
  }
}

class _TextPage extends StatefulWidget {
  const _TextPage({
    required this.api,
    required this.file,
    required this.linkTo,
    required this.save,
    required this.line,
  });

  final FileSource api;
  final SharedFile file;
  final LineLink Function(SharedFile file, int line)? linkTo;
  final Widget save;
  final int? line;

  @override
  State<_TextPage> createState() => _TextPageState();
}

class _TextPageState extends State<_TextPage> {
  SharedText? _text;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _text = loadedText(widget.api, widget.file.id);
    if (_text == null) unawaited(_load());
  }

  Future<void> _load() async {
    if (_problem != null) setState(() => _problem = null);
    String? problem;
    try {
      _text = await loadText(widget.api, widget.file);
      if (_text == null) problem = 'This can\'t be shown as text.';
    } on ApiException catch (error) {
      problem = error.message;
    }
    if (mounted) setState(() => _problem = problem);
  }

  Future<void> _copy(SharedText text) async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: text.copied));
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          text.isCut ? 'What you see here is copied.' : 'The text is copied.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = _text;
    return LayoutBuilder(
      builder: (context, box) => Column(
        children: [
          // With the keyboard open, a small phone needs the room for the search and the lines.
          if (box.maxHeight >= 240)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.file.name, overflow: TextOverflow.ellipsis),
                        Text(
                          [
                            sizeText(widget.file.size),
                            if (text != null) linesText(text),
                          ].join(', '),
                          style: TextStyle(fontSize: 14, color: palette.muted),
                        ),
                      ],
                    ),
                  ),
                  if (text != null)
                    IconButton(
                      tooltip: 'Copy',
                      icon: const Icon(Icons.copy_outlined),
                      onPressed: () => unawaited(_copy(text)),
                    ),
                  widget.save,
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
          if (box.maxHeight >= 240 && text != null && text.isCut)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'This is only the first ${sizeText(largestShownText)}. Save '
                  'the file to see the rest.',
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
              ),
            ),
          Expanded(
            key: const ValueKey('lines'),
            child: text != null
                ? _Lines(
                    lines: _onScreen(context, text),
                    line: widget.line,
                    onLink: widget.linkTo == null ? null : _copyLink,
                  )
                : Center(
                    child: _problem == null
                        ? const Text('Loading…')
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 12,
                            children: [
                              Text(_problem!),
                              OutlinedButton(
                                onPressed: () => unawaited(_load()),
                                child: const Text('Try again'),
                              ),
                            ],
                          ),
                  ),
          ),
        ],
      ),
    );
  }

  /// The lines without invites and addresses, for as long as streamer mode hides them.
  List<String>? _safe;

  List<String> _onScreen(BuildContext context, SharedText text) {
    if (!StreamerScope.hidesDetails(context)) {
      _safe = null;
      return text.lines;
    }
    return _safe ??= [
      for (final line in text.lines) StreamerScope.safeText(context, line),
    ];
  }

  Future<void> _copyLink(int line) async {
    final messenger = ScaffoldMessenger.of(context);
    final link = widget.linkTo!(widget.file, line);
    await Clipboard.setData(ClipboardData(text: '$link'));
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text('The link to line ${countText(line)} is copied.'),
        ),
      );
  }
}

/// Where a search found something.
typedef _Match = ({int line, int at});

/// The lines of a file with their numbers, and a search in them.
class _Lines extends StatefulWidget {
  const _Lines({required this.lines, required this.line, required this.onLink});

  final List<String> lines;

  /// The one to begin at, counted from 1.
  final int? line;

  /// Copies a link to a line. Null if there are none.
  final Future<void> Function(int line)? onLink;

  @override
  State<_Lines> createState() => _LinesState();
}

class _LinesState extends State<_Lines> {
  /// More say nothing, and a letter can be in a file a million times.
  static const _mostMatches = 10000;
  static const _style = TextStyle(
    fontFamily: Palette.codeFont,
    fontSize: 14,
    height: 1.5,
  );

  final _scroll = ScrollController();
  final _query = TextEditingController();
  final _searching = FocusNode();
  TextRows? _rows;
  int _columns = 0;
  double _rowHeight = 21;

  /// What a link or a search led to, counted from 0.
  int? _marked;
  RegExp? _pattern;
  List<_Match> _matches = const [];
  int _current = 0;

  /// What to bring on screen once it is laid out.
  _Match? _wanted;

  @override
  void initState() {
    super.initState();
    if (widget.line case final line? when line <= widget.lines.length) {
      _marked = line - 1;
      _wanted = (line: line - 1, at: 0);
    }
    _query.addListener(_onQuery);
  }

  @override
  void didUpdateWidget(_Lines old) {
    super.didUpdateWidget(old);
    if (identical(old.lines, widget.lines)) return;
    _rows = null;
    _search();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _query.dispose();
    _searching.dispose();
    super.dispose();
  }

  void _onQuery() {
    if (_query.text == (_pattern == null ? '' : _asked)) return;
    setState(() {
      _search();
      if (_matches.isNotEmpty) _show(_matches[_current]);
    });
  }

  String _asked = '';

  void _search() {
    _asked = _query.text;
    _current = 0;
    if (_asked.isEmpty) {
      _pattern = null;
      _matches = const [];
      return;
    }
    final pattern = _pattern = RegExp(
      RegExp.escape(_asked),
      caseSensitive: false,
      unicode: true,
    );
    final found = <_Match>[];
    for (final (line, text) in widget.lines.indexed) {
      for (final match in pattern.allMatches(text)) {
        found.add((line: line, at: match.start));
        if (found.length == _mostMatches) break;
      }
      if (found.length == _mostMatches) break;
    }
    _matches = found;
  }

  void _step(int by) {
    if (_matches.isEmpty) return;
    setState(() {
      _current = (_current + by) % _matches.length;
      _show(_matches[_current]);
    });
    _searching.requestFocus();
  }

  void _show(_Match place) {
    _marked = place.line;
    _wanted = place;
  }

  void _copyLink(int line) {
    setState(() => _marked = line);
    unawaited(widget.onLink!(line + 1));
  }

  void _scrollBy(double pages) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    _scroll.jumpTo(
      (position.pixels +
              (pages.abs() < 1
                  ? pages.sign * 3 * _rowHeight
                  : pages * (position.viewportDimension - 2 * _rowHeight)))
          .clamp(0, position.maxScrollExtent),
    );
  }

  /// Breaks the lines anew if [columns] or the height of a row is another now, and stays at the
  /// same line.
  void _lay(int columns, double rowHeight) {
    final before = _rows;
    if (before == null || columns != _columns || rowHeight != _rowHeight) {
      if (before != null && _wanted == null && _scroll.hasClients) {
        final top = min(_scroll.offset ~/ _rowHeight, before.length - 1);
        final place = (line: before.lineOf(top), at: before.startOf(top));
        _afterwards(() => _jumpTo(place, above: 0));
      }
      _columns = columns;
      _rowHeight = rowHeight;
      _rows = TextRows(widget.lines, columns);
    }
    if (_wanted case final wanted?) {
      _wanted = null;
      // Leaves room to see a little of what comes before.
      _afterwards(() => _jumpTo(wanted, above: 0.3));
    }
  }

  void _afterwards(VoidCallback what) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) what();
      });

  void _jumpTo(_Match place, {required double above}) {
    final position = _scroll.position;
    final top = _rows!.rowOf(place.line, at: place.at) * _rowHeight;
    final isInSight =
        above > 0 &&
        top >= position.pixels &&
        top + _rowHeight <= position.pixels + position.viewportDimension;
    if (isInSight) return;
    _scroll.jumpTo(
      (top -
              min(
                position.viewportDimension * above,
                max(0, position.viewportDimension - _rowHeight),
              ))
          .clamp(0, position.maxScrollExtent),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasKeyboard = defaultTargetPlatform != TargetPlatform.android;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _searching.requestFocus,
        const SingleActivator(LogicalKeyboardKey.pageDown): () => _scrollBy(1),
        const SingleActivator(LogicalKeyboardKey.pageUp): () => _scrollBy(-1),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            _scrollBy(0.1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            _scrollBy(-0.1),
      },
      child: LayoutBuilder(
        builder: (context, box) => Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight),
              child: SingleChildScrollView(
                child: _searchBar(context, takesFocus: hasKeyboard),
              ),
            ),
            Expanded(
              child: ColoredBox(
                color: context.palette.code,
                child: LayoutBuilder(builder: _list),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _searchBar(BuildContext context, {required bool takesFocus}) {
    final palette = context.palette;
    final marked = _marked;
    final field = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter): () => _step(1),
        const SingleActivator(LogicalKeyboardKey.enter, shift: true): () =>
            _step(-1),
      },
      child: TextField(
        controller: _query,
        focusNode: _searching,
        autofocus: takesFocus,
        textInputAction: TextInputAction.search,
        onSubmitted: takesFocus ? null : (_) => _step(1),
        decoration: const InputDecoration(
          hintText: 'Search in this file',
          prefixIcon: Icon(Icons.search),
        ),
      ),
    );
    final buttons = [
      if (_pattern != null) ...[
        Semantics(
          liveRegion: true,
          child: Text(
            _matches.isEmpty
                ? 'Not found'
                : '${countText(_current + 1)} of '
                      '${countText(_matches.length)}'
                      '${_matches.length == _mostMatches ? '+' : ''}',
            style: TextStyle(fontSize: 14, color: palette.muted),
          ),
        ),
        IconButton(
          tooltip: 'The one before',
          icon: const Icon(Icons.keyboard_arrow_up),
          onPressed: _matches.isEmpty ? null : () => _step(-1),
        ),
        IconButton(
          tooltip: 'The next one',
          icon: const Icon(Icons.keyboard_arrow_down),
          onPressed: _matches.isEmpty ? null : () => _step(1),
        ),
      ],
      // The numbers can't be reached with the keyboard.
      if (marked != null && widget.onLink != null)
        IconButton(
          tooltip: 'Copy a link to line ${countText(marked + 1)}',
          icon: const Icon(Icons.link),
          onPressed: () => _copyLink(marked),
        ),
    ];
    final isNarrow = MediaQuery.sizeOf(context).width < 600;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
      child: isNarrow
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                field,
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: buttons,
                ),
              ],
            )
          : Row(
              children: [
                Expanded(child: field),
                const SizedBox(width: 12),
                ...buttons,
              ],
            ),
    );
  }

  Widget _list(BuildContext context, BoxConstraints box) {
    final painter = TextPainter(
      text: TextSpan(text: '0' * 100, style: _style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final letter = painter.width / 100;
    final rowHeight = painter.height.ceilToDouble();
    painter.dispose();
    const gap = 12.0;
    final gutter = max(48.0, letter * '${widget.lines.length}'.length + 16);
    final width = box.maxWidth - gutter - 2 * gap;
    _lay(max(1, (width / letter).floor()), rowHeight);
    final rows = _rows!;
    return Scrollbar(
      controller: _scroll,
      child: ListView.builder(
        controller: _scroll,
        itemExtent: rowHeight,
        itemCount: rows.length,
        itemBuilder: (context, row) =>
            _row(context, rows, row, gutter: gutter, gap: gap),
      ),
    );
  }

  Widget _row(
    BuildContext context,
    TextRows rows,
    int row, {
    required double gutter,
    required double gap,
  }) {
    final palette = context.palette;
    final line = rows.lineOf(row);
    final number = Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Text(
          '${line + 1}',
          maxLines: 1,
          softWrap: false,
          style: _style.copyWith(color: palette.muted),
        ),
      ),
    );
    return ColoredBox(
      color: line == _marked
          ? palette.warning.withValues(alpha: 0.16)
          : Colors.transparent,
      // A letter with many marks would reach into the lines around it.
      child: ClipRect(
        child: Row(
          children: [
            SizedBox(
              width: gutter,
              child: !rows.startsLine(row)
                  ? null
                  : widget.onLink == null
                  ? number
                  : Semantics(
                      button: true,
                      label: 'Copy a link to line ${line + 1}',
                      excludeSemantics: true,
                      onTap: () => _copyLink(line),
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _copyLink(line),
                          child: number,
                        ),
                      ),
                    ),
            ),
            SizedBox(width: gap),
            Expanded(
              child: Text.rich(
                TextSpan(children: _spans(palette, rows, row)),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.visible,
                textDirection: TextDirection.ltr,
                style: _style.copyWith(color: palette.text),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The text of a row, with what the search found in it.
  List<TextSpan> _spans(Palette palette, TextRows rows, int row) {
    final pattern = _pattern;
    final text = rows.textOf(row);
    if (pattern == null) return [TextSpan(text: text)];
    final line = rows.lineOf(row);
    final whole = widget.lines[line];
    final start = rows.startOf(row);
    // What begins in the row before can end in this one.
    final from = max(0, start - _asked.length + 1);
    final to = min(whole.length, rows.endOf(row) + _asked.length - 1);
    final spans = <TextSpan>[];
    var at = 0;
    for (final match in pattern.allMatches(whole.substring(from, to))) {
      final first = (from + match.start - start).clamp(at, text.length);
      final last = (from + match.end - start).clamp(first, text.length);
      if (first == last) continue;
      final isCurrent =
          _matches.isNotEmpty &&
          _matches[_current] == (line: line, at: from + match.start);
      spans
        ..add(TextSpan(text: text.substring(at, first)))
        ..add(
          TextSpan(
            text: text.substring(first, last),
            style: TextStyle(
              backgroundColor: palette.warning.withValues(
                alpha: isCurrent ? 0.6 : 0.3,
              ),
            ),
          ),
        );
      at = last;
    }
    return spans..add(TextSpan(text: text.substring(at)));
  }
}
