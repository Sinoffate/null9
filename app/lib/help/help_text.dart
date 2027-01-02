import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'answers.dart';

/// A part of an answer: a few words, or a step of a list.
class HelpPart {
  const HelpPart(this.text, {this.sign});

  /// With `**bold**` and `` `code` ``.
  final String text;

  /// The number or the dot in front. Null for plain words.
  final String? sign;
}

/// Reads the answers of one file in `help/`, by their titles. It knows as much of Markdown as
/// they use: paragraphs, lists without others inside, bold words and code.
Map<String, List<HelpPart>> readHelp(String file) {
  final answers = <String, List<HelpPart>>{};
  List<HelpPart>? parts;
  var isOpen = false;
  for (final line in file.split('\n').map((line) => line.trimRight())) {
    if (line.startsWith('## ')) {
      answers[line.substring(3)] = parts = [];
      isOpen = false;
    } else if (line.isEmpty) {
      isOpen = false;
    } else if (parts != null) {
      final item = _item.firstMatch(line);
      if (item != null) {
        final sign = item[1]!;
        parts.add(HelpPart(item[2]!, sign: sign == '-' ? '•' : sign));
      } else if (isOpen) {
        final last = parts.removeLast();
        parts.add(HelpPart('${last.text} ${line.trim()}', sign: last.sign));
      } else {
        parts.add(HelpPart(line.trim()));
      }
      isOpen = true;
    }
  }
  return answers;
}

final _item = RegExp(r'^(-|\d+\.) (.*)$');

/// Where [text] changes its look. Code can hold stars, and backticks between two of them.
final _special = RegExp(r'\*\*(.+?)\*\*|`` (.+?) ``|`([^`]+)`');

List<InlineSpan> helpSpans(String text, {required TextStyle code}) {
  final spans = <InlineSpan>[];
  var from = 0;
  for (final match in _special.allMatches(text)) {
    if (match.start > from) {
      spans.add(TextSpan(text: text.substring(from, match.start)));
    }
    spans.add(
      match[1] != null
          ? TextSpan(
              text: match[1],
              style: const TextStyle(fontWeight: FontWeight.bold),
            )
          : TextSpan(text: match[2] ?? match[3], style: code),
    );
    from = match.end;
  }
  if (from < text.length) spans.add(TextSpan(text: text.substring(from)));
  return spans;
}

/// The words of [answer], from the files in the app.
class HelpWords extends StatefulWidget {
  const HelpWords(this.answer, {super.key, required this.group});

  final HelpAnswer answer;
  final HelpGroup group;

  @override
  State<HelpWords> createState() => _HelpWordsState();
}

class _HelpWordsState extends State<HelpWords> {
  /// Kept, so that an answer is there at once after the first one of its group.
  static final _read = <String, Map<String, List<HelpPart>>>{};

  String get _file => widget.group.file;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(HelpWords old) {
    super.didUpdateWidget(old);
    _load();
  }

  Future<void> _load() async {
    final file = _file;
    if (_read.containsKey(file)) return;
    final text = await rootBundle.loadString('help/$file');
    _read[file] = readHelp(text);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final style = TextStyle(fontSize: 16, height: 1.5, color: palette.text);
    final code = TextStyle(
      fontFamily: Palette.codeFont,
      backgroundColor: palette.code,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        for (final part in _read[_file]?[widget.answer.name] ?? <HelpPart>[])
          MergeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (part.sign case final sign?)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    // The words of all steps begin at the same place.
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 16),
                      child: Text(sign, style: style),
                    ),
                  ),
                Expanded(
                  child: Text.rich(
                    TextSpan(children: helpSpans(part.text, code: code)),
                    style: style,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
