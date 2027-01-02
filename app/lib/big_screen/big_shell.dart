import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'big_screen.dart';
import 'pad_sign.dart';
import 'pads.dart';
import 'pick.dart';

/// Stands around the whole app. On the big screen it draws everything in proportion to the
/// screen, keeps the panel of the call beside every page and every window, and says at the
/// bottom what the buttons do. Otherwise it leaves the app as it is.
class BigShell extends StatefulWidget {
  const BigShell({super.key, required this.screen, required this.child});

  final BigScreen screen;

  /// Every page and window of the app.
  final Widget child;

  /// The smallest size that everything is drawn for. The screen then makes it larger.
  static const least = Size(1280, 720);

  /// What stays free at the edges, because some TVs cut it off.
  static const edge = 64.0, top = 38.0;

  /// The width of what stands beside the pages, and the room before it.
  static const besideWidth = 360.0, gap = 36.0;

  /// The room for the bottom line.
  static const below = 88.0;

  /// The windows of the normal view have text from 14 to 16.
  static const textScale = 1.45;

  @override
  State<BigShell> createState() => _BigShellState();
}

class _BigShellState extends State<BigShell> {
  /// Keeps the app as it is when the shell comes or goes.
  final _app = GlobalKey();

  BigScreen get _screen => widget.screen;

  /// Each is kept, because a new theme has every page and window drawn again. `Theme.of`
  /// itself answers with a new one each time.
  final _themes = Expando<ThemeData>();

  @override
  Widget build(BuildContext context) => BigScreenScope(
    screen: _screen,
    child: ListenableBuilder(
      listenable: _screen,
      builder: (context, _) {
        final app = KeyedSubtree(key: _app, child: widget.child);
        final view = _screen.view;
        return view == null ? app : _large(context, view, app);
      },
    ),
  );

  Widget _large(BuildContext context, BigView view, Widget app) {
    final theme = Theme.of(context);
    final palette = context.palette;
    final large = _themes[palette] ??= _themeOf(theme, palette);
    final screen = MediaQuery.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        const least = BigShell.least;
        final scale = min(
          box.maxWidth / least.width,
          box.maxHeight / least.height,
        );
        final size = box.biggest / scale;
        final isFull = view.isFull && !view.isAsking && !_screen.hasWindow;
        final page = isFull
            ? size
            : Size(
                size.width -
                    BigShell.edge -
                    BigShell.besideWidth -
                    BigShell.gap / 2,
                size.height - BigShell.below,
              );
        return FittedBox(
          fit: BoxFit.fill,
          child: SizedBox.fromSize(
            size: size,
            child: MediaQuery(
              data: screen.copyWith(
                size: size,
                devicePixelRatio: screen.devicePixelRatio * scale,
                padding: EdgeInsets.zero,
                viewPadding: EdgeInsets.zero,
              ),
              child: Theme(
                data: large,
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerHover: (_) => _screen.used(BigDevice.mouse),
                  onPointerDown: (_) => _screen.used(BigDevice.mouse),
                  child: Material(
                    color: palette.main,
                    child: SelectionRing(
                      colour: palette.text,
                      onNothing: _screen.selectFirst,
                      child: Stack(
                        children: [
                          Positioned(
                            left: 0,
                            top: 0,
                            width: page.width,
                            height: page.height,
                            child: MediaQuery(
                              data: screen.copyWith(
                                size: page,
                                devicePixelRatio:
                                    screen.devicePixelRatio * scale,
                                padding: EdgeInsets.zero,
                                viewPadding: EdgeInsets.zero,
                                viewInsets: EdgeInsets.zero,
                                textScaler: LargerText(
                                  screen.textScaler,
                                  BigShell.textScale,
                                ),
                              ),
                              child: LargeForm(
                                child: FocusScope(
                                  node: _screen.page,
                                  child: app,
                                ),
                              ),
                            ),
                          ),
                          if (!isFull) ...[
                            Positioned(
                              right: BigShell.edge,
                              top: BigShell.top,
                              bottom: BigShell.below,
                              width: BigShell.besideWidth,
                              child: FocusScope(
                                node: _screen.beside,
                                child: Builder(builder: view.side),
                              ),
                            ),
                            Positioned(
                              left: BigShell.edge,
                              right: BigShell.edge,
                              bottom: BigShell.top,
                              height: 34,
                              child: BottomLine(screen: _screen),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// The usual theme, with buttons that look like everything else when they are selected.
  static ThemeData _themeOf(ThemeData theme, Palette palette) {
    ButtonStyle large(ButtonStyle? style) {
      WidgetStateProperty<Color?> whenSelected(
        Color colour,
        WidgetStateProperty<Color?>? otherwise,
      ) => WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? colour
            : otherwise?.resolve(states),
      );
      return (style ?? const ButtonStyle()).copyWith(
        backgroundColor: whenSelected(palette.text, style?.backgroundColor),
        foregroundColor: whenSelected(palette.main, style?.foregroundColor),
        iconColor: whenSelected(palette.main, style?.iconColor),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        minimumSize: const WidgetStatePropertyAll(Size(64, 64)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        ),
      );
    }

    return theme.copyWith(
      focusColor: palette.text.withValues(alpha: 0.2),
      // A window stands beside the panel of the call, as large as there is room.
      dialogTheme: theme.dialogTheme.copyWith(
        alignment: Alignment.centerLeft,
        insetPadding: const EdgeInsets.fromLTRB(
          BigShell.edge,
          30,
          BigShell.gap / 2,
          0,
        ),
        constraints: const BoxConstraints(minWidth: 400),
      ),
      scrollbarTheme: theme.scrollbarTheme.copyWith(
        thumbVisibility: const WidgetStatePropertyAll(true),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: large(theme.filledButtonTheme.style),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: large(theme.outlinedButtonTheme.style),
      ),
      textButtonTheme: TextButtonThemeData(
        style: large(theme.textButtonTheme.style),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: large(theme.iconButtonTheme.style),
      ),
    );
  }
}

/// [_text], and so many times larger again.
class LargerText extends TextScaler {
  const LargerText(this._text, this._times);

  final TextScaler _text;
  final double _times;

  @override
  double scale(double fontSize) => _text.scale(fontSize * _times);

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is LargerText && other._text == _text && other._times == _times;

  @override
  int get hashCode => Object.hash(_text, _times);
}

/// What the buttons do now.
class BottomLine extends StatelessWidget {
  const BottomLine({super.key, required this.screen, this.back});

  final BigScreen screen;

  /// In place of what the page says about "back".
  final String? back;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ListenableBuilder(
      listenable: Listenable.merge([screen, FocusManager.instance]),
      builder: (context, _) {
        final now = FocusManager.instance.primaryFocus?.context;
        final pick = now == null ? null : Pick.at(now);
        final select = pick == null ? 'Select' : pick.hint;
        final isAsking = screen.hasWindow || (screen.view?.isAsking ?? false);
        final back = isAsking
            ? 'Close'
            : this.back ?? screen.view?.backHint ?? 'Back';
        final hints = [
          if (pick?.onTurn != null) (null, 'Change'),
          if (select != null) (PadButton.select, select),
          (PadButton.back, back),
          if (screen.device == BigDevice.pad) ...[
            if (screen.home?.holdsToTalk ?? false)
              (PadButton.mute, 'Hold to talk')
            else if (screen.home?.mute != null)
              (PadButton.mute, 'Mute'),
            if (screen.home?.deafen != null) (PadButton.deafen, 'Deafen'),
          ],
        ];
        return FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            spacing: 34,
            children: [
              for (final (button, words) in hints)
                Row(
                  spacing: 10,
                  children: [
                    if (button == null)
                      RotatedBox(
                        quarterTurns: pick!.isUpright ? 1 : 0,
                        child: Icon(Icons.code, size: 30, color: palette.muted),
                      )
                    else
                      PadSign(
                        button: button,
                        screen: screen,
                        colour: palette.muted,
                      ),
                    Text(
                      words,
                      style: TextStyle(fontSize: 20, color: palette.muted),
                    ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}

/// The second line around whatever is selected. It looks after every frame, because pages
/// scroll and change under the selection.
class SelectionRing extends StatefulWidget {
  const SelectionRing({
    super.key,
    required this.colour,
    required this.onNothing,
    required this.child,
  });

  final Color colour;

  /// Called when nothing is selected, or what was selected is gone.
  final VoidCallback onNothing;
  final Widget child;

  @override
  State<SelectionRing> createState() => _SelectionRingState();
}

class _SelectionRingState extends State<SelectionRing> {
  final _where = ValueNotifier<Rect?>(null);

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_soon);
    WidgetsBinding.instance.addPostFrameCallback(_look);
  }

  void _soon() => WidgetsBinding.instance.ensureVisualUpdate();

  void _look(_) {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback(_look);
    final node = FocusManager.instance.primaryFocus;
    if (node == null || node is FocusScopeNode) {
      _where.value = null;
      // Focus moves by itself at the end of this.
      scheduleMicrotask(() {
        final now = FocusManager.instance.primaryFocus;
        if (mounted && (now == null || now is FocusScopeNode)) {
          widget.onNothing();
        }
      });
      return;
    }
    final here = context.findRenderObject();
    final there = node.context?.findRenderObject();
    if (here is! RenderBox || there is! RenderBox || !there.attached) return;
    // As the controls of a stream after a while.
    if (node.context!.findAncestorWidgetOfExactType<Offstage>()?.offstage ??
        false) {
      _where.value = null;
      return;
    }
    if (!there.hasSize) return;
    _where.value = MatrixUtils.transformRect(
      there.getTransformTo(here),
      Offset.zero & there.size,
    );
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_soon);
    _where.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: _Ring(_where, widget.colour),
    child: widget.child,
  );
}

class _Ring extends CustomPainter {
  _Ring(this.where, this.colour) : super(repaint: where);

  final ValueNotifier<Rect?> where;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = where.value;
    if (rect == null) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.inflate(6), const Radius.circular(20)),
      Paint()
        ..color = colour
        ..strokeWidth = 4
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_Ring old) => old.colour != colour || old.where != where;
}
