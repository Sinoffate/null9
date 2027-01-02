import 'package:flutter/foundation.dart';
import 'package:global_keys/global_keys.dart';

import '../api/models.dart';

/// Where a hotkey works.
enum HotkeyReach {
  /// During a call, also while another app is in front, where the system allows it.
  call,

  /// The same, and also without a call while this person streams.
  streaming,

  /// The same as [call], and also without a call while someone is signed in.
  signedIn,

  /// The same, but without a call too, whoever is signed in.
  always,

  /// Only while Null9 is in front.
  app,
}

/// What a key can be for.
abstract interface class HotkeyUse {
  /// Kept in the settings, so it must not change.
  String get id;
  String get title;
  HotkeyReach get reach;

  /// Whether it goes on while the key is down. Such a key also works while Ctrl, Shift or
  /// Alt is held, so that people can run or crouch in a game meanwhile.
  bool get isHeld;

  /// What a [HotkeyUse.id] stands for. Null if there is no such thing.
  static HotkeyUse? fromId(String id) =>
      HotkeyAction.values.asNameMap()[id] ??
      SoundHotkey.fromId(id) ??
      WhisperHotkey.fromId(id) ??
      CounterHotkey.fromId(id) ??
      RunHotkey.fromId(id);
}

/// What a person can set a key for, besides their sounds and whispers.
enum HotkeyAction implements HotkeyUse {
  /// Its key is one of the microphone choices.
  talk('Push to talk', HotkeyReach.call),
  mute('Mute or unmute', HotkeyReach.call),
  deafen('Deafen or undeafen', HotkeyReach.call),
  leave('Leave the call', HotkeyReach.call),
  share('Share a screen or stop sharing', HotkeyReach.call),
  cover('Put up or take away the pause card', HotkeyReach.streaming),
  zoom('Zoom in for your viewers', HotkeyReach.streaming),
  camera('Turn your camera on or off', HotkeyReach.call),
  terminal('Pause my terminal', HotkeyReach.call),
  priority('Priority speaker', HotkeyReach.call),
  hand('Raise or lower your hand', HotkeyReach.call),
  rest('Be right back, or back again', HotkeyReach.call),
  stopSound('Stop my sound', HotkeyReach.call),
  typeToTalk('Type to talk', HotkeyReach.call),
  skipMessage('Skip the message that is read to me', HotkeyReach.call),
  readAloud('Read messages to me, or stop', HotkeyReach.call),
  ready('Say that you are ready', HotkeyReach.call),
  screenshot('Take a screenshot', HotkeyReach.always),
  soundboard('Open or close the soundboard', HotkeyReach.app),
  nextChannel('Next channel', HotkeyReach.app),
  previousChannel('Previous channel', HotkeyReach.app),
  search('Search', HotkeyReach.app);

  const HotkeyAction(this.title, this.reach);

  @override
  final String title;
  @override
  final HotkeyReach reach;
  @override
  String get id => name;

  /// Whether it is only for who tries what comes after 0.5.0.
  bool get isLater => const {
    cover,
    zoom,
    skipMessage,
    readAloud,
    typeToTalk,
    ready,
  }.contains(this);

  @override
  bool get isHeld => this == talk || this == zoom;
}

/// Plays one of the person's own sounds into the call.
@immutable
class SoundHotkey implements HotkeyUse {
  const SoundHotkey(this.soundId, {this.title = 'a sound'});

  /// Null for any other [HotkeyUse.id].
  static SoundHotkey? fromId(String id) =>
      id.startsWith(_prefix) ? SoundHotkey(id.substring(_prefix.length)) : null;

  static const _prefix = 'sound.';

  final String soundId;

  /// What the person calls it. Two of these are the same whatever this says.
  @override
  final String title;
  @override
  HotkeyReach get reach => HotkeyReach.call;
  @override
  String get id => '$_prefix$soundId';
  @override
  bool get isHeld => false;

  @override
  bool operator ==(Object other) =>
      other is SoundHotkey && other.soundId == soundId;
  @override
  int get hashCode => soundId.hashCode;
}

/// Whispers to the people of one of the person's own whispers.
@immutable
class WhisperHotkey implements HotkeyUse {
  const WhisperHotkey(this.whisperId, {this.title = 'a whisper'});

  /// Null for any other [HotkeyUse.id].
  static WhisperHotkey? fromId(String id) => id.startsWith(_prefix)
      ? WhisperHotkey(id.substring(_prefix.length))
      : null;

  static const _prefix = 'whisper.';

  final String whisperId;

  /// What the person calls it. Two of these are the same whatever this says.
  @override
  final String title;
  @override
  HotkeyReach get reach => HotkeyReach.call;
  @override
  String get id => '$_prefix$whisperId';
  @override
  bool get isHeld => true;

  @override
  bool operator ==(Object other) =>
      other is WhisperHotkey && other.whisperId == whisperId;
  @override
  int get hashCode => whisperId.hashCode;
}

/// Changes a counter by one.
@immutable
class CounterHotkey implements HotkeyUse {
  const CounterHotkey(this.counterId, this.step, {this._name = 'a counter'})
    : assert(
        step != CounterStep.undo,
        'nobody takes back what they do not see',
      );

  /// Null for any other [HotkeyUse.id].
  static CounterHotkey? fromId(String id) {
    for (final step in const [CounterStep.more, CounterStep.less]) {
      final prefix = _prefix(step);
      if (id.length > prefix.length && id.startsWith(prefix)) {
        return CounterHotkey(id.substring(prefix.length), step);
      }
    }
    return null;
  }

  static String _prefix(CounterStep step) => 'counter.${step.name}.';

  final String counterId;
  final CounterStep step;

  /// What the counter is called. Two of these are the same whatever this says.
  final String _name;
  @override
  String get title =>
      step == CounterStep.less ? 'One less for $_name' : 'One more for $_name';
  @override
  HotkeyReach get reach => HotkeyReach.signedIn;
  @override
  String get id => '${_prefix(step)}$counterId';
  @override
  bool get isHeld => false;

  @override
  bool operator ==(Object other) =>
      other is CounterHotkey &&
      other.counterId == counterId &&
      other.step == step;
  @override
  int get hashCode => Object.hash(counterId, step);
}

/// Runs the person's own run timer. The window that sets up a run asks for these keys, not
/// the page with the others.
enum RunHotkey implements HotkeyUse {
  split('Start the run timer, then split'),
  undo('Undo a split of the run timer'),
  stop('Stop the run timer');

  const RunHotkey(this.title);

  /// Null for any other [HotkeyUse.id].
  static RunHotkey? fromId(String id) => id.startsWith(_prefix)
      ? values.asNameMap()[id.substring(_prefix.length)]
      : null;

  static const _prefix = 'run.';

  @override
  final String title;
  @override
  HotkeyReach get reach => HotkeyReach.call;
  @override
  String get id => '$_prefix$name';
  @override
  bool get isHeld => false;
}

/// The hotkeys that a person chose. They stay on this device.
@immutable
class HotkeyChoices {
  const HotkeyChoices() : this._(_defaults);

  /// No action has a key.
  const HotkeyChoices.none() : this._(const {});

  const HotkeyChoices._(this._keys);

  /// Reads saved choices. What it can't read, or what clashes, gets no key: a damaged file
  /// must not make a key do something the person did not choose.
  factory HotkeyChoices.fromJson(Map<String, Object?> json) {
    final keys = <HotkeyUse, Hotkey>{..._defaults};
    final uses = [
      ...HotkeyAction.values,
      for (final id in json.keys)
        if (HotkeyUse.fromId(id) case final use? when use is! HotkeyAction) use,
    ];
    for (final action in uses) {
      if (action == HotkeyAction.talk || !json.containsKey(action.id)) {
        continue;
      }
      final hotkey = switch (json[action.id]) {
        final String id => Hotkey.fromId(id),
        _ => null,
      };
      if (hotkey == null ||
          !_canReach(action, hotkey) ||
          (action.isHeld
              ? hotkey != Hotkey(hotkey.trigger)
              : hotkey.problem != null)) {
        keys.remove(action);
      } else {
        keys[action] = hotkey;
      }
    }
    final all = keys.entries.toList();
    keys.removeWhere(
      (use, hotkey) => all.any(
        (other) =>
            other.key != use && _clash(use, hotkey, other.key, other.value),
      ),
    );
    return HotkeyChoices._(keys);
  }

  /// The window hears about keys, not about buttons.
  static bool _canReach(HotkeyUse action, Hotkey hotkey) =>
      action.reach != HotkeyReach.app || hotkey.trigger is HoldKey;

  /// A key to hold needs the whole key, whatever else is held with it.
  static bool _clash(HotkeyUse a, Hotkey keyOfA, HotkeyUse b, Hotkey keyOfB) =>
      a.isHeld || b.isHeld
      ? keyOfA.trigger == keyOfB.trigger
      : keyOfA == keyOfB;

  /// Nothing that touches a call, so that no key in a game does it unasked.
  static const _defaults = {
    HotkeyAction.nextChannel: Hotkey(HoldKey.arrowDown, alt: true),
    HotkeyAction.previousChannel: Hotkey(HoldKey.arrowUp, alt: true),
    HotkeyAction.search: Hotkey(HoldKey.k, ctrl: true),
  };

  final Map<HotkeyUse, Hotkey> _keys;

  /// Everything that has a key, other than talking.
  Iterable<HotkeyUse> get uses => _keys.keys;

  Hotkey? operator [](HotkeyUse action) => _keys[action];

  /// Whether a key counts on the counter with this id.
  bool hasKeyFor(String counterId) =>
      uses.any((use) => use is CounterHotkey && use.counterId == counterId);

  /// These choices, with [hotkey] for [action]. Null takes its key away.
  HotkeyChoices having(HotkeyUse action, Hotkey? hotkey) {
    assert(action != HotkeyAction.talk, 'the microphone choices have it');
    final keys = {..._keys}..remove(action);
    if (hotkey != null) keys[action] = hotkey;
    return HotkeyChoices._(keys);
  }

  /// These choices, but no hotkey with the key that the person holds to talk.
  HotkeyChoices without(HoldTrigger? talkKey) => HotkeyChoices._(
    {..._keys}..removeWhere((_, hotkey) => hotkey.trigger == talkKey),
  );

  /// The hotkeys to watch during a call, by the names of their actions. Without those in
  /// [held].
  Map<String, Hotkey> get duringCall => {
    for (final MapEntry(key: action, value: hotkey) in _keys.entries)
      if (action.reach != HotkeyReach.app && !action.isHeld) action.id: hotkey,
  };

  /// Those of [duringCall] that can also work without a call.
  Map<String, Hotkey> get outsideCall => {
    for (final MapEntry(key: action, value: hotkey) in _keys.entries)
      if (!action.isHeld)
        if (action.reach
            case HotkeyReach.streaming ||
                HotkeyReach.signedIn ||
                HotkeyReach.always)
          action.id: hotkey,
  };

  /// Those of [held] that also work during a stream without a call.
  Map<String, HoldTrigger> get heldWhileStreaming => {
    for (final MapEntry(key: action, value: hotkey) in _keys.entries)
      if (action.isHeld && action.reach == HotkeyReach.streaming)
        action.id: hotkey.trigger,
  };

  /// The keys that the person holds during a call, other than to talk.
  Map<String, HoldTrigger> get held => {
    for (final MapEntry(key: action, value: hotkey) in _keys.entries)
      if (action.isHeld) action.id: hotkey.trigger,
  };

  /// What [hotkey] is used for already, other than [besides].
  List<HotkeyUse> usersOf(
    Hotkey hotkey, {
    required HoldTrigger? talkKey,
    required HotkeyUse besides,
  }) => [
    if (besides != HotkeyAction.talk && talkKey == hotkey.trigger)
      HotkeyAction.talk,
    for (final MapEntry(key: action, value: other) in _keys.entries)
      if (action != besides && _clash(action, other, besides, hotkey)) action,
  ];

  Map<String, Object?> toJson() => {
    for (final action in HotkeyAction.values)
      if (action != HotkeyAction.talk) action.id: _keys[action]?.id,
    for (final MapEntry(key: use, value: hotkey) in _keys.entries)
      if (use is! HotkeyAction) use.id: hotkey.id,
  };

  @override
  bool operator ==(Object other) =>
      other is HotkeyChoices && mapEquals(other._keys, _keys);

  @override
  int get hashCode => Object.hashAllUnordered(
    _keys.entries.map((entry) => Object.hash(entry.key, entry.value)),
  );
}
