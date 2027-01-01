import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../message_body/message_colors.dart';
import '../message_body/table_view.dart';
import '../streamer_mode/streamer_mode.dart';
import '../screens/parts.dart' show phoneWidth;
import '../theme/palette.dart';
import 'file_list.dart';
import 'file_settings.dart';
import 'file_source.dart';
import 'line_link.dart';
import 'marked_text.dart';
import 'shown_text.dart';
import 'text_files.dart';
import 'text_page.dart';

/// How many lines there are, in words.
String linesText(SharedText text) {
  final count = text.lines.length;
  if (text.isCut) return 'more than ${countText(count)} lines';
  return count == 1 ? '1 line' : '${countText(count)} lines';
}

/// The first lines of a text file that someone shared. A press opens all of it.
class TextPreview extends StatefulWidget {
  const TextPreview({
    super.key,
    required this.api,
    required this.file,
    required this.linkTo,
    required this.save,
  });

  final FileSource api;
  final SharedFile file;
  final LineLink Function(SharedFile file, int line)? linkTo;
  final Widget save;

  @override
  State<TextPreview> createState() => _TextPreviewState();
}

class _TextPreviewState extends State<TextPreview> {
  static const _mostLines = 10;

  /// Shorter ones fit beside the numbers.
  static const _shortLine = 60;

  /// What surely fits into a cell, even in the narrow first column on a phone.
  static const _shortCell = 20;

  /// More than fits beside each other in any window.
  static const _mostLetters = 400;

  late SharedText? _text = loadedText(widget.api, widget.file.id);
  bool _isAsked = false;
  bool _isOther = false;
  String? _problem;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_isAsked && _text == null && FileSettings.loadsPictures(context)) {
      _isAsked = true;
      unawaited(_load());
    }
  }

  void _ask() {
    setState(() {
      _isAsked = true;
      _problem = null;
    });
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final text = await loadText(widget.api, widget.file);
      if (!mounted) return;
      setState(() {
        _text = text;
        _isOther = text == null;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(
        () => _problem = 'The text could not be loaded. ${error.message}',
      );
    }
  }

  void _open() => unawaited(
    showTextPage(
      context,
      api: widget.api,
      file: widget.file,
      linkTo: widget.linkTo,
      save: widget.save,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = _text;
    if (text != null) return _preview(context, text);
    return FileRow(
      widget.file,
      save: widget.save,
      note: _isOther
          ? 'This is no text.'
          : _problem ?? (_isAsked ? 'Loading' : null),
      action: !_isAsked || _problem != null
          ? TextButton(
              onPressed: _ask,
              child: Text(_isAsked ? 'Try again' : 'Show'),
            )
          : null,
    );
  }

  /// What the first lines hold, if the file says that it is a table. Counted once.
  late final List<List<String>>? _rows =
      const ['.csv', '.tsv'].any(widget.file.name.toLowerCase().endsWith)
      ? _text!.rowsAtStart(most: _mostLines + 1)
      : null;

  Widget _table(BuildContext context, List<List<String>> rows) => Padding(
    padding: const EdgeInsets.all(12),
    child: TableView(
      words: rows,
      maySort: false,
      cell: (row, column) => Text(
        _shorten(StreamerScope.safeText(context, rows[row][column])),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textDirection: TextDirection.ltr,
      ),
    ),
  );

  static String _shorten(String text) => text.length <= _mostLetters
      ? text
      : String.fromCharCodes(text.runes.take(_mostLetters));

  Widget _preview(BuildContext context, SharedText text) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 14, color: palette.muted);
    final rows = _rows;
    final count = min(
      rows == null ? _mostLines : _mostLines + 1,
      text.lines.length,
    );
    final scaler = MediaQuery.textScalerOf(context);
    final isAll =
        !text.isCut &&
        text.lines.length == count &&
        (rows == null
            ? text.lines.every((line) => line.length <= _shortLine)
            : rows.every(
                (row) => row.every(
                  (cell) => scaler.scale(cell.length * 1) <= _shortCell,
                ),
              ));
    final numbers = scaler.scale(count > 9 ? 22 : 12);
    // The button does the same, and says so.
    final start = ExcludeFocus(
      child: InkWell(
        excludeFromSemantics: true,
        onTap: isAll ? null : _open,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (at, line) in text.lines.take(count).indexed)
                Row(
                  spacing: 12,
                  children: [
                    ExcludeSemantics(
                      child: SizedBox(
                        width: numbers,
                        child: Text(
                          '${at + 1}',
                          textAlign: TextAlign.end,
                          style: muted.merge(MessageColors.codeFont),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text.rich(
                        _start(context, text, at, line),
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        textDirection: TextDirection.ltr,
                        style: MessageColors.codeFont.copyWith(
                          fontSize: 14,
                          height: 1.5,
                          color: palette.text,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
    return SelectionContainer.disabled(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 640),
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border.all(color: palette.line),
          borderRadius: palette.corners,
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
                child: Row(
                  spacing: 12,
                  children: [
                    Icon(Icons.description_outlined, color: palette.muted),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.file.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '${linesText(text)}, ${sizeText(widget.file.size)}',
                            style: muted,
                          ),
                        ],
                      ),
                    ),
                    // On a phone it would leave no room for the name, and the
                    // window with all of it has one too.
                    if (isAll || MediaQuery.sizeOf(context).width >= phoneWidth)
                      CopyTextButton(text, of: widget.file.name),
                    widget.save,
                  ],
                ),
              ),
              ColoredBox(
                color: palette.code,
                child: rows == null ? start : _table(context, rows),
              ),
              if (!isAll)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _open,
                    iconAlignment: IconAlignment.end,
                    icon: const Icon(Icons.chevron_right),
                    label: Text(
                      _showAll(text, count),
                      semanticsLabel:
                          '${_showAll(text, count)} of ${widget.file.name}',
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  static String _showAll(SharedText text, int count) => text.isCut
      ? 'Show more lines'
      : text.lines.length > count
      ? 'Show all ${linesText(text)}'
      : 'Show whole lines';

  static TextSpan _start(
    BuildContext context,
    SharedText text,
    int at,
    String line,
  ) {
    final safe = StreamerScope.safeText(context, line);
    final short = _shorten(safe);
    return TextSpan(
      children: markedSpans(
        context.palette,
        short,
        start: 0,
        end: short.length,
        marks: safe == line ? text.marksIn(at) : const [],
      ),
    );
  }
}

/// Copies all of a text file that is shown.
class CopyTextButton extends StatelessWidget {
  const CopyTextButton(this.text, {super.key, required this.of});

  final SharedText text;

  /// The name of the file.
  final String of;

  Future<void> _copy(BuildContext context) async {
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
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Copy $of',
    icon: const Icon(Icons.copy_outlined),
    onPressed: () => unawaited(_copy(context)),
  );
}
