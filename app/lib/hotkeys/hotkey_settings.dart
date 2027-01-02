import 'package:flutter/services.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';

import '../voice_input/voice_settings.dart';
import 'hotkey_choices.dart';
import 'hotkeys.dart';
import 'pressed_button.dart';

/// A key that is used for something else already.
typedef _Clash = ({HotkeyUse action, Hotkey key, List<HotkeyUse> users});

/// Lets a person set, change, clear and reset the key for each action, and says what will
/// not work on their system.
class HotkeySettings extends StatefulWidget {
  const HotkeySettings({
    super.key,
    required this.hotkeys,
    required this.system,
    this.sounds = const [],
    this.whispers = const [],
    this.counters = const [],
    this.only,
    this.onlyTitle,
    this.aboutScreenshots,
    this.showsLater = false,
    this.hasCameras = false,
    this.hasSigns = false,
    this.hasTerminal = false,
  });

  final Hotkeys hotkeys;
  final KeySystem system;

  /// The person's sounds, which can have keys too.
  final List<SoundHotkey> sounds;

  /// The person's whispers, which can too.
  final List<WhisperHotkey> whispers;

  /// Those with a key, also of counters that the person can't see any more.
  final List<CounterHotkey> counters;

  /// Shows just the key for this, for a place that is about nothing else.
  final HotkeyUse? only;

  /// What [only] is called in such a place, if that is shorter.
  final String? onlyTitle;

  /// What else there is to choose about screenshots.
  final Widget? aboutScreenshots;

  /// Whether to list the actions that come after 0.5.0, and the key for searching opens the
  /// quick switcher.
  final bool showsLater;

  /// Whether the person sees anything about cameras.
  final bool hasCameras;

  /// Whether they see anything about raised hands and breaks.
  final bool hasSigns;

  /// The same for a terminal of their own.
  final bool hasTerminal;

  bool _shows(HotkeyAction action) => switch (action) {
    HotkeyAction.camera => hasCameras,
    HotkeyAction.hand || HotkeyAction.rest => hasSigns,
    HotkeyAction.terminal => hasTerminal,
    _ => true,
  };

  @override
  State<HotkeySettings> createState() => _HotkeySettingsState();
}

class _HotkeySettingsState extends State<HotkeySettings> {
  /// Takes the keys while the person chooses one.
  final _keys = FocusNode(debugLabel: 'key choice');
  final _buttons = <HotkeyUse, FocusNode>{};
  FocusNode _buttonOf(HotkeyUse action) =>
      _buttons[action] ??= FocusNode(debugLabel: action.id);

  /// The action that waits for a key.
  HotkeyUse? _waiting;
  _Clash? _clash;

  /// Why the key that was just pressed can't be used.
  String? _problem;

  /// What happened to other actions, below the one that it came from.
  (HotkeyUse, String)? _news;

  Hotkeys get _hotkeys => widget.hotkeys;
  bool get _onWayland => widget.system == KeySystem.wayland;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onAnyKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onAnyKey);
    if (_waiting != null) _hotkeys.endChoosing();
    _keys.dispose();
    for (final node in _buttons.values) {
      node.dispose();
    }
    super.dispose();
  }

  /// Shows Ctrl, Shift and Alt as they go down and up.
  bool _onAnyKey(KeyEvent event) {
    if (_waiting != null) setState(() {});
    return false;
  }

  /// The saved keys don't know what a sound, a whisper or a counter is called.
  String _titleOf(HotkeyUse use) =>
      use == HotkeyAction.search && widget.showsLater
      ? 'Jump to a channel or person'
      : [
          ...widget.sounds,
          ...widget.whispers,
          ...widget.counters,
          use,
        ].firstWhere((one) => one == use).title;

  void _wait(HotkeyUse action) {
    _hotkeys.beginChoosing(_onTaken);
    setState(() {
      _waiting = action;
      _clash = null;
      _problem = null;
      _news = null;
    });
    _keys.requestFocus();
  }

  void _stopWaiting() {
    final action = _waiting;
    if (action == null) return;
    _hotkeys.endChoosing();
    setState(() {
      _waiting = null;
      _problem = null;
    });
    _buttonOf(action).requestFocus();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (_waiting == null) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        _stopWaiting();
      } else {
        _onPhysical(event.physicalKey);
      }
    }
    // Keep the key from also pressing a button or moving the focus.
    return KeyEventResult.handled;
  }

  static final _modifiers = {
    PhysicalKeyboardKey.controlLeft,
    PhysicalKeyboardKey.controlRight,
    PhysicalKeyboardKey.shiftLeft,
    PhysicalKeyboardKey.shiftRight,
    PhysicalKeyboardKey.altLeft,
    PhysicalKeyboardKey.altRight,
  };

  void _onPhysical(PhysicalKeyboardKey physical) {
    // More keys follow, except that Ctrl alone is fine to hold.
    if (!_waiting!.isHeld && _modifiers.contains(physical)) return;
    final key = HoldKey.fromUsb(physical.usbHidUsage);
    if (key == null) return _refuse("That key can't be used. Try another one.");
    _choose(key);
  }

  void _onPointer(PointerDownEvent event) {
    if (_waiting == null) return;
    if (holdButtonOf(event) case final button?) _choose(button);
  }

  /// The desktop kept the key from this window, because [taken] uses it.
  void _onTaken(HotkeyUse taken) {
    final hotkey = _hotkeys.choices[taken];
    if (_waiting == null || hotkey == null) return;
    if (taken == _waiting) return _stopWaiting();
    _use(_waitingFor(hotkey.trigger, hotkey));
  }

  void _refuse(String problem) => setState(() => _problem = problem);

  static bool _isHeld(PhysicalKeyboardKey key) =>
      HardwareKeyboard.instance.physicalKeysPressed.contains(key);

  static Hotkey _withHeld(HoldTrigger trigger) => Hotkey(
    trigger,
    ctrl:
        _isHeld(PhysicalKeyboardKey.controlLeft) ||
        _isHeld(PhysicalKeyboardKey.controlRight),
    shift:
        _isHeld(PhysicalKeyboardKey.shiftLeft) ||
        _isHeld(PhysicalKeyboardKey.shiftRight),
    alt: _isHeld(PhysicalKeyboardKey.altLeft),
  );

  /// A key to hold works with and without Ctrl, Shift and Alt.
  Hotkey _waitingFor(HoldTrigger trigger, Hotkey hotkey) =>
      _waiting!.isHeld ? Hotkey(trigger) : hotkey;

  void _choose(HoldTrigger trigger) {
    final action = _waiting!;
    final hotkey = _waitingFor(trigger, _withHeld(trigger));
    if (trigger is HoldButton && action.reach == HotkeyReach.app) {
      return _refuse('${_titleOf(action)} only takes keys. Press one.');
    }
    if (_onWayland && action.reach != HotkeyReach.app) {
      if (trigger is! HoldKey || trigger.shortcutName == null) {
        return _refuse(
          "Your desktop can't use ${trigger.label} for this. Try a key such "
          'as F9.',
        );
      }
    }
    if (!action.isHeld) {
      if (_isHeld(PhysicalKeyboardKey.altRight)) {
        return _refuse(
          'Use the left Alt key. The right one types characters on many '
          'keyboards.',
        );
      }
      switch (hotkey.problem) {
        case HotkeyProblem.types:
          return _refuse("Add Ctrl or Alt, so that typing can't set this off.");
        case HotkeyProblem.incomplete:
          return _refuse('Press another key together with it.');
        case null:
      }
    }
    _use(hotkey);
  }

  void _use(Hotkey hotkey) {
    final action = _waiting!;
    final users = _hotkeys.choices.usersOf(
      hotkey,
      talkKey: _hotkeys.voice.settings.talkKey,
      besides: action,
    );
    _stopWaiting();
    if (users.isEmpty) return _keep(action, hotkey);
    setState(() => _clash = (action: action, key: hotkey, users: users));
  }

  /// Gives [hotkey] to [action], and takes it from [users].
  void _keep(
    HotkeyUse action,
    Hotkey? hotkey, {
    List<HotkeyUse> users = const [],
  }) {
    var choices = _hotkeys.choices;
    for (final (action, hotkey) in [
      for (final user in users) (user, null),
      (action, hotkey),
    ]) {
      if (action != HotkeyAction.talk) {
        choices = choices.having(action, hotkey);
      }
    }
    final voice = _hotkeys.voice;
    if (users.contains(HotkeyAction.talk)) voice.giveUpKey(hotkey!.trigger);
    // While a game has a talk key of its own, giving that up brings the normal one back.
    final talkKey = voice.settings.talkKey;
    setState(() {
      _clash = null;
      _news = users.isEmpty
          ? null
          : (
              action,
              [
                for (final user in users)
                  user == HotkeyAction.talk && talkKey != null
                      ? '${_titleOf(user)} uses ${talkKey.label} now.'
                      : '${_titleOf(user)} has no key now.',
              ].join(' '),
            );
    });
    if (action == HotkeyAction.talk) {
      voice.change(voice.settings.withTalkKey(hotkey?.trigger));
    }
    if (choices != _hotkeys.choices) _hotkeys.change(choices);
    _buttonOf(action).requestFocus();
  }

  Future<void> _reset() async {
    final isSure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reset hotkeys?'),
        content: Text(
          'Everything in a call, your whispers and your sounds will have no key. '
          '${_hotkeys.takesScreenshots ? 'Neither will screenshots. ' : ''}'
          '${_hotkeys.choices.uses.any((use) => use is CounterHotkey) ? 'Neither will your counters. ' : ''}'
          'Next channel, previous channel and '
          '${widget.showsLater ? 'jumping to a channel or person' : 'search'} '
          'go back to Alt + Down, Alt + Up and Ctrl + K. Push to talk stays as it is.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reset hotkeys'),
          ),
        ],
      ),
    );
    if (!mounted || !(isSure ?? false)) return;
    setState(() {
      _clash = null;
      _news = null;
    });
    await _hotkeys.change(
      const HotkeyChoices()
          .without(_hotkeys.voice.settings.talkKey)
          .without(_hotkeys.voice.normalKey),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_hotkeys, _hotkeys.voice]),
    builder: (context, _) {
      final text = Theme.of(context).textTheme;
      final hasNoService = [
        for (final action in HotkeyAction.values) _hotkeys.resultOf(action),
      ].any(_isWithoutService);
      final counters = [
        for (final one in widget.counters)
          if (_hotkeys.choices[one] != null) one,
      ];
      return Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onPointer,
        child: widget.only != null
            ? _row(widget.only!)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  _heading('In a call'),
                  Text(
                    hasNoService
                        ? 'These work during a call.'
                        : 'These work during a call, also while another app is in '
                              'front.',
                  ),
                  Text(
                    hasNoService
                        ? "Your desktop can't pass keys on, so they work only while "
                              'Null9 is in front, and keys that you hold, as for push '
                              'to talk and whispers, do not work at all.'
                        : _limits,
                    style: text.bodySmall,
                  ),
                  for (final action in HotkeyAction.values)
                    if ((action.reach == HotkeyReach.call ||
                            action.reach == HotkeyReach.streaming) &&
                        (widget.showsLater || !action.isLater) &&
                        widget._shows(action))
                      _row(action),
                  if (_hotkeys.takesScreenshots) ...[
                    const SizedBox(height: 16),
                    _heading('At any time'),
                    Text(
                      hasNoService
                          ? 'This works while Null9 is in front.'
                          : 'This works without a call too, also while another '
                                'app is in front.',
                    ),
                    _row(HotkeyAction.screenshot),
                    ?widget.aboutScreenshots,
                  ],
                  if (widget.whispers.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    _heading('Your whispers'),
                    const Text(
                      'Hold one of these, and only the people you picked hear '
                      'you.',
                    ),
                    for (final whisper in widget.whispers) _row(whisper),
                  ],
                  if (widget.sounds.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    _heading('Your sounds'),
                    const Text('These play a sound into the call.'),
                    for (final sound in widget.sounds) _row(sound),
                  ],
                  if (counters.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    _heading('Your counters'),
                    Text(
                      _hotkeys.restsOutsideCalls
                          ? 'These count during a call, also while another app '
                                'is in front.'
                          : 'These count without a call too, also while another '
                                'app is in front.',
                    ),
                    for (final counter in counters) _row(counter),
                  ],
                  const SizedBox(height: 16),
                  _heading('In Null9'),
                  const Text('These work while Null9 is in front.'),
                  for (final action in HotkeyAction.values)
                    if (action.reach == HotkeyReach.app) _row(action),
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: _reset,
                    child: const Text('Reset hotkeys'),
                  ),
                ],
              ),
      );
    },
  );

  Widget _heading(String title) => Semantics(
    header: true,
    child: Text(title, style: Theme.of(context).textTheme.titleMedium),
  );

  String get _limits => switch (widget.system) {
    KeySystem.windows =>
      "They don't work while an app that runs as administrator is in front.",
    KeySystem.x11 =>
      'They stop while the screen is locked. With a separate lock program, '
          'such as i3lock, they keep working.',
    KeySystem.wayland =>
      'Your desktop asks before it lets Null9 use a new key. It does not pass '
          'on mouse buttons, or keys that it uses itself. Other apps do not '
          'get these keys during a call.',
    KeySystem.none => 'They need a computer.',
  };

  static bool _isWithoutService(StartResult? result) => switch (result) {
    CannotWatch(reason: CannotWatchReason.noShortcutService) => true,
    _ => false,
  };

  Hotkey? _keyOf(HotkeyUse action) {
    if (action != HotkeyAction.talk) return _hotkeys.choices[action];
    final key = _hotkeys.voice.settings.talkKey;
    return key == null ? null : Hotkey(key);
  }

  Widget _row(HotkeyUse action) {
    final key = _keyOf(action);
    final shown = switch (_hotkeys.resultOf(action)) {
      Watching(:final chosenByDesktop?) when key != null => chosenByDesktop,
      _ => key?.label ?? 'No key',
    };
    final muted = Theme.of(context).textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Row(
            spacing: 8,
            children: [
              Expanded(child: Text(widget.onlyTitle ?? _titleOf(action))),
              Text(shown, style: key == null ? muted : null),
              _button(
                key == null
                    ? 'Set a key for ${_titleOf(action)}'
                    : 'Change the key for ${_titleOf(action)}',
                (name) => TextButton(
                  focusNode: _buttonOf(action),
                  onPressed: () => _wait(action),
                  child: Text(
                    key == null ? 'Set' : 'Change',
                    semanticsLabel: name,
                  ),
                ),
              ),
              // Keeps the other buttons in line where there is nothing to clear.
              SizedBox.square(
                dimension: 48,
                child: key == null
                    ? null
                    : _button(
                        'Clear the key for ${_titleOf(action)}',
                        (name) => IconButton(
                          onPressed: () => _keep(action, null),
                          icon: Icon(Icons.close, semanticLabel: name),
                        ),
                      ),
              ),
            ],
          ),
          if (_waiting == action) _choice(),
          if (_clash case final clash? when clash.action == action)
            _question(clash),
          for (final line in _lines(action, key))
            Semantics(liveRegion: true, child: Text(line, style: muted)),
        ],
      ),
    );
  }

  Widget _button(String name, Widget Function(String name) build) =>
      Tooltip(message: name, excludeFromSemantics: true, child: build(name));

  /// What there is to know about [action] right now.
  Iterable<String> _lines(HotkeyUse action, Hotkey? key) sync* {
    if (_news case (final about, final news) when about == action) yield news;
    if (_hotkeys.refused case (final about, final refused)
        when about == action) {
      yield 'Your desktop did not allow ${refused.label}.';
    }
    if (key == null) {
      if (action == HotkeyAction.talk &&
          _hotkeys.voice.settings.mode == VoiceMode.pushToTalk) {
        yield "Push to talk won't work until you choose a key.";
      }
      return;
    }
    switch (_hotkeys.resultOf(action)) {
      case NoKeyChosen():
        yield 'Your desktop has no key for this yet. Choose one in its '
            'keyboard settings.';
      case Refused():
        yield 'Your desktop did not allow this key. Choose it again to retry.';
      case CannotWatch(reason: CannotWatchReason.triggerNotSupported):
        yield "Your desktop can't use this key. Try a key such as F9.";
      case CannotWatch(reason: CannotWatchReason.systemError):
        yield 'The system did not let Null9 use this key.';
      case CannotWatch() || Watching() || null:
    }
    if (action == HotkeyAction.talk) {
      yield* _talkLines(key.trigger);
    } else if (action == HotkeyAction.zoom) {
      yield* _zoomLines(key.trigger);
    } else if (action.isHeld) {
      yield* _whisperLines(key.trigger);
    } else if (action == HotkeyAction.screenshot && _onWayland) {
      yield 'While this has a key, other apps do not get the keys on this page, '
          'also without a call.';
    } else if (key.isUsedInWriting) {
      yield '${key.label} is also used in writing, so it can set this off '
          'while you type.';
    }
  }

  Iterable<String> _talkLines(HoldTrigger key) sync* {
    if (_hotkeys.voice.settings.mode != VoiceMode.pushToTalk) {
      yield 'Turn on "While I hold a key" in "Voice and sound" to use it.';
    }
    if (key is HoldKey && key.typesText) {
      yield _onWayland
          ? '${key.label} will stop typing in every app while Null9 uses it.'
          : '${key.label} also types, so typing it opens your microphone.';
    }
    if (_onWayland) {
      yield 'Some desktops cut you off when you press or let go of other keys, '
          'and your microphone can stay open for up to 10 seconds after you '
          'let go. An X11 session, if your system has one, has neither problem.';
    }
  }

  Iterable<String> _zoomLines(HoldTrigger key) sync* {
    yield 'Hold it while you share. "Streams" says whether it works here.';
    if (key is HoldKey && key.typesText) {
      yield _onWayland
          ? '${key.label} will stop typing in every app while Null9 uses it.'
          : '${key.label} also types, so typing it zooms in.';
    }
    if (_onWayland) {
      yield 'Some desktops stop the zoom when you press or let go of other '
          'keys, or go on with it for up to 10 seconds after you let go.';
    }
  }

  Iterable<String> _whisperLines(HoldTrigger key) sync* {
    if (key is HoldKey && key.typesText) {
      yield _onWayland
          ? '${key.label} will stop typing in every app during a call.'
          : '${key.label} also types, so typing it whispers.';
    }
    if (_onWayland) {
      yield 'Some desktops cut you off when you press or let go of other keys, '
          'and a whisper can go on for up to 10 seconds after you let go. '
          'Where the desktop is not sure that you let go, nobody hears you '
          'until you open your microphone again.';
    }
  }

  /// The window hears about keys only, and so do Wayland's desktops.
  bool _takesButtons(HotkeyUse action) =>
      action.reach != HotkeyReach.app && !_onWayland;

  Widget _choice() {
    final held = _withHeld(HoldKey.f9);
    final names = [
      if (held.ctrl) 'Ctrl',
      if (held.shift) 'Shift',
      if (held.alt) 'Alt',
    ];
    return Focus(
      focusNode: _keys,
      onKeyEvent: _onKey,
      onFocusChange: (hasFocus) {
        if (!hasFocus) _onFocusLost();
      },
      child: Wrap(
        spacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              _problem ??
                  (_takesButtons(_waiting!)
                      ? 'Press a key or mouse button. Esc cancels.'
                      : 'Press a key. Esc cancels.'),
              style: TextStyle(color: Theme.of(context).colorScheme.primary),
            ),
          ),
          if (names.isNotEmpty) Text([...names, '…'].join(' + ')),
          TextButton(onPressed: _stopWaiting, child: const Text('Cancel')),
        ],
      ),
    );
  }

  /// Another window or button took over, so the next key is not meant for this.
  void _onFocusLost() {
    if (_waiting == null) return;
    _hotkeys.endChoosing();
    setState(() {
      _waiting = null;
      _problem = null;
    });
  }

  Widget _question(_Clash clash) {
    final (:action, :key, :users) = clash;
    final names = users.map(_titleOf).join(' and ');
    final losesTalkKey =
        users.contains(HotkeyAction.talk) &&
        _hotkeys.voice.settings.mode == VoiceMode.pushToTalk;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            [
              '${key.label} is already used for $names.',
              if (losesTalkKey)
                "Push to talk won't work until you choose another key.",
            ].join(' '),
          ),
        ),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton(
              onPressed: () => _keep(action, key, users: users),
              child: const Text('Use it here'),
            ),
            TextButton(
              onPressed: () {
                setState(() => _clash = null);
                _buttonOf(action).requestFocus();
              },
              child: const Text('Keep it there'),
            ),
          ],
        ),
      ],
    );
  }
}
