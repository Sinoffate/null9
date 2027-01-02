import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'shelf.dart';

/// Puts [sign] around what is selected, or takes it away if it is there. Without a selection
/// the cursor goes in between.
TextEditingValue markText(TextEditingValue value, String sign) {
  final text = value.text;
  final chosen = value.selection.isValid
      ? value.selection
      : TextSelection.collapsed(offset: text.length);
  final before = text.substring(0, chosen.start);
  final inside = text.substring(chosen.start, chosen.end);
  final after = text.substring(chosen.end);
  if (before.endsWith(sign) && after.startsWith(sign)) {
    final start = chosen.start - sign.length;
    return TextEditingValue(
      text:
          '${before.substring(0, start)}$inside'
          '${after.substring(sign.length)}',
      selection: TextSelection(
        baseOffset: start,
        extentOffset: start + inside.length,
      ),
    );
  }
  return TextEditingValue(
    text: '$before$sign$inside$sign$after',
    selection: TextSelection(
      baseOffset: chosen.start + sign.length,
      extentOffset: chosen.end + sign.length,
    ),
  );
}

/// Makes the selected lines into a list, or back into plain ones.
TextEditingValue listText(TextEditingValue value) {
  final text = value.text;
  final chosen = value.selection.isValid
      ? value.selection
      : TextSelection.collapsed(offset: text.length);
  final start = chosen.start == 0
      ? 0
      : text.lastIndexOf('\n', chosen.start - 1) + 1;
  final next = text.indexOf('\n', chosen.end);
  final end = next < 0 ? text.length : next;
  final lines = text.substring(start, end).split('\n');
  final isList = lines.every((line) => line.startsWith('- '));
  final changed = [
    for (final line in lines) isList ? line.substring(2) : '- $line',
  ].join('\n');
  return TextEditingValue(
    text: text.replaceRange(start, end, changed),
    selection: TextSelection.collapsed(offset: start + changed.length),
  );
}

/// Makes the selection the words of a link, and selects the place of its address.
TextEditingValue linkText(TextEditingValue value) {
  final text = value.text;
  final chosen = value.selection.isValid
      ? value.selection
      : TextSelection.collapsed(offset: text.length);
  final words = chosen.isCollapsed
      ? 'words'
      : text.substring(chosen.start, chosen.end);
  const address = 'https://';
  final at = chosen.start + words.length + 3;
  return TextEditingValue(
    text: text.replaceRange(chosen.start, chosen.end, '[$words]($address)'),
    selection: TextSelection.collapsed(offset: at + address.length),
  );
}

/// A large field for formatted text, with the buttons for it above.
class ShelfTextField extends StatelessWidget {
  const ShelfTextField({
    super.key,
    required this.controller,
    required this.focus,
    required this.onChanged,
    required this.onFiles,
    this.isEnabled = true,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final VoidCallback onChanged;

  /// Null where no file can be added now.
  final VoidCallback? onFiles;
  final bool isEnabled;

  void _change(TextEditingValue Function(TextEditingValue value) change) {
    final changed = change(controller.value);
    if (changed.text.runes.length > longestShelfText) return;
    controller.value = changed;
    focus.requestFocus();
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget tool(IconData icon, String name, VoidCallback? onPressed) =>
        IconButton(
          tooltip: name,
          onPressed: isEnabled ? onPressed : null,
          icon: Icon(icon, size: 20),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ExcludeSemantics(
          child: Text('Text', style: TextStyle(fontSize: 15)),
        ),
        const SizedBox(height: 6),
        ListenableBuilder(
          listenable: focus,
          builder: (context, child) => Container(
            decoration: BoxDecoration(
              color: palette.panel,
              border: Border.all(
                color: focus.hasFocus ? palette.warning : palette.muted,
              ),
              borderRadius: palette.corners,
            ),
            child: child,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Wrap(
                  children: [
                    tool(
                      Icons.format_bold,
                      'Bold',
                      () => _change((value) => markText(value, '**')),
                    ),
                    tool(
                      Icons.format_italic,
                      'Italic',
                      () => _change((value) => markText(value, '*')),
                    ),
                    tool(
                      Icons.format_list_bulleted,
                      'List',
                      () => _change(listText),
                    ),
                    tool(Icons.link, 'Link', () => _change(linkText)),
                    tool(Icons.attach_file, 'Add pictures or files', onFiles),
                  ],
                ),
              ),
              Divider(height: 1, color: palette.line),
              Semantics(
                label: 'Text',
                child: TextField(
                  controller: controller,
                  focusNode: focus,
                  readOnly: !isEnabled,
                  minLines: 5,
                  maxLines: null,
                  keyboardType: TextInputType.multiline,
                  textCapitalization: TextCapitalization.sentences,
                  inputFormatters: [
                    LengthLimitingTextInputFormatter(longestShelfText),
                  ],
                  onChanged: (_) => onChanged(),
                  decoration: const InputDecoration(
                    filled: false,
                    contentPadding: EdgeInsets.all(14),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
