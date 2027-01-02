import 'package:material_ui/material_ui.dart';

import '../screens/parts.dart';
import '../screens/timeline_view.dart' show tooLong;
import '../theme/palette.dart';
import 'short_commands.dart';

/// Lets the person change [command], or make a new one that starts with [text].
Future<void> editShortCommand(
  BuildContext context,
  ShortCommands commands, {
  ShortCommand? command,
  String text = '',
}) => showDialog(
  context: context,
  builder: (_) =>
      _ShortCommandWindow(commands: commands, command: command, text: text),
);

class _ShortCommandWindow extends StatefulWidget {
  const _ShortCommandWindow({
    required this.commands,
    required this.command,
    required this.text,
  });

  final ShortCommands commands;
  final ShortCommand? command;
  final String text;

  @override
  State<_ShortCommandWindow> createState() => _ShortCommandWindowState();
}

class _ShortCommandWindowState extends State<_ShortCommandWindow> {
  late final _word = TextEditingController(text: widget.command?.word);
  late final _text = _MarkedText(text: widget.command?.text ?? widget.text);
  final _writing = FocusNode();

  @override
  void dispose() {
    _word.dispose();
    _text.dispose();
    _writing.dispose();
    super.dispose();
  }

  /// People may well type the slash too.
  String get _wanted {
    final typed = _word.text.trim().toLowerCase();
    return typed.startsWith('/') ? typed.substring(1) : typed;
  }

  ShortCommand get _command => ShortCommand(_wanted, _text.text.trim());

  /// Says nothing about a field that is still empty.
  String? get _problem {
    if (widget.command == null && widget.commands.isFull) {
      return 'You have ${ShortCommands.most} already. Delete one first, in the settings '
          'under "Short commands".';
    }
    if (_wanted.isNotEmpty) {
      final problem = widget.commands.problemWith(
        _wanted,
        except: widget.command,
      );
      if (problem != null) return problem;
    }
    final over = tooLong(_command.written.text);
    if (over > 0) return '$over characters too long for a message.';
    // Such as hundreds of marks, or thousands of characters that nobody can see.
    return _command.written.text.isEmpty ||
            _wanted.isEmpty ||
            ShortCommands.fits(_command)
        ? null
        : "Null9 can't save this text. Take out what isn't plain text.";
  }

  bool get _canSave =>
      _problem == null &&
      _wanted.isNotEmpty &&
      _command.written.text.trim().isNotEmpty;

  void _save() {
    widget.commands.save(_command, insteadOf: widget.command);
    Navigator.pop(context);
  }

  /// There is one mark, so it moves.
  void _markCursor() {
    final TextEditingValue(:text, :selection) = _text.value;
    final at = selection.isValid ? selection.extentOffset : text.length;
    final before = text.substring(0, at).replaceAll(cursorMark, '');
    final after = text.substring(at).replaceAll(cursorMark, '');
    _text.value = TextEditingValue(
      text: '$before$cursorMark$after',
      selection: TextSelection.collapsed(
        offset: before.length + cursorMark.length,
      ),
    );
    _writing.requestFocus();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.command == null
          ? 'New short command'
          : 'Change /${widget.command!.word}',
    ),
    scrollable: true,
    content: SizedBox(
      width: 520,
      child: ListenableBuilder(
        listenable: Listenable.merge([_word, _text]),
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            LabelledField(
              label: 'The word',
              controller: _word,
              hint: 'rules',
              help: _wanted.isEmpty
                  ? 'You type it after a slash.'
                  : 'You type /$_wanted in a message box.',
              autofocus: true,
            ),
            const ExcludeSemantics(
              child: Text('The text', style: TextStyle(fontSize: 15)),
            ),
            Semantics(
              label: 'The text',
              child: TextField(
                controller: _text,
                focusNode: _writing,
                minLines: 4,
                maxLines: 10,
                keyboardType: TextInputType.multiline,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  hintText: 'What goes into the message box',
                ),
              ),
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                onPressed: _markCursor,
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Put the cursor here'),
              ),
            ),
            Text(
              'You go on typing where $cursorMark stands. Without it, that is at the end.',
              style: TextStyle(fontSize: 14, color: context.palette.muted),
            ),
            Text(
              whoCanRead(isShared: widget.commands.settings.sharesSettings),
              style: TextStyle(fontSize: 14, color: context.palette.muted),
            ),
            if (_problem case final problem?) Problem(problem),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      ListenableBuilder(
        listenable: Listenable.merge([_word, _text]),
        builder: (_, _) => FilledButton(
          onPressed: _canSave ? _save : null,
          child: const Text('Save'),
        ),
      ),
    ],
  );
}

/// Makes the mark for the cursor stand out.
class _MarkedText extends TextEditingController {
  _MarkedText({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final at = text.indexOf(cursorMark);
    if (at < 0 || withComposing && value.isComposingRangeValid) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final palette = context.palette;
    return TextSpan(
      style: style,
      children: [
        TextSpan(text: text.substring(0, at)),
        TextSpan(
          text: cursorMark,
          style: TextStyle(
            color: palette.onAccent,
            backgroundColor: palette.accent,
          ),
        ),
        TextSpan(text: text.substring(at + cursorMark.length)),
      ],
    );
  }
}
