import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart' show Muted;
import '../streamer_mode/covered.dart';
import '../theme/palette.dart';
import 'short_command_window.dart';
import 'short_commands.dart';

/// The short commands of this person, to add, change and delete.
class ShortCommandsPage extends StatelessWidget {
  const ShortCommandsPage({super.key, required this.commands});

  final ShortCommands commands;

  /// Below this width, the text stands under its word.
  static const _narrow = 480.0;

  void _delete(BuildContext context, ShortCommand command) {
    commands.delete(command);
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text('/${command.word} is deleted.'),
          duration: const Duration(seconds: 10),
          persist: false,
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => commands.save(command),
          ),
        ),
      );
  }

  void _edit(BuildContext context, [ShortCommand? command]) =>
      unawaited(editShortCommand(context, commands, command: command));

  Widget _row(
    BuildContext context,
    ShortCommand command, {
    required bool isNarrow,
  }) {
    final palette = context.palette;
    final word = Text(
      '/${command.word}',
      style: TextStyle(
        fontFamily: Palette.codeFont,
        fontSize: 16,
        fontWeight: FontWeight.bold,
        color: palette.text,
      ),
    );
    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          command.summary,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 16, color: palette.muted),
        ),
        if (command.isHereOnly && commands.settings.sharesSettings)
          Text(
            'On this device only. To have it on all of yours, change it and save.',
            style: TextStyle(fontSize: 14, color: palette.muted),
          ),
        if (command.needsNewWord)
          Row(
            spacing: 6,
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: 16,
                color: palette.warning,
              ),
              Flexible(
                child: Text(
                  '$needsNewWord. Null9 uses this one now.',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: palette.warning,
                  ),
                ),
              ),
            ],
          ),
      ],
    );
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.line)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        spacing: 4,
        children: [
          Expanded(
            child: isNarrow
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [word, about],
                  )
                : Row(
                    spacing: 16,
                    children: [
                      Expanded(child: word),
                      Expanded(flex: 4, child: about),
                    ],
                  ),
          ),
          IconButton(
            tooltip: 'Change /${command.word}',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => _edit(context, command),
          ),
          IconButton(
            tooltip: 'Delete /${command.word}',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => _delete(context, command),
          ),
        ],
      ),
    );
  }

  Widget _list(BuildContext context, double width) {
    final all = commands.all;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final command in all)
          _row(context, command, isNarrow: width < _narrow),
        if (all.isEmpty) const Muted('You have no short commands yet.'),
        const SizedBox(height: 16),
        Wrap(
          spacing: 14,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: commands.isFull ? null : () => _edit(context),
              icon: const Icon(Icons.add),
              label: const Text('New short command'),
            ),
            if (all.isNotEmpty) Muted('${all.length} of ${ShortCommands.most}'),
          ],
        ),
        if (commands.isFull) ...[
          const SizedBox(height: 8),
          const Muted('Delete one first.'),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 800),
      child: Material(
        type: MaterialType.transparency,
        child: LayoutBuilder(
          builder: (context, box) => ListView(
            padding: context.palette.page(top: 12),
            children: [
              const Muted(
                'Texts that you write often. Type / and the word at the start of a message.',
              ),
              const SizedBox(height: 12),
              Row(
                spacing: 10,
                children: [
                  Icon(
                    Icons.lock_outline,
                    size: 18,
                    color: context.palette.muted,
                  ),
                  Expanded(
                    child: ListenableBuilder(
                      listenable: commands.settings,
                      builder: (context, _) => Muted(
                        whoCanRead(isShared: commands.settings.sharesSettings),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Covered(
                what: 'Your short commands',
                child: ListenableBuilder(
                  listenable: commands.settings,
                  builder: (context, _) => _list(context, box.maxWidth),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
