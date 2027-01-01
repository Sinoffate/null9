import 'package:material_ui/material_ui.dart';

import '../../recording/recording_parts.dart';
import '../../theme/palette.dart';
import 'game_colours.dart';
import '../scene_fonts.dart';

/// The letters of the game, for its own words. Their dots are 2 pixels wide in this size, so
/// they stay sharp. For numbers, and for letters that they lack, the app's stand in.
TextStyle gameText({double size = 22, Color color = GameColours.text}) =>
    TextStyle(
      fontFamily: SceneFont.pixelifySans.family,
      fontFamilyFallback: const [Palette.textFont],
      fontSize: size,
      fontWeight: FontWeight.w500,
      height: 1.2,
      color: color,
    );

/// The letters of the app, for what people wrote themselves, such as names. Those have to be
/// as easy to read as anywhere else.
TextStyle nameText({
  double size = 17,
  FontWeight weight = FontWeight.bold,
  Color color = GameColours.text,
}) => TextStyle(
  fontFamily: SceneFont.standIn ?? Palette.textFont,
  fontSize: size,
  fontWeight: weight,
  height: 1.2,
  color: color,
);

/// A window with the thick frame of the game.
class GameWindow extends StatelessWidget {
  const GameWindow({
    super.key,
    this.padding = EdgeInsets.zero,
    required this.child,
  });

  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    Widget frame(Color colour, double width, Widget child) => ColoredBox(
      color: colour,
      child: Padding(padding: EdgeInsets.all(width), child: child),
    );
    return frame(
      GameColours.night,
      4,
      frame(
        GameColours.frame,
        4,
        frame(
          GameColours.innerFrame,
          3,
          Material(
            color: GameColours.window,
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// Something to choose. An arrow stands before it while someone points at it, has reached
/// it with the keyboard, or has it open.
class GameOption extends StatefulWidget {
  const GameOption(
    this.text, {
    super.key,
    this.note = '',
    this.spoken,
    this.isOpen = false,
    this.colour = GameColours.text,
    this.sign,
    this.takesFocus = false,
    required this.onPressed,
  }) : isName = false;

  /// For something that a person gave its name.
  const GameOption.named(
    this.text, {
    super.key,
    this.note = '',
    this.sign,
    required this.onPressed,
  }) : isName = true,
       isOpen = false,
       spoken = null,
       colour = GameColours.text,
       takesFocus = false;

  final String text;
  final bool isName;

  /// Such as how many messages are new.
  final String note;

  /// What a screen reader says, where [text] is a joke.
  final String? spoken;
  final bool isOpen;
  final Color colour;

  /// That someone records there.
  final String? sign;

  /// Whether the keyboard begins here if it is nowhere else.
  final bool takesFocus;

  /// Null where it can't be used now.
  final VoidCallback? onPressed;

  @override
  State<GameOption> createState() => _GameOptionState();
}

class _GameOptionState extends State<GameOption> {
  bool _isPointedAt = false;
  bool _hasFocus = false;
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _press() {
    // The arrow goes along with a click too.
    _focus.requestFocus();
    widget.onPressed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final isEnabled = widget.onPressed != null;
    final isMarked = isEnabled && (_isPointedAt || _hasFocus);
    final option = Semantics(
      button: true,
      enabled: isEnabled,
      selected: widget.isOpen,
      label: [
        widget.spoken ?? widget.text,
        if (widget.note.isNotEmpty) widget.note,
        ?widget.sign,
      ].join(', '),
      excludeSemantics: true,
      onTap: isEnabled ? _press : null,
      child: InkWell(
        focusNode: _focus,
        autofocus: widget.takesFocus,
        onTap: isEnabled ? _press : null,
        onHover: (isOver) => setState(() => _isPointedAt = isOver),
        onFocusChange: (has) => setState(() => _hasFocus = has),
        hoverColor: Colors.transparent,
        focusColor: Colors.transparent,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: Theme.of(context).platform == TargetPlatform.android
                ? 48
                : 40,
          ),
          child: Row(
            children: [
              SizedBox(
                width: 28,
                child: isMarked || widget.isOpen
                    ? const Center(child: _Arrow())
                    : null,
              ),
              Expanded(
                // What stands behind a long name goes below it, and is never cut.
                child: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      widget.text,
                      overflow: TextOverflow.ellipsis,
                      style: (widget.isName ? nameText : gameText)(
                        color: !isEnabled
                            ? GameColours.muted
                            : isMarked
                            ? GameColours.gold
                            : widget.colour,
                      ),
                    ),
                    if (widget.note.isNotEmpty)
                      Text(
                        widget.note,
                        style: nameText(
                          size: 15,
                          weight: FontWeight.normal,
                          color: GameColours.muted,
                        ),
                      ),
                  ],
                ),
              ),
              if (widget.sign case final sign?)
                Tooltip(
                  message: sign,
                  excludeFromSemantics: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Icon(
                      recordingIcon,
                      size: 18,
                      color: GameColours.warningIn(context),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    final spoken = widget.spoken;
    return spoken == null
        ? option
        : Tooltip(message: spoken, excludeFromSemantics: true, child: option);
  }
}

class _Arrow extends StatelessWidget {
  const _Arrow();

  @override
  Widget build(BuildContext context) =>
      const CustomPaint(size: Size(12, 16), painter: _ArrowPainter());
}

class _ArrowPainter extends CustomPainter {
  const _ArrowPainter();

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    Path()
      ..lineTo(size.width, size.height / 2)
      ..lineTo(0, size.height)
      ..close(),
    Paint()..color = GameColours.gold,
  );

  @override
  bool shouldRepaint(_ArrowPainter old) => false;
}

/// A bar that is full at 1.
class GameBar extends StatelessWidget {
  const GameBar(this.part, {super.key, required this.colour, this.height = 12});

  final double part;
  final Color colour;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
    height: height,
    color: GameColours.night,
    alignment: Alignment.centerLeft,
    child: FractionallySizedBox(
      widthFactor: part.clamp(0, 1),
      heightFactor: 1,
      child: ColoredBox(color: colour),
    ),
  );
}
