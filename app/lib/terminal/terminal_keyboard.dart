import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'own_terminal.dart';
import 'terminal_part.dart';
import 'terminal_text.dart';

/// Gives all that the person types to the shell, but for a few keys with Ctrl and Shift.
class TerminalKeyboard extends StatefulWidget {
  const TerminalKeyboard({
    super.key,
    required this.terminal,
    required this.focus,
    required this.text,
    required this.font,
    required this.onLeave,
    required this.onCopy,
    required this.onPaste,
    required this.onReadLine,
    required this.child,
  });

  final OwnTerminal terminal;
  final FocusNode focus;

  /// What [child] shows, for the place of the cursor.
  final GlobalKey<TerminalTextState> text;
  final TerminalFont font;

  /// Ctrl+Shift+F6. Every other key without Ctrl and Shift goes to the shell, also Tab.
  final VoidCallback onLeave;
  final VoidCallback onCopy;
  final ValueChanged<String> onPaste;
  final VoidCallback onReadLine;
  final Widget child;

  @override
  State<TerminalKeyboard> createState() => _TerminalKeyboardState();
}

class _TerminalKeyboardState extends State<TerminalKeyboard>
    with TextInputClient {
  TextInputConnection? _input;

  /// What an input method has not finished yet, such as for Chinese.
  TextEditingValue _value = TextEditingValue.empty;

  @override
  void initState() {
    super.initState();
    widget.focus.addListener(_focusChanged);
  }

  @override
  void didUpdateWidget(TerminalKeyboard old) {
    super.didUpdateWidget(old);
    if (old.focus == widget.focus) return;
    old.focus.removeListener(_focusChanged);
    widget.focus.addListener(_focusChanged);
  }

  @override
  void dispose() {
    widget.focus.removeListener(_focusChanged);
    widget.terminal.hasKeyboard = false;
    _input?.close();
    super.dispose();
  }

  void _focusChanged() {
    widget.terminal.hasKeyboard = widget.focus.hasFocus;
    if (widget.focus.hasFocus) {
      _open();
    } else {
      _input?.close();
      _input = null;
      _value = TextEditingValue.empty;
    }
    setState(() {});
  }

  void _open() {
    if (_input?.attached ?? false) return;
    _input = TextInput.attach(
      this,
      TextInputConfiguration(
        viewId: View.of(context).viewId,
        inputType: TextInputType.multiline,
        inputAction: TextInputAction.newline,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
      ),
    )..setEditingState(_value = TextEditingValue.empty);
    _input!.show();
    _place();
  }

  /// The window of an input method opens beside the cursor.
  void _place() {
    final input = _input;
    final box = context.findRenderObject() as RenderBox?;
    if (input == null || !input.attached || box == null || !box.hasSize) return;
    input.setEditableSizeAndTransform(box.size, box.getTransformTo(null));
    final cursor = widget.text.currentState?.cursorBox;
    if (cursor == null) return;
    input
      ..setComposingRect(cursor)
      ..setCaretRect(cursor)
      ..updateStyle(
        TextInputStyle(
          fontSize: widget.font.size,
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.left,
        ),
      );
  }

  // Keys

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    // The release of a key that the shell got must not reach a button.
    if (event is KeyUpEvent) return KeyEventResult.skipRemainingHandlers;
    final keys = HardwareKeyboard.instance;
    final ctrl = keys.isControlPressed;
    final shift = keys.isShiftPressed;
    final key = event.logicalKey;
    if (ctrl && shift && !keys.isAltPressed) {
      final own = switch (key) {
        LogicalKeyboardKey.f6 => widget.onLeave,
        LogicalKeyboardKey.keyC => widget.onCopy,
        LogicalKeyboardKey.keyV => _paste,
        LogicalKeyboardKey.keyL => widget.onReadLine,
        _ => null,
      };
      if (own != null) {
        if (event is KeyDownEvent) own();
        return KeyEventResult.handled;
      }
    }
    // An input method that is not done needs them itself, such as Enter and the arrows.
    if (_value.text.isNotEmpty) return KeyEventResult.skipRemainingHandlers;
    final pressed = _keyOf(event, ctrl: ctrl, shift: shift);
    if (pressed == null) return KeyEventResult.skipRemainingHandlers;
    widget.terminal.press(pressed);
    widget.text.currentState?.backToNow();
    return KeyEventResult.handled;
  }

  static final _names = {
    LogicalKeyboardKey.enter: TerminalKeyName.enter,
    LogicalKeyboardKey.numpadEnter: TerminalKeyName.enter,
    LogicalKeyboardKey.tab: TerminalKeyName.tab,
    LogicalKeyboardKey.backspace: TerminalKeyName.backspace,
    LogicalKeyboardKey.escape: TerminalKeyName.escape,
    LogicalKeyboardKey.arrowUp: TerminalKeyName.up,
    LogicalKeyboardKey.arrowDown: TerminalKeyName.down,
    LogicalKeyboardKey.arrowRight: TerminalKeyName.right,
    LogicalKeyboardKey.arrowLeft: TerminalKeyName.left,
    LogicalKeyboardKey.home: TerminalKeyName.home,
    LogicalKeyboardKey.end: TerminalKeyName.end,
    LogicalKeyboardKey.insert: TerminalKeyName.insert,
    LogicalKeyboardKey.delete: TerminalKeyName.delete,
    LogicalKeyboardKey.pageUp: TerminalKeyName.pageUp,
    LogicalKeyboardKey.pageDown: TerminalKeyName.pageDown,
  };

  /// The keys of the number block when they type no numbers.
  static final _otherNames = {
    LogicalKeyboardKey.numpad8: TerminalKeyName.up,
    LogicalKeyboardKey.numpad2: TerminalKeyName.down,
    LogicalKeyboardKey.numpad6: TerminalKeyName.right,
    LogicalKeyboardKey.numpad4: TerminalKeyName.left,
    LogicalKeyboardKey.numpad7: TerminalKeyName.home,
    LogicalKeyboardKey.numpad1: TerminalKeyName.end,
    LogicalKeyboardKey.numpad0: TerminalKeyName.insert,
    LogicalKeyboardKey.numpadDecimal: TerminalKeyName.delete,
    LogicalKeyboardKey.numpad9: TerminalKeyName.pageUp,
    LogicalKeyboardKey.numpad3: TerminalKeyName.pageDown,
  };

  static const _functions = [
    LogicalKeyboardKey.f1,
    LogicalKeyboardKey.f2,
    LogicalKeyboardKey.f3,
    LogicalKeyboardKey.f4,
    LogicalKeyboardKey.f5,
    LogicalKeyboardKey.f6,
    LogicalKeyboardKey.f7,
    LogicalKeyboardKey.f8,
    LogicalKeyboardKey.f9,
    LogicalKeyboardKey.f10,
    LogicalKeyboardKey.f11,
    LogicalKeyboardKey.f12,
  ];

  /// Null for a key that types a character, which comes as text, and for one that does
  /// nothing by itself.
  TerminalKey? _keyOf(
    KeyEvent event, {
    required bool ctrl,
    required bool shift,
  }) {
    final keys = HardwareKeyboard.instance;
    final alt = keys.isAltPressed;
    final key = event.logicalKey;
    final other = event.character == null ? _otherNames[key] : null;
    if (_names[key] ?? other case final name?) {
      return TerminalKey(name, ctrl: ctrl, alt: alt, shift: shift);
    }
    final function = _functions.indexOf(key);
    if (function >= 0) {
      return TerminalKey.f(function + 1, ctrl: ctrl, alt: alt, shift: shift);
    }
    if (!ctrl && !alt) return null;
    final typed = event.character;
    final isText =
        typed != null &&
        typed.isNotEmpty &&
        typed.codeUnits.every((unit) => unit >= 0x20 && unit != 0x7f);
    // Windows reports AltGr as both. What it types is text.
    if (isText && ctrl && alt) return null;
    final label = key.keyLabel;
    final char = isText && !ctrl
        ? typed
        : key == LogicalKeyboardKey.space
        ? ' '
        : label.toLowerCase();
    if (char.runes.length != 1) return null;
    return TerminalKey.char(char, ctrl: ctrl, alt: alt, shift: shift);
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (mounted && text != null && text.isNotEmpty) widget.onPaste(text);
  }

  // Text

  @override
  TextEditingValue get currentTextEditingValue => _value;

  @override
  void updateEditingValue(TextEditingValue value) {
    if (value.isComposingRangeValid && !value.composing.isCollapsed) {
      setState(() => _value = value);
      return;
    }
    final text = value.text;
    setState(() => _value = TextEditingValue.empty);
    if (text.isEmpty) return;
    widget.terminal.type(text);
    widget.text.currentState?.backToNow();
    _input?.setEditingState(_value);
  }

  @override
  void performAction(TextInputAction action) =>
      widget.terminal.press(const TerminalKey(TerminalKeyName.enter));

  @override
  void connectionClosed() => _input = null;

  // What only a text field needs.
  @override
  AutofillScope? get currentAutofillScope => null;
  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}
  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {}
  @override
  void showAutocorrectionPromptRect(int start, int end) {}

  @override
  Widget build(BuildContext context) {
    final unfinished = _value.text;
    return Focus(
      focusNode: widget.focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) {
          if (!widget.focus.hasFocus) widget.focus.requestFocus();
        },
        child: ListenableBuilder(
          listenable: widget.terminal.screen,
          builder: (context, child) {
            if (_input != null) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _place();
              });
            }
            final cursor = widget.text.currentState?.cursorBox;
            return Stack(
              fit: StackFit.expand,
              children: [
                child!,
                if (unfinished.isNotEmpty)
                  Positioned(
                    left: cursor?.left ?? 8,
                    top: cursor?.top ?? 8,
                    child: Text(
                      unfinished,
                      textScaler: TextScaler.noScaling,
                      style: TerminalFont.style(widget.font.size).copyWith(
                        color: Color(0xff000000 | terminalNormal.$1),
                        backgroundColor: Color(0xff000000 | terminalNormal.$2),
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
              ],
            );
          },
          child: widget.child,
        ),
      ),
    );
  }
}
