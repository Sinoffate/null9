import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../files/file_saver.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'board.dart';
import 'board_controller.dart';
import 'board_surface.dart';

/// A whiteboard with its tools.
class BoardView extends StatefulWidget {
  const BoardView({
    super.key,
    required this.controller,
    required this.name,
    required this.channel,
    required this.nameOf,
    this.background,
    this.hasGrid = false,
    this.isKept = false,
    this.onPickBackground,
    this.onRemoveBackground,
    this.onKeep,
    this.onRename,
    this.onShowGrid,
    this.onClose,
    this.notes = const [],
    this.buttons = const [],
    this.hasTools = true,
    this.saver = const SystemFileSaver(),
  });

  final BoardController controller;

  /// What the board is called.
  final String name;

  /// The name of the voice channel that it is in.
  final String channel;
  final String Function(String author) nameOf;

  /// A picture behind everything, such as a map.
  final ui.Image? background;

  /// Whether squares show behind what is drawn.
  final bool hasGrid;

  /// Whether it can be opened again once it was closed.
  final bool isKept;

  /// Without one of these, there is no button or line for it. All but [onKeep] are only for
  /// people who may clear the board.
  final VoidCallback? onPickBackground;
  final VoidCallback? onRemoveBackground;
  final VoidCallback? onKeep;
  final ValueChanged<String>? onRename;
  final ValueChanged<bool>? onShowGrid;
  final VoidCallback? onClose;

  /// What to tell the person, below the board.
  final List<Widget> notes;

  /// Stand before the menu, such as the one for the full screen.
  final List<Widget> buttons;

  /// Whether the tools show. Hidden, they leave their room to the board, and it still draws.
  final bool hasTools;
  final FileSaver saver;

  @override
  State<BoardView> createState() => _BoardViewState();
}

/// The buttons of the tools. Some hold two, and a second press switches between them.
enum _Slot {
  move('Move the board', LogicalKeyboardKey.keyH, [BoardTool.move]),
  pen('Pen', LogicalKeyboardKey.keyP, [BoardTool.pen]),
  line('Line', LogicalKeyboardKey.keyL, [BoardTool.line, BoardTool.arrow]),
  shapes('Shapes', LogicalKeyboardKey.keyS, [
    BoardTool.rectangle,
    BoardTool.ellipse,
  ]),
  text('Text', LogicalKeyboardKey.keyT, [BoardTool.text]),
  eraser('Eraser', LogicalKeyboardKey.keyE, [BoardTool.eraser]),
  pointer('Pointer that fades', LogicalKeyboardKey.keyO, [BoardTool.pointer]);

  const _Slot(this.title, this.key, this.tools);

  final String title;
  final LogicalKeyboardKey key;
  final List<BoardTool> tools;
}

class _BoardViewState extends State<BoardView> {
  final _focus = FocusNode(debugLabel: 'Whiteboard');

  /// The tool behind each button that holds two.
  final _chosen = <_Slot, BoardTool>{};
  bool _holdsSpace = false;
  bool _isSaving = false;
  String? _problem;

  /// Stands on the board instead of in a window, so that a person can still mute themselves.
  Widget? _question;

  BoardController get _controller => widget.controller;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  bool _isShown(_Slot slot) => switch (slot) {
    _ when _controller.mayDraw => true,
    _Slot.eraser || _Slot.move => _controller.mayErase,
    _ => false,
  };

  BoardTool _toolOf(_Slot slot) => _chosen[slot] ?? slot.tools.first;

  void _choose(_Slot slot) {
    final now = _toolOf(slot);
    _controller.tool = _chosen[slot] = _controller.tool == now
        ? slot.tools[(slot.tools.indexOf(now) + 1) % slot.tools.length]
        : now;
    _focus.requestFocus();
  }

  /// Keys count only while the board itself has the focus, and not while someone writes.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space &&
        (_holdsSpace || node.hasPrimaryFocus)) {
      final holds = event is! KeyUpEvent;
      if (holds != _holdsSpace) setState(() => _holdsSpace = holds);
      return KeyEventResult.handled;
    }
    if (!node.hasPrimaryFocus || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isAltPressed || keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    if (keyboard.isControlPressed) {
      if (key == LogicalKeyboardKey.keyZ) {
        keyboard.isShiftPressed ? _controller.redo() : _controller.undo();
      } else if (key == LogicalKeyboardKey.keyY) {
        _controller.redo();
      } else {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    final slot = _Slot.values.where((slot) => slot.key == key).firstOrNull;
    if (slot == null || !_isShown(slot) || !_controller.isConnected) {
      return KeyEventResult.ignored;
    }
    _choose(slot);
    return KeyEventResult.handled;
  }

  void _askToClear() {
    final people = {for (final shape in _controller.shapes) shape.author}
        .length;
    _ask(
      _Question(
        title: 'Clear the board?',
        text:
            'Everything that ${people == 1 ? 'one person' : '$people people'} drew '
            "goes away, for everyone. The picture behind it stays. This can't be "
            'undone.',
        action: 'Clear it',
        onCancel: _dropQuestion,
        onAction: () {
          _dropQuestion();
          _controller.clear();
        },
      ),
    );
  }

  /// Nobody loses anything when a board closes that was kept.
  void _askToClose() {
    if (widget.isKept) return widget.onClose!();
    _ask(
      _Question(
        title: 'Close the board?',
        text:
            'Nobody kept it, so everything on it is deleted, for everyone. Press "Keep" '
            'first to open it again later.',
        action: 'Close it',
        onCancel: _dropQuestion,
        onAction: () {
          _dropQuestion();
          widget.onClose!();
        },
      ),
    );
  }

  void _askForName() => _ask(
    _NameQuestion(
      // Nothing to change would show what is hidden.
      name: StreamerScope.safeText(context, widget.name) == widget.name
          ? widget.name
          : '',
      onCancel: _dropQuestion,
      onName: (name) {
        _dropQuestion();
        if (name != widget.name) widget.onRename!(name);
      },
    ),
  );

  void _ask(Widget question) => setState(() => _question = question);

  void _dropQuestion() {
    setState(() => _question = null);
    _focus.requestFocus();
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
        hasGrid: widget.hasGrid,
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
  Widget build(BuildContext context) => Focus(
    focusNode: _focus,
    onKeyEvent: _onKey,
    onFocusChange: (hasFocus) {
      if (!hasFocus && _holdsSpace) setState(() => _holdsSpace = false);
    },
    child: ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => LayoutBuilder(
        builder: (context, space) {
          final isHigh = space.maxHeight >= 520;
          final isBeside = isHigh && space.maxWidth >= phoneWidth;
          // On its side, a phone is too low for two rows below the board.
          final hasOneRow = !isHigh && space.maxWidth >= 480;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              _heading(context, isWide: isBeside || hasOneRow),
              Expanded(child: _board(context, isBeside: isBeside)),
              if (_problem case final problem?)
                Note(text: problem, isError: true),
              ...widget.notes,
              if (widget.hasTools && _controller.mayErase && !isBeside)
                hasOneRow ? _oneRow(context) : _twoRows(context),
            ],
          );
        },
      ),
    ),
  );

  Widget _heading(BuildContext context, {required bool isWide}) {
    final palette = context.palette;
    final name = Semantics(
      header: true,
      child: Text(
        StreamerScope.safeText(context, widget.name),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
      ),
    );
    // A board is not hidden from the server as a call is, so it must not look like one.
    final whoReads = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(Icons.info_outline, size: 16, color: palette.muted),
        const Flexible(
          child: Muted('Whoever runs this server can read this board'),
        ),
      ],
    );
    return Row(
      spacing: 12,
      children: [
        Expanded(
          child: isWide
              ? Row(
                  spacing: 12,
                  children: [
                    Flexible(child: name),
                    Flexible(flex: 2, child: whoReads),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [name, whoReads],
                ),
        ),
        if (widget.isKept)
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Icon(Icons.bookmark, size: 16, color: palette.muted),
              const Muted('Kept'),
            ],
          )
        else if (_controller.mayDraw && widget.onKeep != null && isWide)
          OutlinedButton.icon(
            onPressed: widget.onKeep,
            icon: const Icon(Icons.bookmark_border, size: 18),
            label: const Text('Keep'),
          ),
        ...widget.buttons,
        MenuAnchor(
          menuChildren: [
            if (_controller.mayDraw &&
                widget.onKeep != null &&
                !widget.isKept &&
                !isWide)
              MenuItemButton(
                leadingIcon: const Icon(Icons.bookmark_border),
                onPressed: widget.onKeep,
                child: const Text('Keep'),
              ),
            if (_controller.mayClear && widget.onRename != null)
              MenuItemButton(
                leadingIcon: const Icon(Icons.edit_outlined),
                onPressed: _askForName,
                child: const Text('Change the name…'),
              ),
            if (_controller.mayClear && widget.onPickBackground != null)
              MenuItemButton(
                leadingIcon: const Icon(Icons.image_outlined),
                onPressed: _controller.isConnected
                    ? widget.onPickBackground
                    : null,
                child: const Text('Change the picture behind it…'),
              ),
            if (_controller.mayClear && widget.onRemoveBackground != null)
              MenuItemButton(
                leadingIcon: const Icon(Icons.hide_image_outlined),
                onPressed: widget.onRemoveBackground,
                child: const Text('Take the picture away'),
              ),
            if (_controller.mayClear && widget.onShowGrid != null)
              MenuItemButton(
                leadingIcon: Icon(
                  widget.hasGrid ? Icons.grid_off : Icons.grid_on,
                ),
                onPressed: () => widget.onShowGrid!(!widget.hasGrid),
                child: Text(widget.hasGrid ? 'Hide the grid' : 'Show a grid'),
              ),
            MenuItemButton(
              leadingIcon: const Icon(Icons.save_alt),
              onPressed: _isSaving ? null : () => unawaited(_save()),
              child: const Text('Save as a picture…'),
            ),
            if (_controller.mayClear)
              MenuItemButton(
                leadingIcon: const Icon(Icons.delete_outline),
                onPressed:
                    _controller.shapes.isEmpty || !_controller.isConnected
                    ? null
                    : _askToClear,
                child: const Text('Clear the board…'),
              ),
            if (_controller.mayClear && widget.onClose != null)
              MenuItemButton(
                leadingIcon: const Icon(Icons.close),
                onPressed: _askToClose,
                child: Text(
                  'Close the board for everyone${widget.isKept ? '' : '…'}',
                ),
              ),
          ],
          builder: (context, menu, _) => IconButton(
            tooltip: 'More',
            onPressed: () => menu.isOpen ? menu.close() : menu.open(),
            icon: const Icon(Icons.more_horiz),
          ),
        ),
      ],
    );
  }

  Widget _board(BuildContext context, {required bool isBeside}) {
    final palette = context.palette;
    final isEmpty =
        _controller.shapes.isEmpty &&
        _controller.drafts.isEmpty &&
        widget.background == null;
    final notice = _notice(context);
    return ClipRRect(
      borderRadius: palette.corners,
      child: ColoredBox(
        color: palette.bar,
        child: Stack(
          fit: StackFit.expand,
          children: [
            BoardSurface(
              controller: _controller,
              nameOf: widget.nameOf,
              label:
                  'Whiteboard ${StreamerScope.safeText(context, widget.name)}',
              movesView: _holdsSpace,
              onPress: _focus.requestFocus,
              background: widget.background,
              hasGrid: widget.hasGrid,
            ),
            if (isEmpty && notice == null)
              IgnorePointer(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 72),
                    child: ListenableBuilder(
                      listenable: _controller.live,
                      builder: (context, _) => _controller.drafts.isNotEmpty
                          ? const SizedBox()
                          : Text(
                              'Draw something. Everyone in ${widget.channel} '
                              'sees it.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 15,
                                // The board is dark in every theme.
                                color: Palette.signOn(
                                  boardColour,
                                  const Color(0xFFA9B7B9),
                                ),
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            if (widget.hasTools && _controller.mayErase && isBeside)
              Positioned(
                left: 10,
                top: 10,
                bottom: 10,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: _Panel(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ..._tools(),
                          SizedBox(
                            width: 30,
                            child: Divider(height: 9, color: palette.line),
                          ),
                          if (_controller.mayDraw)
                            _pen(isWide: false, opensBeside: true),
                          ..._steps(),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (_question ?? notice case final shown?)
              Align(alignment: Alignment.bottomCenter, child: shown),
          ],
        ),
      ),
    );
  }

  /// Why the person can't draw, if they can't.
  Widget? _notice(BuildContext context) => !_controller.mayDraw
      ? _Notice(
          icon: Icons.visibility_off_outlined,
          title: _controller.mayErase
              ? 'You can erase, but not draw'
              : 'You can look, but not draw',
          text: 'Drawing takes the permission to write in ${widget.channel}.',
        )
      : !_controller.isConnected
      ? const _Notice(
          icon: Icons.sync,
          title: 'Reconnecting',
          text: 'You can draw again in a moment.',
        )
      : _controller.isFull
      ? const _Notice(
          icon: Icons.warning_amber_rounded,
          title: 'This board is full',
          text: 'Erase something to draw more.',
        )
      : null;

  /// For a phone held upright.
  Widget _twoRows(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      _Panel(
        child: Wrap(
          alignment: WrapAlignment.spaceAround,
          children: _tools(size: 44),
        ),
      ),
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        spacing: 8,
        children: [
          if (_controller.mayDraw)
            Flexible(child: _Panel(child: _pen(isWide: true))),
          _Panel(child: Row(children: _steps(size: 44))),
        ],
      ),
    ],
  );

  /// For a phone on its side.
  Widget _oneRow(BuildContext context) => Center(
    child: _Panel(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            ..._tools(size: 44),
            if (_controller.mayDraw) _pen(isWide: false),
            ..._steps(size: 44),
          ],
        ),
      ),
    ),
  );

  List<Widget> _tools({double size = 38}) => [
    for (final slot in _Slot.values.where(_isShown))
      _ToolButton(
        title: slot.title,
        letter: slot.key.keyLabel,
        tool: _toolOf(slot),
        hasTwo: slot.tools.length > 1,
        isChosen: _controller.tool == _toolOf(slot),
        size: size,
        onPressed: _controller.isConnected ? () => _choose(slot) : null,
      ),
  ];

  Widget _pen({required bool isWide, bool opensBeside = false}) => _PenButton(
    controller: _controller,
    isWide: isWide,
    opensBeside: opensBeside,
  );

  List<Widget> _steps({double size = 38}) {
    final style = _buttonOf(size);
    return [
      IconButton(
        tooltip: 'Undo (Ctrl+Z)',
        style: style,
        onPressed: _controller.canUndo ? _controller.undo : null,
        icon: const Icon(Icons.undo, size: 20),
      ),
      IconButton(
        tooltip: 'Redo (Ctrl+Shift+Z)',
        style: style,
        onPressed: _controller.canRedo ? _controller.redo : null,
        icon: const Icon(Icons.redo, size: 20),
      ),
    ];
  }
}

ButtonStyle _buttonOf(double size) => IconButton.styleFrom(
  fixedSize: Size.square(size),
  minimumSize: Size.square(size),
  padding: EdgeInsets.zero,
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
);

/// Holds tools, above whatever is on the board.
class _Panel extends StatelessWidget {
  const _Panel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: context.palette.panel,
    borderRadius: context.palette.corners,
    child: Padding(padding: const EdgeInsets.all(4), child: child),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.title, required this.text});

  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(10),
    child: Semantics(
      container: true,
      liveRegion: true,
      child: _Panel(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 14,
            children: [
              Icon(icon),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Muted(text),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Question extends StatelessWidget {
  const _Question({
    required this.title,
    required this.text,
    required this.action,
    required this.onCancel,
    required this.onAction,
  });

  final String title;
  final String text;
  final String action;
  final VoidCallback onCancel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => _QuestionPanel(
    title: title,
    onCancel: onCancel,
    content: Muted(text),
    isCancelFirst: true,
    action: FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: context.palette.leave,
        foregroundColor: context.palette.onLeave,
      ),
      onPressed: onAction,
      child: Text(action),
    ),
  );
}

class _NameQuestion extends StatefulWidget {
  const _NameQuestion({
    required this.name,
    required this.onCancel,
    required this.onName,
  });

  final String name;
  final VoidCallback onCancel;
  final ValueChanged<String> onName;

  @override
  State<_NameQuestion> createState() => _NameQuestionState();
}

class _NameQuestionState extends State<_NameQuestion> {
  late final _name = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    if (name.isNotEmpty) widget.onName(name);
  }

  @override
  Widget build(BuildContext context) => _QuestionPanel(
    title: 'Name of the board',
    onCancel: widget.onCancel,
    content: TextField(
      controller: _name,
      autofocus: true,
      maxLength: maxBoardName,
      decoration: const InputDecoration(labelText: 'Name'),
      onSubmitted: (_) => _save(),
    ),
    action: FilledButton(onPressed: _save, child: const Text('Save')),
  );
}

class _QuestionPanel extends StatelessWidget {
  const _QuestionPanel({
    required this.title,
    required this.content,
    required this.action,
    required this.onCancel,
    this.isCancelFirst = false,
  });

  final String title;
  final Widget content;
  final Widget action;
  final VoidCallback onCancel;

  /// Whether "Enter" does nothing at first, for what can't be undone.
  final bool isCancelFirst;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(10),
    child: CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): onCancel},
      child: Semantics(
        container: true,
        liveRegion: true,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: _Panel(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  content,
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton(
                        autofocus: isCancelFirst,
                        onPressed: onCancel,
                        child: const Text('Cancel'),
                      ),
                      action,
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.title,
    required this.letter,
    required this.tool,
    required this.hasTwo,
    required this.isChosen,
    required this.size,
    required this.onPressed,
  });

  final String title;

  /// The key that chooses it.
  final String letter;
  final BoardTool tool;
  final bool hasTwo;
  final bool isChosen;
  final double size;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (name, icon) = switch (tool) {
      BoardTool.move => (title, Icons.open_with),
      BoardTool.pen => (title, Icons.edit_outlined),
      BoardTool.line => ('Line', Icons.horizontal_rule),
      BoardTool.arrow => ('Arrow', Icons.arrow_right_alt),
      BoardTool.rectangle => ('Rectangle', Icons.crop_square),
      BoardTool.ellipse => ('Ellipse', Icons.circle_outlined),
      BoardTool.text => (title, Icons.title),
      BoardTool.eraser => (title, null),
      BoardTool.pointer => (title, Icons.filter_tilt_shift),
    };
    final other = switch (tool) {
      BoardTool.line => 'an arrow',
      BoardTool.arrow => 'a line',
      BoardTool.rectangle => 'an ellipse',
      _ => 'a rectangle',
    };
    return Semantics(
      selected: isChosen,
      child: IconButton(
        tooltip: hasTwo && isChosen
            ? '$name ($letter). Press again for $other'
            : '$name ($letter)',
        style: _buttonOf(size).copyWith(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: palette.corners),
          ),
          backgroundColor: isChosen
              ? WidgetStatePropertyAll(palette.accent)
              : null,
          foregroundColor: isChosen
              ? WidgetStatePropertyAll(palette.onAccent)
              : null,
        ),
        onPressed: onPressed,
        icon: icon == null ? const _EraserIcon() : Icon(icon, size: 20),
      ),
    );
  }
}

/// The icon font has no eraser.
class _EraserIcon extends StatelessWidget {
  const _EraserIcon();

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size.square(20),
    painter: _EraserPainter(IconTheme.of(context).color!),
  );
}

class _EraserPainter extends CustomPainter {
  const _EraserPainter(this.colour);

  final Color colour;

  @override
  void paint(Canvas canvas, Size size) => canvas
    ..scale(size.width / 24)
    ..drawPath(
      Path()
        ..addPolygon(const [
          Offset(4, 15),
          Offset(13, 5),
          Offset(20, 11),
          Offset(12, 20),
          Offset(8, 20),
        ], true)
        ..moveTo(9, 9.5)
        ..relativeLineTo(7, 6)
        ..moveTo(12, 20)
        ..relativeLineTo(8, 0),
      Paint()
        ..color = colour
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 2,
    );

  @override
  bool shouldRepaint(_EraserPainter old) => old.colour != colour;
}

/// Shows the color and the width, and opens a small window to choose others.
class _PenButton extends StatelessWidget {
  const _PenButton({
    required this.controller,
    required this.isWide,
    required this.opensBeside,
  });

  final BoardController controller;

  /// Whether it says in words what is chosen.
  final bool isWide;

  /// Whether the window opens beside the button, so that it covers no tool below it.
  final bool opensBeside;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final width = controller.width.title.toLowerCase();
    final chosen = '${controller.colour.title}, $width';
    return MenuAnchor(
      style: opensBeside
          ? const MenuStyle(alignment: AlignmentDirectional.topEnd)
          : null,
      alignmentOffset: opensBeside ? const Offset(10, 0) : null,
      menuChildren: [
        Padding(
          padding: const EdgeInsets.all(4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final colour in BoardColour.values)
                Semantics(
                  selected: colour == controller.colour,
                  child: IconButton(
                    tooltip: colour.title,
                    style: _buttonOf(40),
                    onPressed: () => controller.colour = colour,
                    icon: _Swatch(
                      colour.colour,
                      isChosen: colour == controller.colour,
                    ),
                  ),
                ),
            ],
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final width in BoardWidth.values)
              Semantics(
                selected: width == controller.width,
                child: TextButton.icon(
                  style: width == controller.width
                      ? TextButton.styleFrom(backgroundColor: palette.line)
                      : null,
                  onPressed: () => controller.width = width,
                  icon: Icon(Icons.circle, size: 3 + width.line / 12),
                  label: Text(width.title),
                ),
              ),
          ],
        ),
      ],
      builder: (context, menu, _) {
        void toggle() => menu.isOpen ? menu.close() : menu.open();
        final onPressed = controller.canDraw ? toggle : null;
        final swatch = _Swatch(controller.colour.colour);
        return isWide
            ? Tooltip(
                message: 'Color and width',
                child: TextButton.icon(
                  style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
                  onPressed: onPressed,
                  icon: swatch,
                  label: Text(chosen, overflow: TextOverflow.ellipsis),
                ),
              )
            : IconButton(
                tooltip: 'Color and width: $chosen',
                style: _buttonOf(38),
                onPressed: onPressed,
                icon: swatch,
              );
      },
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch(this.colour, {this.isChosen = false});

  final Color colour;
  final bool isChosen;

  @override
  Widget build(BuildContext context) => Container(
    width: 26,
    height: 26,
    decoration: BoxDecoration(
      color: colour,
      shape: BoxShape.circle,
      border: Border.all(
        color: isChosen ? context.palette.text : context.palette.muted,
        width: isChosen ? 3 : 1,
      ),
    ),
  );
}
