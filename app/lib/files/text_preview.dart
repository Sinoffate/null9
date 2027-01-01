import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../message_body/message_colors.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'file_list.dart';
import 'file_settings.dart';
import 'file_source.dart';
import 'line_link.dart';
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
      if (mounted) setState(() => _problem = error.message);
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
          ? 'This can\'t be shown as text.'
          : _problem ?? (_isAsked ? 'Loading' : null),
      action: !_isAsked || _problem != null
          ? TextButton(
              onPressed: _ask,
              child: Text(_isAsked ? 'Try again' : 'Show'),
            )
          : null,
    );
  }

  Widget _preview(BuildContext context, SharedText text) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 14, color: palette.muted);
    final count = min(_mostLines, text.lines.length);
    final numbers = MediaQuery.textScalerOf(context).scale(count > 9 ? 22 : 12);
    // The button does the same, and says so.
    final start = ExcludeFocus(
      child: InkWell(
        excludeFromSemantics: true,
        onTap: _open,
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
                      child: Text(
                        _start(StreamerScope.safeText(context, line)),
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
                            '${sizeText(widget.file.size)}, ${linesText(text)}',
                            style: muted,
                          ),
                        ],
                      ),
                    ),
                    widget.save,
                  ],
                ),
              ),
              ColoredBox(color: palette.code, child: start),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _open,
                  child: Text(
                    text.lines.length > count || text.isCut
                        ? 'Show all of it'
                        : 'Open',
                    semanticsLabel: 'Open ${widget.file.name}',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _start(String line) {
    if (line.length <= _mostLetters) return line;
    return String.fromCharCodes(line.runes.take(_mostLetters));
  }
}
