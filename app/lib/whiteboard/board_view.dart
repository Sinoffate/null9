import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../files/file_saver.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import 'board.dart';
import 'board_controller.dart';
import 'board_surface.dart';

/// A whiteboard with its tools.
class BoardView extends StatefulWidget {
  const BoardView({
    super.key,
    required this.controller,
    required this.nameOf,
    this.background,
    this.onPickBackground,
    this.saver = const SystemFileSaver(),
  });

  final BoardController controller;
  final String Function(String author) nameOf;

  /// A picture behind everything, such as a map.
  final ui.Image? background;

  /// Without it, the board has no button for a picture.
  final VoidCallback? onPickBackground;
  final FileSaver saver;

  @override
  State<BoardView> createState() => _BoardViewState();
}

class _BoardViewState extends State<BoardView> {
  final _focus = FocusNode(debugLabel: 'Whiteboard');
  bool _isSaving = false;
  String? _problem;

  BoardController get _controller => widget.controller;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Future<void> _write(Offset place) async {
    final words = await showDialog<String>(
      context: context,
      builder: (_) => const _WordsDialog(),
    );
    if (words != null && mounted) _controller.write(place, words);
  }

  Future<void> _clear() async {
    final isSure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear the board?'),
        content: const Text(
          'This removes what everyone drew. Nobody can undo it.',
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.palette.leave,
              foregroundColor: context.palette.onLeave,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear it'),
          ),
        ],
      ),
    );
    if (isSure == true && mounted) _controller.clear();
  }

  Future<void> _save() async {
    setState(() {
      _isSaving = true;
      _problem = null;
    });
    try {
      final picture = await pictureOfBoard(
        _controller.shapes.toList(),
        background: widget.background,
      );
      await widget.saver.save(
        'whiteboard.png',
        (file) => file.writeAsBytes(picture, flush: true),
      );
    } on FileSystemException {
      _problem = 'The picture could not be saved there. Try another folder.';
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.keyZ, control: true):
          _controller.undo,
      const SingleActivator(
        LogicalKeyboardKey.keyZ,
        control: true,
        shift: true,
      ): _controller.redo,
      const SingleActivator(LogicalKeyboardKey.keyY, control: true):
          _controller.redo,
    },
    child: Focus(
      focusNode: _focus,
      child: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            const _WhoCanRead(),
            Flexible(
              child: Center(
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: context.palette.corners,
                  ),
                  // Many themes are nearly as dark as the board.
                  foregroundDecoration: BoxDecoration(
                    border: Border.all(color: context.palette.muted),
                    borderRadius: context.palette.corners,
                  ),
                  child: Listener(
                    onPointerDown: (_) => _focus.requestFocus(),
                    child: BoardSurface(
                      controller: _controller,
                      nameOf: widget.nameOf,
                      onWrite: (place) => unawaited(_write(place)),
                      background: widget.background,
                    ),
                  ),
                ),
              ),
            ),
            if (_problem case final problem?)
              Note(text: problem, isError: true),
            if (_controller.mayDraw && _controller.isFull)
              const Note(
                text: 'The board is full. Erase something to go on drawing.',
              ),
            _tools(context),
          ],
        ),
      ),
    ),
  );

  Widget _tools(BuildContext context) {
    final controller = _controller;
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (controller.mayDraw) ...[
          for (final tool in BoardTool.values)
            _ToolButton(
              tool: tool,
              isChosen: controller.tool == tool,
              onPressed: () => controller.tool = tool,
            ),
          _Choice(
            tooltip: 'Color: ${controller.colour.title}',
            icon: _Swatch(controller.colour),
            children: [
              for (final colour in BoardColour.values)
                _choice(
                  colour.title,
                  _Swatch(colour),
                  isChosen: colour == controller.colour,
                  onPressed: () => controller.colour = colour,
                ),
            ],
          ),
          _Choice(
            tooltip: 'Width: ${controller.width.title}',
            icon: const Icon(Icons.line_weight),
            children: [
              for (final width in BoardWidth.values)
                _choice(
                  width.title,
                  _Line(width),
                  isChosen: width == controller.width,
                  onPressed: () => controller.width = width,
                ),
            ],
          ),
          IconButton(
            tooltip: 'Undo what you did',
            onPressed: controller.canUndo ? controller.undo : null,
            icon: const Icon(Icons.undo),
          ),
          IconButton(
            tooltip: 'Redo',
            onPressed: controller.canRedo ? controller.redo : null,
            icon: const Icon(Icons.redo),
          ),
          if (widget.onPickBackground case final pick?)
            IconButton(
              tooltip: 'Put a picture behind the board',
              onPressed: pick,
              icon: const Icon(Icons.wallpaper),
            ),
        ] else
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: Muted('You can watch, but you may not draw here.'),
          ),
        IconButton(
          tooltip: 'Save as a picture',
          onPressed: _isSaving ? null : () => unawaited(_save()),
          icon: const Icon(Icons.save_alt),
        ),
        if (controller.mayClear)
          IconButton(
            tooltip: 'Clear the board',
            onPressed: controller.shapes.isEmpty
                ? null
                : () => unawaited(_clear()),
            icon: const Icon(Icons.delete_outline),
          ),
      ],
    );
  }

  Widget _choice(
    String title,
    Widget sign, {
    required bool isChosen,
    required VoidCallback onPressed,
  }) => Semantics(
    selected: isChosen,
    child: MenuItemButton(
      leadingIcon: sign,
      trailingIcon: isChosen ? const Icon(Icons.check) : null,
      onPressed: onPressed,
      child: Text(title),
    ),
  );
}

/// A board is not hidden from the server as a call is, so it must not look like one.
class _WhoCanRead extends StatelessWidget {
  const _WhoCanRead();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 6,
      children: [
        ExcludeSemantics(
          child: Icon(
            Icons.visibility_outlined,
            size: 18,
            color: palette.muted,
          ),
        ),
        const Flexible(
          child: Muted('Whoever runs this server can see this board.'),
        ),
      ],
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.tool,
    required this.isChosen,
    required this.onPressed,
  });

  final BoardTool tool;
  final bool isChosen;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (title, icon) = switch (tool) {
      BoardTool.pen => ('Pen', Icons.edit_outlined),
      BoardTool.line => ('Line', Icons.horizontal_rule),
      BoardTool.arrow => ('Arrow', Icons.arrow_right_alt),
      BoardTool.rectangle => ('Rectangle', Icons.crop_square),
      BoardTool.ellipse => ('Circle', Icons.circle_outlined),
      BoardTool.text => ('Words', Icons.title),
      BoardTool.eraser => (
        'Eraser, for what you drew',
        Icons.auto_fix_normal_outlined,
      ),
      BoardTool.pointer => ('Pointer that fades', Icons.ads_click),
    };
    return Semantics(
      selected: isChosen,
      child: IconButton(
        tooltip: title,
        isSelected: isChosen,
        style: isChosen
            ? IconButton.styleFrom(
                backgroundColor: palette.accent,
                foregroundColor: palette.onAccent,
              )
            : null,
        onPressed: onPressed,
        icon: Icon(icon),
      ),
    );
  }
}

/// A button that opens a list to choose one thing from.
class _Choice extends StatelessWidget {
  const _Choice({
    required this.tooltip,
    required this.icon,
    required this.children,
  });

  final String tooltip;
  final Widget icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: children,
    builder: (context, menu, _) => IconButton(
      tooltip: tooltip,
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      icon: icon,
    ),
  );
}

class _Swatch extends StatelessWidget {
  const _Swatch(this.colour);

  final BoardColour colour;

  @override
  Widget build(BuildContext context) => Container(
    width: 22,
    height: 22,
    decoration: BoxDecoration(
      color: colour.colour,
      shape: BoxShape.circle,
      border: Border.all(color: context.palette.muted, width: 2),
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line(this.width);

  final BoardWidth width;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 22,
    height: 22,
    child: Center(
      child: Container(height: width.line / 12, color: context.palette.text),
    ),
  );
}

class _WordsDialog extends StatefulWidget {
  const _WordsDialog();

  @override
  State<_WordsDialog> createState() => _WordsDialogState();
}

class _WordsDialogState extends State<_WordsDialog> {
  final _words = TextEditingController();

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _words,
    builder: (context, _) {
      final left = maxTextCharacters - _words.text.trim().length;
      return AlertDialog(
        scrollable: true,
        title: const Text('Write on the board'),
        content: SizedBox(
          width: 450,
          child: LabelledField(
            label: 'Your words',
            controller: _words,
            autofocus: true,
            lines: 3,
            help: left < 0
                ? '${-left} ${left == -1 ? 'character' : 'characters'} too many'
                : left < 50
                ? '$left characters left'
                : null,
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: left < 0 || _words.text.trim().isEmpty
                ? null
                : () => Navigator.pop(context, _words.text),
            child: const Text('Write it'),
          ),
        ],
      );
    },
  );
}
