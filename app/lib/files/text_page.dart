import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../screens/call_places.dart';
import '../screens/menu_parts.dart';
import '../screens/parts.dart' show hasLargeText, phoneWidth, windowTitle;
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../ui/phone_sheet.dart';
import 'file_list.dart' show sizeText;
import 'file_source.dart';
import 'line_link.dart';
import 'marked_text.dart';
import 'shown_text.dart';
import 'text_files.dart';
import 'text_preview.dart' show CopyTextButton, linesText;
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

/// A window with [page]. On a phone it fills the screen, above the call's buttons.
class _TextWindow extends StatefulWidget {
  const _TextWindow({required this.page});

  final Widget page;

  @override
  State<_TextWindow> createState() => _TextWindowState();
}

class _TextWindowState extends State<_TextWindow> {
  /// Keeps what is on the page when the window gets as narrow as a phone.
  final _page = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final palette = context.palette;
    // So that messages from below show in front of it, and not over the call.
    final page = ScaffoldMessenger(
      key: _page,
      child: Scaffold(backgroundColor: palette.panel, body: widget.page),
    );
    // Held sideways, a phone is wider than [phoneWidth].
    final isPhone =
        size.width < phoneWidth ||
        defaultTargetPlatform == TargetPlatform.android;
    if (!isPhone) {
      return Dialog(
        clipBehavior: Clip.antiAlias,
        child: SizedBox(width: 1000, height: 900, child: page),
      );
    }
    final sheet = CallPlaces.maybeOf(context)?.sheet;
    return Dialog.fullscreen(
      backgroundColor: palette.panel,
      child: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: sheet == null
                  ? page
                  : PhoneSheetPlace(sheet: sheet, child: page),
            ),
            if (sheet != null)
              CallBarBelow(
                isTyping: MediaQuery.viewInsetsOf(context).bottom > 0,
                isLow: size.height < 480,
              ),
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

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = _text;
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.file.name,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        Text(
          [
            ?(text == null ? null : linesText(text)),
            sizeText(widget.file.size),
          ].join(', '),
          style: TextStyle(fontSize: 14, color: palette.muted),
        ),
      ],
    );
    final isPhone = defaultTargetPlatform == TargetPlatform.android;
    final close = IconButton(
      tooltip: isPhone ? 'Back' : 'Close',
      icon: Icon(isPhone ? Icons.arrow_back : Icons.close),
      onPressed: () => Navigator.pop(context),
    );
    final buttons = [widget.save, if (!isPhone) close];
    if (text != null) {
      return _Lines(
        text: text,
        lines: _onScreen(context, text),
        line: widget.line,
        onLink: widget.linkTo == null ? null : _copyLink,
        title: title,
        actions: [
          CopyTextButton(text, of: widget.file.name),
          ...buttons,
        ],
        back: isPhone ? close : null,
      );
    }
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(isPhone ? 8 : 20, 8, 8, 8),
          child: Row(
            children: [
              if (isPhone) close,
              Expanded(child: title),
              ...buttons,
            ],
          ),
        ),
        Expanded(
          child: Center(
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

  Future<void> _copyLink(int line) => Clipboard.setData(
    ClipboardData(text: '${widget.linkTo!(widget.file, line)}'),
  );
}

/// Where a search found something.
typedef _Match = ({int line, int at});

/// The lines of a file with their numbers, and a search in them.
class _Lines extends StatefulWidget {
  const _Lines({
    required this.text,
    required this.lines,
    required this.line,
    required this.onLink,
    required this.title,
    required this.actions,
    this.back,
  });

  final SharedText text;

  /// As they are on screen, which can hide more than [text] does.
  final List<String> lines;

  /// The one to begin at, counted from 1.
  final int? line;

  /// Copies a link to a line. Null if there are none.
  final Future<void> Function(int line)? onLink;
  final Widget title;

  /// What can be done with all of it, as buttons.
  final List<Widget> actions;

  /// Leaves the page on a phone.
  final Widget? back;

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

  /// A longer row takes too long to lay out.
  static const _longestRow = 2000;
  static const _gap = 12.0;

  final _scroll = ScrollController();
  final _across = ScrollController();
  final _field = GlobalKey();
  final _query = TextEditingController();
  final _searching = FocusNode();

  /// Has the keys while nobody types.
  final _keys = FocusNode();
  TextRows? _rows;
  int _columns = 0;
  double _rowHeight = 21;
  double _letter = 8;
  double _gutter = 48;

  /// Whether long lines go on below, and not to the side.
  bool _breaks = false;

  /// Whose link was copied last, counted from 0.
  int? _copied;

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
    _across.dispose();
    _query.dispose();
    _searching.dispose();
    _keys.dispose();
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

  Future<void> _copyLink(int line) async {
    setState(() => _marked = line);
    await widget.onLink!(line + 1);
    if (mounted) setState(() => _copied = line);
  }

  void _say(String words) => ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(words)));

  /// Goes from line to line, from the one that is marked or the first on screen.
  void _stepLine(int by) {
    final rows = _rows;
    if (rows == null || !_scroll.hasClients) return;
    final top = (_scroll.offset / _rowHeight).ceil().clamp(0, rows.length - 1);
    final line = switch (_marked) {
      final marked? => (marked + by).clamp(0, widget.lines.length - 1),
      null => rows.lineOf(top),
    };
    setState(() => _marked = line);
    _jumpTo((line: line, at: 0), above: null);
    final text = widget.lines[line];
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        'line ${countText(line + 1)}, '
        '${text.length > 300 ? String.fromCharCodes(text.runes.take(300)) : text}',
        TextDirection.ltr,
      ),
    );
  }

  Future<void> _goToLine() async {
    final line = await showDialog<int>(
      context: context,
      builder: (_) => _GoToLine(last: widget.lines.length),
    );
    if (line == null || !mounted) return;
    setState(() => _show((line: line - 1, at: 0)));
  }

  /// A phone has no pointer that could show what a press on a number does.
  void _openLine(int line) {
    setState(() => _marked = line);
    // What the last press said would lie over the sheet.
    ScaffoldMessenger.of(context).clearSnackBars();
    Scaffold.of(context).showBottomSheet(
      backgroundColor: context.palette.panel,
      shape: Border(top: BorderSide(color: context.palette.line)),
      (context) => _LineSheet(
        line: line + 1,
        text: widget.lines[line],
        onLink: widget.onLink == null
            ? null
            : () {
                unawaited(_copyLink(line));
                _say('The link to line ${countText(line + 1)} is copied.');
              },
        onCopy: () {
          unawaited(
            Clipboard.setData(
              ClipboardData(text: widget.text.copiedLine(line)),
            ),
          );
          _say('Line ${countText(line + 1)} is copied.');
        },
      ),
    );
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

  /// Leaves [above] of the height over the place. With null, it scrolls no further than needed.
  void _jumpTo(_Match place, {required double? above}) {
    final rows = _rows!;
    final row = rows.rowOf(place.line, at: place.at);
    _jumpAcross(place.at - rows.startOf(row));
    final position = _scroll.position;
    final top = row * _rowHeight;
    final most = max(0.0, position.viewportDimension - _rowHeight);
    final isInSight = top >= position.pixels && top <= position.pixels + most;
    if (isInSight && above != 0) return;
    final over = above == null
        ? (top < position.pixels ? 0.0 : most)
        : min(position.viewportDimension * above, most);
    _scroll.jumpTo((top - over).clamp(0, position.maxScrollExtent));
  }

  void _jumpAcross(int letters) {
    if (!_across.hasClients) return;
    final position = _across.position;
    final left = letters * _letter;
    final room = position.viewportDimension - _gutter - 2 * _gap;
    if (left >= position.pixels &&
        left + 10 * _letter <= position.pixels + room) {
      return;
    }
    _across.jumpTo((left - room * 0.3).clamp(0, position.maxScrollExtent));
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.keyF, control: true):
          _searching.requestFocus,
      const SingleActivator(LogicalKeyboardKey.keyG, control: true): () =>
          unawaited(_goToLine()),
      const SingleActivator(LogicalKeyboardKey.pageDown): () => _scrollBy(1),
      const SingleActivator(LogicalKeyboardKey.pageUp): () => _scrollBy(-1),
      const SingleActivator(LogicalKeyboardKey.arrowDown): () => _stepLine(1),
      const SingleActivator(LogicalKeyboardKey.arrowUp): () => _stepLine(-1),
    },
    child: Focus(
      focusNode: _keys,
      child: LayoutBuilder(
        builder: (context, box) {
          // With the keyboard open, a small phone needs the room for the search and the lines.
          final isTight = box.maxHeight < 240;
          return Column(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: box.maxHeight),
                child: SingleChildScrollView(
                  child: _header(
                    context,
                    isWide: box.maxWidth >= 700 && !hasLargeText(context),
                    isTight: isTight,
                    isStacked: box.maxWidth < 600 && hasLargeText(context),
                  ),
                ),
              ),
              Expanded(
                child: ColoredBox(
                  color: context.palette.code,
                  child: LayoutBuilder(builder: _list),
                ),
              ),
              if (!isTight) ...[
                if (widget.text.isCut) _cutNote(context),
                if (!_isPhone && widget.onLink != null)
                  if (_marked case final marked?) _lineBar(context, marked),
              ],
            ],
          );
        },
      ),
    ),
  );

  static bool get _isPhone => defaultTargetPlatform == TargetPlatform.android;

  Widget _cutNote(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
    child: Align(
      alignment: Alignment.centerLeft,
      child: Text(
        'This is only the first ${sizeText(largestShownText)}, and the search '
        'looks only through this part. Save the file to see the rest.',
        style: TextStyle(fontSize: 14, color: context.palette.muted),
      ),
    ),
  );

  Widget _lineBar(BuildContext context, int marked) {
    final number = countText(marked + 1);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 12, 8),
      child: Row(
        spacing: 12,
        children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                _copied == marked
                    ? 'Link to line $number copied'
                    : 'Line $number',
              ),
            ),
          ),
          OutlinedButton.icon(
            onPressed: () => unawaited(_copyLink(marked)),
            icon: const Icon(Icons.link),
            label: const Text('Copy a link'),
          ),
        ],
      ),
    );
  }

  Widget _header(
    BuildContext context, {
    required bool isWide,
    required bool isTight,
    required bool isStacked,
  }) {
    final palette = context.palette;
    final count = _pattern == null
        ? null
        : Semantics(
            liveRegion: true,
            child: Text(
              _matches.isEmpty
                  ? 'Nothing found'
                  : '${countText(_current + 1)} of '
                        '${countText(_matches.length)}'
                        '${_matches.length == _mostMatches ? '+' : ''}',
              style: TextStyle(fontSize: 14, color: palette.muted),
            ),
          );
    final field = CallbackShortcuts(
      key: _field,
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter): () => _step(1),
        const SingleActivator(LogicalKeyboardKey.enter, shift: true): () =>
            _step(-1),
      },
      child: TextField(
        controller: _query,
        focusNode: _searching,
        autofocus: !_isPhone,
        onTapOutside: _isPhone ? null : (_) => _keys.requestFocus(),
        textInputAction: TextInputAction.search,
        onSubmitted: _isPhone ? (_) => _step(1) : null,
        decoration: InputDecoration(
          hintText: 'Search in this file',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: count == null || isStacked
              ? null
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: count,
                ),
          suffixIconConstraints: const BoxConstraints(),
        ),
      ),
    );
    final arrows = [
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
    ];
    final actions = [
      IconButton(
        tooltip: 'Break long lines',
        isSelected: _breaks,
        color: _breaks ? palette.warning : null,
        // A ground too, for whoever can't tell the colour apart.
        style: _breaks
            ? IconButton.styleFrom(backgroundColor: palette.line)
            : null,
        icon: const Icon(Icons.wrap_text),
        onPressed: () => setState(() => _breaks = !_breaks),
      ),
      ...widget.actions,
    ];
    return Padding(
      padding: widget.back == null
          ? const EdgeInsets.fromLTRB(20, 14, 12, 14)
          : const EdgeInsets.all(8),
      child: isWide
          ? Row(
              children: [
                ?widget.back,
                Expanded(child: widget.title),
                const SizedBox(width: 12),
                SizedBox(width: 300, child: field),
                const SizedBox(width: 4),
                ...arrows,
                ...actions,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!isTight)
                  Row(
                    children: [
                      ?widget.back,
                      Expanded(child: widget.title),
                      ...actions,
                    ],
                  ),
                Row(
                  children: [
                    Expanded(child: field),
                    if (!isStacked) ...arrows,
                  ],
                ),
                if (isStacked && count != null)
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [count, ...arrows],
                  ),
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
    _letter = painter.width / 100;
    final rowHeight = painter.height.ceilToDouble();
    painter.dispose();
    _gutter = max(48, _letter * countText(widget.lines.length).length + 16);
    final room = box.maxWidth - _gutter - 2 * _gap;
    _lay(_breaks ? max(1, (room / _letter).floor()) : _longestRow, rowHeight);
    final rows = _rows!;
    final width = _breaks
        ? box.maxWidth
        : max(box.maxWidth, _gutter + 2 * _gap + rows.widest * _letter);
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      // This one stays at the edge while the lines move to the side.
      child: Scrollbar(
        controller: _scroll,
        notificationPredicate: (scroll) => scroll.depth == 1,
        child: Scrollbar(
          controller: _across,
          child: SingleChildScrollView(
            controller: _across,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: width,
              child: ListView.builder(
                controller: _scroll,
                itemExtent: rowHeight,
                itemCount: rows.length,
                itemBuilder: (context, row) => _row(context, rows, row),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, TextRows rows, int row) {
    final palette = context.palette;
    final line = rows.lineOf(row);
    final isMarked = line == _marked;
    final background = isMarked
        ? Color.alphaBlend(
            palette.warning.withValues(alpha: 0.16),
            palette.code,
          )
        : palette.code;
    return ColoredBox(
      color: background,
      // A letter with many marks would reach into the lines around it.
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Padding(
              padding: EdgeInsets.only(left: _gutter + _gap),
              child: Text.rich(
                TextSpan(children: _spans(palette, rows, row)),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.visible,
                textDirection: TextDirection.ltr,
                style: _style.copyWith(color: palette.text),
              ),
            ),
            // The numbers stay in sight.
            AnimatedBuilder(
              animation: _across,
              builder: (_, number) => Transform.translate(
                offset: Offset(
                  _across.hasClients && _across.position.hasPixels
                      ? _across.offset
                      : 0,
                  0,
                ),
                child: number,
              ),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  width: _gutter,
                  height: double.infinity,
                  decoration: BoxDecoration(
                    color: background,
                    border: isMarked
                        ? Border(
                            left: BorderSide(color: palette.warning, width: 3),
                          )
                        : null,
                  ),
                  child: rows.startsLine(row) ? _number(context, line) : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _number(BuildContext context, int line) {
    final number = Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Text(
          countText(line + 1),
          maxLines: 1,
          softWrap: false,
          style: _style.copyWith(color: context.palette.muted),
        ),
      ),
    );
    if (!_isPhone && widget.onLink == null) return number;
    void press() => _isPhone ? _openLine(line) : unawaited(_copyLink(line));
    return Semantics(
      button: true,
      label: _isPhone
          ? lineText(line + 1)
          : 'Copy a link to line ${countText(line + 1)}',
      excludeSemantics: true,
      onTap: press,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: press,
          child: number,
        ),
      ),
    );
  }

  /// The text of a row, with what the search found in it.
  List<TextSpan> _spans(Palette palette, TextRows rows, int row) {
    final line = rows.lineOf(row);
    final whole = widget.lines[line];
    final start = rows.startOf(row);
    final end = rows.endOf(row);
    final found = <Found>[];
    if (_pattern case final pattern?) {
      // What begins in the row before can end in this one.
      final from = max(0, start - _asked.length + 1);
      final to = min(whole.length, end + _asked.length - 1);
      for (final match in pattern.allMatches(whole.substring(from, to))) {
        found.add((
          start: from + match.start,
          end: from + match.end,
          isCurrent:
              _matches.isNotEmpty &&
              _matches[_current] == (line: line, at: from + match.start),
        ));
      }
    }
    return markedSpans(
      palette,
      whole,
      start: start,
      end: end,
      marks: identical(whole, widget.text.lines[line])
          ? widget.text.marksIn(line)
          : const [],
      found: found,
    );
  }
}

/// Asks for the number of a line.
class _GoToLine extends StatefulWidget {
  const _GoToLine({required this.last});

  final int last;

  @override
  State<_GoToLine> createState() => _GoToLineState();
}

class _GoToLineState extends State<_GoToLine> {
  final _number = TextEditingController();

  @override
  void dispose() {
    _number.dispose();
    super.dispose();
  }

  void _go() {
    final line = int.tryParse(_number.text);
    if (line != null) Navigator.pop(context, line.clamp(1, widget.last));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Go to a line'),
    content: TextField(
      controller: _number,
      autofocus: true,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(9),
      ],
      decoration: InputDecoration(hintText: '1 to ${countText(widget.last)}'),
      onSubmitted: (_) => _go(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _go, child: const Text('Go')),
    ],
  );
}

/// What can be done with one line, on a phone.
class _LineSheet extends StatelessWidget {
  const _LineSheet({
    required this.line,
    required this.text,
    required this.onLink,
    required this.onCopy,
  });

  /// Counted from 1.
  final int line;
  final String text;
  final VoidCallback? onLink;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    VoidCallback closing(VoidCallback what) => () {
      Navigator.pop(context);
      what();
    };
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(lineText(line), style: windowTitle(context)),
                ),
              ),
              IconButton(
                tooltip: 'Close this line',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: palette.code,
              borderRadius: palette.corners,
            ),
            child: Text(
              text.length > 1000
                  ? String.fromCharCodes(text.runes.take(1000))
                  : text,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textDirection: TextDirection.ltr,
              style: TextStyle(
                fontFamily: Palette.codeFont,
                fontSize: 14,
                color: palette.text,
              ),
            ),
          ),
          if (onLink case final onLink?)
            MenuRow(
              icon: Icons.link,
              text: 'Copy a link to this line',
              overflowAxis: Axis.vertical,
              onPressed: closing(onLink),
            ),
          MenuRow(
            icon: Icons.copy_outlined,
            text: 'Copy this line',
            overflowAxis: Axis.vertical,
            onPressed: closing(onCopy),
          ),
        ],
      ),
    );
  }
}
