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
    final selected = parts.fold(0, (sum, part) => sum + part.length);
    return SelectedContent(
      plainText: selected == contentLength
          ? typedText()
          : withoutHiddenControls(parts.join('\n')),
    );
  }
}
