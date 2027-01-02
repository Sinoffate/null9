import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'markup.dart';

/// Decides what copying a selection inside a message gives. The whole message comes
/// out as typed, and part of it as shown, with its line breaks.
class MessageCopyDelegate extends StaticSelectionContainerDelegate {
  MessageCopyDelegate(this.typedText);

  final String Function() typedText;

  @override
  SelectedContent? getSelectedContent() {
    final parts = [
      for (final part in selectables) ?part.getSelectedContent()?.plainText,
    ];
    if (parts.isEmpty) return null;
    // Not from the parts, because a covered spoiler gives other words than it has.
    final selected = [
      for (final part in selectables)
        if (part.getSelection() case final range?)
          (range.endOffset - range.startOffset).abs(),
    ].fold(0, (sum, length) => sum + length);
    return SelectedContent(
      plainText: selected == contentLength
          ? typedText()
          : withoutHiddenControls(parts.join('\n')),
    );
  }
}

/// Ends a message in a copied selection. Someone who types this hidden character gets a
/// line break for it, and nothing worse.
const _end = '\u001E';

/// Puts the messages below it on lines of their own when several are copied.
class CopiedMessages extends StatefulWidget {
  const CopiedMessages({super.key, required this.child});

  final Widget child;

  @override
  State<CopiedMessages> createState() => _CopiedMessagesState();
}

class _CopiedMessagesState extends State<CopiedMessages> {
  final _copying = _MessagesDelegate();

  @override
  void dispose() {
    _copying.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SelectionContainer(delegate: _copying, child: widget.child);
}

class _MessagesDelegate extends StaticSelectionContainerDelegate {
  @override
  SelectedContent? getSelectedContent() {
    final all = super.getSelectedContent()?.plainText;
    if (all == null) return null;
    return SelectedContent(
      plainText: all
          .split(_end)
          .where((message) => message.isNotEmpty)
          .join('\n'),
    );
  }
}

/// One message in [CopiedMessages]: its name and time on one line, then the rest.
class CopiedLines extends StatefulWidget {
  const CopiedLines({super.key, required this.child});

  final Widget child;

  @override
  State<CopiedLines> createState() => _CopiedLinesState();
}

class _CopiedLinesState extends State<CopiedLines> {
  final _copying = _LinesDelegate();

  @override
  void dispose() {
    _copying.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SelectionContainer(delegate: _copying, child: widget.child);
}

class _LinesDelegate extends StaticSelectionContainerDelegate {
  @override
  SelectedContent? getSelectedContent() {
    final text = StringBuffer();
    Rect? last;
    for (final part in selectables) {
      final selected = part.getSelectedContent()?.plainText ?? '';
      if (selected.isEmpty) continue;
      final box = MatrixUtils.transformRect(
        part.getTransformTo(null),
        part.boundingBoxes.first,
      );
      if (last != null) text.write(box.top < last.bottom ? ' ' : '\n');
      text.write(selected);
      last = box;
    }
    return text.isEmpty ? null : SelectedContent(plainText: '$text$_end');
  }
}
