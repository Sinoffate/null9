import 'package:flutter/foundation.dart';
import 'package:global_keys/global_keys.dart';

/// Where a hotkey works.
enum HotkeyReach {
  /// During a call, also while another app is in front, where the system allows it.
  call,

  /// Only while Null9 is in front.
  app,
}

/// What a key can be for.
abstract interface class HotkeyUse {
  /// Kept in the settings, so it must not change.
  String get id;
  String get title;
  HotkeyReach get reach;
}

/// What a person can set a key for, besides their sounds.
enum HotkeyAction implements HotkeyUse {
  /// Held, not pressed. Its key is one of the microphone choices.
  talk('Push to talk', HotkeyReach.call),
  mute('Mute or unmute', HotkeyReach.call),
  deafen('Deafen or undeafen', HotkeyReach.call),
  leave('Leave the call', HotkeyReach.call),
  share('Share a screen or stop sharing', HotkeyReach.call),
  priority('Priority speaker', HotkeyReach.call),
  stopSound('Stop my sound', HotkeyReach.call),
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
  bool operator ==(Object other) =>
      other is SoundHotkey && other.soundId == soundId;
  @override
  int get hashCode => soundId.hashCode;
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
      for (final id in json.keys) ?SoundHotkey.fromId(id),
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
          hotkey.problem != null ||
          !_canReach(action, hotkey)) {
        keys.remove(action);
      } else {
        keys[action] = hotkey;
      }
    }
    final all = keys.values.toList();
    keys.removeWhere(
      (_, hotkey) => all.where((other) => other == hotkey).length > 1,
    );
    return HotkeyChoices._(keys);
  }

  /// The window hears about keys, not about buttons.
  static bool _canReach(HotkeyUse action, Hotkey hotkey) =>
      action.reach == HotkeyReach.call || hotkey.trigger is HoldKey;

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

  /// The hotkeys to watch during a call, by the names of their actions.
  Map<String, Hotkey> get duringCall => {
    for (final MapEntry(key: action, value: hotkey) in _keys.entries)
      if (action.reach == HotkeyReach.call) action.id: hotkey,
  };

  /// What [hotkey] is used for already, other than [besides].
  ///
  /// The talk key also works while Ctrl, Shift or Alt is held, so it needs the whole key.
  List<HotkeyUse> usersOf(
    Hotkey hotkey, {
    required HoldTrigger? talkKey,
    required HotkeyUse besides,
  }) => [
    if (besides != HotkeyAction.talk && talkKey == hotkey.trigger)
      HotkeyAction.talk,
    for (final MapEntry(key: action, value: other) in _keys.entries)
      if (action != besides &&
          (besides == HotkeyAction.talk
              ? other.trigger == hotkey.trigger
              : other == hotkey))
        action,
  ];

  Map<String, Object?> toJson() => {
    for (final action in HotkeyAction.values)
      if (action != HotkeyAction.talk) action.id: _keys[action]?.id,
    for (final MapEntry(key: use, value: hotkey) in _keys.entries)
      if (use is SoundHotkey) use.id: hotkey.id,
  };

  @override
  bool operator ==(Object other) =>
      other is HotkeyChoices && mapEquals(other._keys, _keys);

  @override
  int get hashCode => Object.hashAllUnordered(
    _keys.entries.map((entry) => Object.hash(entry.key, entry.value)),
  );
}
