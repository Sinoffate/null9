import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';

/// Lets a person choose the key or mouse button they hold to talk, and says what
/// will not work on their system.
class TalkKeySettings extends StatefulWidget {
  const TalkKeySettings({
    super.key,
    required this.chosen,
    required this.onChosen,
    required this.system,
    this.lastResult,
    this.onOpenDesktopSettings,
  });

  final HoldTrigger? chosen;
  final ValueChanged<HoldTrigger> onChosen;
  final KeySystem system;

  /// What came of watching [chosen], once that was tried.
  final StartResult? lastResult;

  /// Opens the desktop's own shortcut settings, on Wayland.
  final VoidCallback? onOpenDesktopSettings;

  @override
  State<TalkKeySettings> createState() => _TalkKeySettingsState();
}

class _TalkKeySettingsState extends State<TalkKeySettings> {
  final _focus = FocusNode();
  var _isListening = false;
  String? _problem;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _listen() {
    setState(() {
      _isListening = true;
      _problem = null;
    });
    _focus.requestFocus();
  }

  void _choose(HoldTrigger? trigger) {
    final onWayland = widget.system == KeySystem.wayland;
    final String? problem;
    if (trigger == null) {
      problem = 'That key can not be used. Try another one.';
    } else if (onWayland &&
        (trigger is! HoldKey || trigger.shortcutName == null)) {
      problem =
          'Your desktop can not use ${trigger.label} for this. '
          'Try a key such as F9.';
    } else {
      problem = null;
    }
    setState(() {
      _problem = problem;
      _isListening = problem != null;
    });
    if (problem == null) widget.onChosen(trigger!);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!_isListening) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        setState(() {
          _isListening = false;
          _problem = null;
        });
      } else {
        _choose(HoldKey.fromUsb(event.physicalKey.usbHidUsage));
      }
    }
    // Keep the key from also pressing a button or moving the focus.
    return KeyEventResult.handled;
  }

  void _onPointer(PointerDownEvent event) {
    if (!_isListening) return;
    final button = switch (event.buttons) {
      kMiddleMouseButton => HoldButton.middle,
      kBackMouseButton => HoldButton.back,
      kForwardMouseButton => HoldButton.forward,
      _ => null,
    };
    if (button != null) _choose(button);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.system == KeySystem.none) {
      return const Text('Push to talk with a key needs a computer.');
    }
    final text = Theme.of(context).textTheme;
    final chosen = widget.chosen;
    final result = widget.lastResult;
    final name = switch (result) {
      Watching(:final chosenByDesktop?) => chosenByDesktop,
      _ => chosen?.label ?? 'Not chosen yet',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Text('Hold to talk: $name', style: text.titleSmall),
        Listener(
          onPointerDown: _onPointer,
          child: Focus(
            focusNode: _focus,
            onKeyEvent: _onKey,
            onFocusChange: (hasFocus) {
              if (!hasFocus && _isListening) {
                setState(() => _isListening = false);
              }
            },
            child: OutlinedButton(
              onPressed: _isListening ? () {} : _listen,
              child: Text(
                _isListening
                    ? 'Press a key or mouse button. Esc cancels.'
                    : 'Choose a key',
              ),
            ),
          ),
        ),
        if (_problem ?? _resultProblem(result) case final problem?)
          Semantics(
            liveRegion: true,
            child: Text(
              problem,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (result is NoKeyChosen && widget.onOpenDesktopSettings != null)
          TextButton(
            onPressed: widget.onOpenDesktopSettings,
            child: const Text("Open the desktop's shortcut settings"),
          ),
        if (chosen is HoldKey && chosen.typesText)
          Text(
            widget.system == KeySystem.wayland
                ? '${chosen.label} will stop typing in every app while Null9 '
                      'uses it.'
                : '${chosen.label} also types, so typing it opens your '
                      'microphone.',
            style: text.bodySmall,
          ),
        Text(_limits(widget.system), style: text.bodySmall),
      ],
    );
  }

  static String? _resultProblem(StartResult? result) => switch (result) {
    null || Watching() => null,
    NoKeyChosen() => 'Your desktop has no key for this yet.',
    Refused() =>
      'Your desktop did not allow this key. Choose it again to retry.',
    CannotWatch(reason: CannotWatchReason.stopped) => null,
    CannotWatch(reason: CannotWatchReason.noShortcutService) =>
      'Your desktop has no way to use a key while another app is in front. Use '
          '"When I speak" instead, or an X11 session.',
    CannotWatch(reason: CannotWatchReason.triggerNotSupported) =>
      'Your desktop can not use this key. Try a key such as F9.',
    CannotWatch(reason: CannotWatchReason.systemError) =>
      'The system did not let Null9 use this key.',
  };

  static String _limits(KeySystem system) => switch (system) {
    KeySystem.windows =>
      'Does not work while an app that runs as administrator is in front.',
    KeySystem.wayland =>
      'On Wayland, some desktops cut you off when you press or let go of other '
          'keys, and your microphone can stay open for up to 10 seconds after '
          'you let go. An X11 session has neither problem.',
    KeySystem.x11 || KeySystem.none => 'Works while another app is in front.',
  };
}
