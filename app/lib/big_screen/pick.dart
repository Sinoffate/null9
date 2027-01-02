import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// Something on the big screen that can be selected. While it is, it is filled with the
/// colour of text, and what is on it has the colour of the background.
class Pick extends StatefulWidget {
  const Pick({
    super.key,
    required this.label,
    required this.child,
    this.onSelect,
    this.onTurn,
    this.isUpright = false,
    this.onHold,
    this.onLetGo,
    this.onSelected,
    this.hint,
    this.colour,
    this.ink,
    this.padding = const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
    this.minHeight = 76,
    this.isFirst = false,
    this.value,
    this.focusNode,
  });

  /// What a screen reader says: the thing, its kind and its state.
  final String label;
  final String? value;
  final Widget child;

  /// Null does nothing, and the bottom line then says nothing about it.
  final VoidCallback? onSelect;

  /// Takes left (-1) and right (1) for itself.
  final void Function(int step)? onTurn;

  /// Whether it takes up (1) and down (-1) instead, because it stands in a row with others.
  final bool isUpright;

  /// Says when it is held, for a button to talk. Takes the place of [onSelect].
  final void Function(bool isHeld)? onHold;

  /// Called in place of `onHold(false)` when something else than the person ended it, such as
  /// a window that opened over this or another program in front. What it closes has to close
  /// at once.
  final VoidCallback? onLetGo;

  /// Called when it becomes selected.
  final VoidCallback? onSelected;

  /// What "select" does, for the bottom line.
  final String? hint;
  final Color? colour;
  final Color? ink;
  final EdgeInsets padding;
  final double minHeight;

  /// Whether it is selected when its page opens.
  final bool isFirst;

  /// For whoever moves the selection itself.
  final FocusNode? focusNode;

  static PickState? at(BuildContext context) =>
      context.findAncestorStateOfType<PickState>();

  @override
  State<Pick> createState() => PickState();
}

class PickState extends State<Pick> {
  /// What is selected now. Unlike [Pick.at], this can be asked while a page is replaced.
  static PickState? get selected => _selected;
  static PickState? _selected;

  var _isSelected = false;

  @override
  void deactivate() {
    if (_selected == this) _selected = null;
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    if (_isSelected) _selected = this;
  }

  void Function(int step)? get onTurn => widget.onTurn;
  bool get isUpright => widget.isUpright;
  bool get isHeldToTalk => widget.onHold != null;
  String? get hint =>
      widget.onSelect == null && !isHeldToTalk ? null : widget.hint ?? 'Select';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ink = _isSelected ? palette.main : widget.ink ?? palette.text;
    final hold = widget.onHold;
    return Semantics(
      container: true,
      button: widget.onSelect != null || hold != null,
      slider: widget.onTurn != null,
      label: widget.label,
      value: widget.value,
      // Flutter wants all three or none. The new value is read out once it is there.
      increasedValue: widget.onTurn == null ? null : widget.value,
      decreasedValue: widget.onTurn == null ? null : widget.value,
      onIncrease: widget.onTurn == null ? null : () => widget.onTurn!(1),
      onDecrease: widget.onTurn == null ? null : () => widget.onTurn!(-1),
      onTap: widget.onSelect,
      excludeSemantics: true,
      child: FocusableActionDetector(
        focusNode: widget.focusNode,
        autofocus: widget.isFirst,
        mouseCursor: widget.onSelect == null && hold == null
            ? MouseCursor.defer
            : SystemMouseCursors.click,
        onFocusChange: (isSelected) {
          if (isSelected) {
            _selected = this;
          } else if (_selected == this) {
            _selected = null;
          }
          setState(() => _isSelected = isSelected);
          if (isSelected) widget.onSelected?.call();
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => widget.onSelect?.call(),
          ),
        },
        child: Builder(
          builder: (context) => _Holding(
            onHold: hold,
            onLetGo: widget.onLetGo,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onSelect == null
                  ? null
                  : () {
                      Focus.of(context).requestFocus();
                      widget.onSelect!();
                    },
              child: Container(
                constraints: BoxConstraints(minHeight: widget.minHeight),
                padding: widget.padding,
                decoration: BoxDecoration(
                  color: _isSelected
                      ? palette.text
                      : widget.colour ?? palette.panel,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: PickInk(
                  isSelected: _isSelected,
                  child: IconTheme.merge(
                    data: IconThemeData(color: ink, size: 28),
                    child: DefaultTextStyle.merge(
                      style: TextStyle(color: ink, fontSize: 26),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        widthFactor: 1,
                        heightFactor: 1,
                        child: widget.child,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Says when a mouse or a finger holds [child]. It lets go whenever it is unsure, and then
/// waits for a new touch.
class _Holding extends StatefulWidget {
  const _Holding({
    required this.onHold,
    required this.onLetGo,
    required this.child,
  });

  /// Null while it can't be held.
  final void Function(bool isHeld)? onHold;
  final VoidCallback? onLetGo;
  final Widget child;

  @override
  State<_Holding> createState() => _HoldingState();
}

class _HoldingState extends State<_Holding> with WidgetsBindingObserver {
  /// What holds it.
  int? _pointer;

  /// From when it was touched, because the widget may have none any more when it ends.
  VoidCallback? _letGo;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _stop();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Something opened over it.
    if (!(ModalRoute.isCurrentOf(context) ?? true)) _stop();
  }

  @override
  void didUpdateWidget(_Holding old) {
    super.didUpdateWidget(old);
    if (widget.onHold == null) _stop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  /// Stops without the person asking for it.
  void _stop() {
    if (_pointer == null) return;
    _pointer = null;
    // This also runs while widgets are built, and closing the microphone changes some.
    if (_letGo case final letGo?) scheduleMicrotask(letGo);
  }

  void _onDown(PointerDownEvent event) {
    final hold = widget.onHold;
    if (hold == null || _pointer != null) return;
    _pointer = event.pointer;
    _letGo = widget.onLetGo;
    hold(true);
  }

  void _onUp(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    widget.onHold?.call(false);
  }

  void _onCancel(PointerCancelEvent event) {
    if (event.pointer == _pointer) _stop();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _onDown,
    onPointerUp: _onUp,
    onPointerCancel: _onCancel,
    child: widget.child,
  );
}

/// Tells what is on a [Pick] whether that is selected, and so which colours can be read.
class PickInk extends InheritedWidget {
  const PickInk({super.key, required this.isSelected, required super.child});

  final bool isSelected;

  /// [colour], unless that would stand on the light fill of the selection.
  static Color of(BuildContext context, Color colour) {
    final ink = context.dependOnInheritedWidgetOfExactType<PickInk>();
    return ink?.isSelected ?? false ? context.palette.main : colour;
  }

  @override
  bool updateShouldNotify(PickInk old) => isSelected != old.isSelected;
}

/// Marks the answer of a question or message that changes nothing. The big screen selects it
/// first.
class Careful extends InheritedWidget {
  const Careful({super.key, required super.child});

  static bool isIn(BuildContext context) =>
      context.getInheritedWidgetOfExactType<Careful>() != null;

  @override
  bool updateShouldNotify(Careful old) => false;
}

/// Says that windows and messages below this have their large form.
class LargeForm extends InheritedWidget {
  const LargeForm({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LargeForm>() != null;

  @override
  bool updateShouldNotify(LargeForm old) => false;
}

/// Closes a message or a window. A small cross, and on the big screen a button with a word.
class CloseButtonOf extends StatelessWidget {
  const CloseButtonOf({
    super.key,
    required this.onPressed,
    this.tooltip = 'Close this message',
    this.word = 'Close',
  });

  final VoidCallback? onPressed;
  final String tooltip;
  final String word;

  @override
  Widget build(BuildContext context) => Careful(
    child: LargeForm.of(context)
        ? Tooltip(
            message: tooltip,
            child: OutlinedButton(onPressed: onPressed, child: Text(word)),
          )
        : IconButton(
            tooltip: tooltip,
            onPressed: onPressed,
            icon: const Icon(Icons.close),
          ),
  );
}
