import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:global_keys/global_keys.dart';

import '../call/call_key_link.dart';
import '../call/call_service.dart';
import '../call/whispers.dart';
import '../hotkeys/hotkey_choices.dart';
import '../hotkeys/hotkeys.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'saved_whisper.dart';

/// How loud whispers to this person are, from 0 to 1. It stays on this device.
extension WhisperHearing on Settings {
  static const _volume = 'whisper.heard', _sound = 'whisper.sound';

  double get whisperVolume =>
      (choice<num>(_volume)?.toDouble() ?? 1).clamp(0, 1);
  set whisperVolume(double volume) => setChoice(_volume, volume);

  /// Whether a sound says that someone starts to whisper to this person.
  bool get playsWhisperSound => choice<bool>(_sound) ?? true;
  set playsWhisperSound(bool plays) => setChoice(_sound, plays ? null : false);
}

String devicesInWords(int count) => count == 1 ? '1 device' : '$count devices';

/// How far a whisper is, before its key is pressed.
enum WhisperReadiness { ready, gettingReady, nobodyThere, notReady }

/// A sound that says what just happened to a whisper.
enum WhisperNews { heard, nobodyHears }

/// Someone who whispers to this person, or did so a moment ago.
typedef Whisperer = ({WhisperToMe whisper, String name, bool isNow});

/// The person's own whispers and those to them, for the screens. It also follows the keys.
///
/// Make one only together with the screens that show [toMe], because it makes the app play
/// whispers.
class Whispers extends ChangeNotifier {
  Whispers(
    this._session,
    this._settings, {
    required this.hotkeys,
    this._playSound,
  }) {
    _saved = _settings.whispersOf(_me);
    _onKeys = hotkeys.holds.listen(_onKey);
    hotkeys.addListener(_update);
    _session.addListener(_update);
    _settings.addListener(_update);
    _session.callState.addListener(_onCall);
    _wasMuted = _state.isMuted;
    _session.showsWhispers = true;
    _update();
  }

  final Session _session;
  final Settings _settings;

  final Hotkeys hotkeys;
  final Future<void> Function(WhisperNews news)? _playSound;
  late final StreamSubscription<void> _onKeys;

  /// How long someone stays on screen after they stopped, so that there is time to block
  /// them or to turn them down.
  static const linger = Duration(seconds: 5);
  static const longestName = 40;

  CallService get _calls => _session.calls;
  CallState get _state => _session.callState.value;
  CallWhispers get state => _state.whispers;
  String get _me => _session.account.id;

  Settings get settings => _settings;

  // Saved whispers

  late List<SavedWhisper> _saved;

  /// Those for the server on screen.
  List<SavedWhisper> get saved => _of(_session.serverId);

  /// Those that can be used in the call that this device is in.
  List<SavedWhisper> get inCall => _of(_session.callServerId);

  List<SavedWhisper> _of(String? serverId) => [
    for (final whisper in _saved)
      if (whisper.serverId == serverId) whisper,
  ];

  SavedWhisper? find(String id) =>
      _saved.where((whisper) => whisper.id == id).firstOrNull;

  /// What can have a key. The keys are kept for the whole device, so this has the whispers
  /// for other servers too.
  List<WhisperHotkey> get keys => [
    for (final whisper in _saved)
      WhisperHotkey(whisper.id, title: 'Whisper to ${whisper.name}'),
  ];

  String? keyOf(String id) => hotkeys.choices[WhisperHotkey(id)]?.label;

  static String newId() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 8; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  /// Keeps [whisper], in place of the one with the same id.
  void save(SavedWhisper whisper) {
    final isNew = find(whisper.id) == null;
    _change([
      for (final old in _saved) old.id == whisper.id ? whisper : old,
      if (isNew) whisper,
    ]);
    // Editing one is a reason to ask again.
    unawaited(_calls.askAboutWhispersAgain());
  }

  void remove(SavedWhisper whisper) {
    final use = WhisperHotkey(whisper.id);
    if (hotkeys.choices[use] != null) {
      unawaited(hotkeys.change(hotkeys.choices.having(use, null)));
    }
    _change([
      for (final old in _saved)
        if (old.id != whisper.id) old,
    ]);
  }

  void _change(List<SavedWhisper> saved) {
    _saved = List.unmodifiable(saved);
    _settings.saveWhispers(_me, _saved);
    _update();
  }

  // Before a key is pressed

  List<WhisperTarget> _targets = const [];
  double? _volume;

  /// The ids of whispers that leave someone out, because there are too many channels.
  Set<String> get cut => _cut;
  Set<String> _cut = const {};

  void _update() {
    final serverId = _session.callServerId;
    final own = _session.callChannel?.id;
    final (:targets, :cut) = serverId == null || own == null
        ? (targets: const <WhisperTarget>[], cut: const <String>{})
        : targetsOf(
            inCall.where((whisper) => keyOf(whisper.id) != null),
            me: _me,
            ownChannelId: own,
            callers: _session.peopleInCalls(serverId),
          );
    _cut = cut;
    if (!listEquals(
      [for (final one in targets) _describe(one)],
      [for (final one in _targets) _describe(one)],
    )) {
      _targets = targets;
      unawaited(_calls.setWhisperTargets(targets));
    }
    final volume = _settings.whisperVolume;
    if (volume != _volume) {
      _volume = volume;
      unawaited(_calls.setWhisperVolume(volume));
    }
    notifyListeners();
  }

  static String _describe(WhisperTarget target) => [
    target.keyId,
    target.channelId,
    ...?(target.people?.toList()?..sort()),
    if (target.people == null) 'everyone',
  ].join(' ');

  List<WhisperTo> sentWith(String id) => [
    for (final sent in state.sent)
      if (sent.target.keyId == id) sent,
  ];

  WhisperReadiness readinessOf(String id) {
    final sent = sentWith(id);
    if (sent.any((one) => one.isReady)) return WhisperReadiness.ready;
    if (sent.any((one) => one.problem != null)) {
      return WhisperReadiness.notReady;
    }
    return sent.any((one) => one.listeners.isNotEmpty)
        ? WhisperReadiness.gettingReady
        : WhisperReadiness.nobodyThere;
  }

  /// The devices that the person has to decide about, each once.
  List<(WhisperDevice, SavedWhisper)> get asking {
    final asked = <String>{};
    return [
      for (final sent in state.sent)
        if (find(sent.target.keyId) case final whisper?)
          for (final device in sent.asking)
            if (asked.add('${device.identity} ${device.deviceKey}'))
              (device, whisper),
    ];
  }

  /// The names of those as whom a device came that is not the one in the call.
  Set<String> get impostors => {
    for (final sent in state.sent)
      for (final device in sent.impostors) nameOf(device.userId),
  };

  /// Changes when there is something else to tell or to ask about whispers.
  String get newsId => [
    for (final one in toMe) one.name,
    '?',
    for (final (device, _) in asking) device.userId,
    '!',
    ...impostors,
  ].join(',');

  Future<void> answer(WhisperDevice device, {required bool mayListen}) =>
      _calls.answerWhisper(device, mayListen: mayListen);

  Future<void> askAgain() => _calls.askAboutWhispersAgain();

  /// The devices whose whisper code the person has compared, by their keys. A name would
  /// not do, because the server gives it.
  final _compared = <(String, String)>{};

  bool isCompared(WhisperDevice device) =>
      _compared.contains((device.identity, device.deviceKey));

  /// What the app knows about who has [device].
  String trustWordsOf(WhisperDevice device) {
    if (isCompared(device)) return 'Code compared';
    if (!device.isKnown) return 'Not verified';
    final checks = _session.codeChecks;
    final inCall = checks.others
        .where(
          (person) =>
              person.id == device.identity &&
              person.deviceKey == device.deviceKey,
        )
        .firstOrNull;
    if (inCall == null || checks.trustOf(inCall) == DeviceTrust.verified) {
      return 'Verified';
    }
    return checks.isCompared(inCall) ? 'Code compared' : 'In your call';
  }

  bool isVerified(WhisperDevice device) => device.isKnown || isCompared(device);

  void setCompared(WhisperDevice device, {required bool isCompared}) {
    final key = (device.identity, device.deviceKey);
    isCompared ? _compared.add(key) : _compared.remove(key);
    notifyListeners();
  }

  // While a key is held

  /// The whisper whose key is down, or may be.
  /// One that was deleted meanwhile still keeps the microphone closed.
  SavedWhisper? get held => switch (state.heldKey) {
    null => null,
    final id =>
      find(id) ?? SavedWhisper(id: id, serverId: '', name: 'a deleted whisper'),
  };

  bool _wasHeard = false;

  /// Whether the person has been told that nobody hears them.
  bool get isWarned => _isWarned;
  bool _isWarned = false;
  Timer? _warning;

  /// Everyone who heard the whisper since the key went down, by device.
  final _heard = <String, WhisperDevice>{};

  /// Every device that hears the person's whisper now.
  List<WhisperDevice> get listeners => [
    for (final sent in state.sent)
      if (sent.isOpen) ...sent.listeners,
  ];

  /// Those that nobody verified first, because they need a look.
  List<WhisperDevice> sorted(List<WhisperDevice> devices) {
    int place(WhisperDevice device) => isVerified(device) ? 1 : 0;
    return [...devices]..sort((a, b) {
      final byTrust = place(a).compareTo(place(b));
      return byTrust != 0
          ? byTrust
          : nameOf(a.userId).compareTo(nameOf(b.userId));
    });
  }

  /// [listeners] in that order, each with the name of its channel if that is another one.
  List<(WhisperDevice, String?)> get sortedListeners {
    final own = _session.callChannel?.id;
    final places = {
      for (final sent in state.sent)
        if (sent.isOpen)
          for (final device in sent.listeners)
            device: sent.target.channelId == own
                ? null
                : channelName(sent.target.channelId),
    };
    return [for (final device in sorted(listeners)) (device, places[device])];
  }

  String channelName(String id) =>
      _session.nameInCallOf(id) ?? 'another channel';

  /// The names of those picked for [whisper] whom it does not reach. Someone who is in no
  /// call looks just like someone whom the server does not offer.
  Set<String> notAvailableIn(SavedWhisper whisper) {
    final sent = sentWith(whisper.id);
    final reached = {
      for (final one in sent)
        for (final device in [
          ...one.listeners,
          ...one.asking,
          ...one.impostors,
        ])
          device.userId,
    };
    return {
      for (final id in whisper.people)
        if (id != _me && !reached.contains(id)) nameOf(id),
    };
  }

  /// The channel that [device] would hear this person in.
  String channelOfAsking(WhisperDevice device) => state.sent
      .firstWhere((sent) => sent.asking.contains(device))
      .target
      .channelId;

  /// Whether anyone has heard this whisper since its key went down.
  bool get wasHeard => _wasHeard;

  /// The names of those who heard this whisper, and don't any more.
  Set<String> get stoppedHearing {
    final now = {for (final device in listeners) device.userId};
    return {
      for (final device in _heard.values)
        if (!now.contains(device.userId)) nameOf(device.userId),
    };
  }

  /// The key that is down, as far as the system said.
  String? _down;

  void _onKey((HotkeyUse, HeldSign) change) {
    final (use, sign) = change;
    if (use is! WhisperHotkey) return;
    final id = use.whisperId;
    switch (sign) {
      case HeldSign.down:
        // A second key waits until the first one is up.
        final other = state.heldKey;
        if (other != null && other != id && !state.isLost) return;
        if (find(id)?.serverId != _session.callServerId) return;
        _down = id;
        _wasHeard = _isWarned = false;
        _heard.clear();
        unawaited(_calls.startWhisper(id));
        _onCall();
      case HeldSign.up when id == _down:
        _letGo();
      case HeldSign.unsure when id == _down:
        // They may still be whispering, so their microphone must not open.
        if (_session.voice.opensByItself) {
          unawaited(_calls.loseWhisperKey());
        } else {
          _letGo();
        }
      case _:
    }
  }

  void _letGo() {
    _down = null;
    _warning?.cancel();
    _warning = null;
    unawaited(_calls.stopWhisper());
  }

  /// The person says that they are done whispering, while the app can't see their key.
  void openMicrophone() => _letGo();

  bool _wasMuted = false;

  void _onCall() {
    final state = _state;
    final whispers = state.whispers;
    if (_down != null) {
      // Unmuting is the person's own doing, so a muted microphone is safe to let go of.
      if (whispers.isLost && state.isMuted && !_wasMuted) _letGo();
      for (final sent in whispers.sent) {
        if (!sent.isOpen) continue;
        for (final device in sent.listeners) {
          _heard[device.identity] = device;
        }
      }
      if (whispers.isHeard) {
        if (!_wasHeard || _isWarned) {
          _news.add('Whispering to ${devicesInWords(listeners.length)}');
        }
        _wasHeard = true;
        _isWarned = false;
        _warning?.cancel();
        _warning = null;
      } else if (state.phase == CallPhase.idle) {
        _warning?.cancel();
        _warning = null;
      } else if (_down != null && !_isWarned) {
        // Opening takes a moment, and so does a change of who listens.
        _warning ??= Timer(const Duration(milliseconds: 300), () {
          _warning = null;
          _isWarned = true;
          unawaited(_playSound?.call(WhisperNews.nobodyHears));
          _news.add('Nobody hears you');
          notifyListeners();
        });
      }
    }
    _wasMuted = state.isMuted;
    _listen(whispers.toMe);
    notifyListeners();
  }

  // Hearing one

  /// What a screen reader should say.
  Stream<String> get news => _news.stream;
  final _news = StreamController<String>.broadcast();

  /// The last thing known about each whisper, by who speaks.
  final _toMe = <String, WhisperToMe>{};
  final _ends = <String, Timer>{};

  /// Everyone who whispers to this person now, or did a moment ago.
  List<Whisperer> get toMe => [
    for (final whisper in _toMe.values)
      (
        whisper: whisper,
        name: nameOf(whisper.speaker.split(':').first),
        isNow: whisper.isTalking,
      ),
  ];

  void _listen(List<WhisperToMe> whispers) {
    final now = {for (final whisper in whispers) whisper.speaker: whisper};
    for (final MapEntry(key: speaker, value: whisper) in now.entries) {
      if (!whisper.isTalking) continue;
      _ends.remove(speaker)?.cancel();
      final isNew = !_toMe.containsKey(speaker);
      _toMe[speaker] = whisper;
      if (!isNew) continue;
      _news.add('${nameOf(speaker.split(':').first)} is whispering to you');
      if (_settings.playsWhisperSound) {
        unawaited(_playSound?.call(WhisperNews.heard));
      }
    }
    for (final speaker in _toMe.keys.toList()) {
      final whisper = now[speaker];
      if (whisper != null) {
        _toMe[speaker] = whisper;
        if (whisper.isTalking) continue;
      } else {
        final last = _toMe[speaker]!;
        _toMe[speaker] = WhisperToMe(
          speaker: last.speaker,
          isKnown: last.isKnown,
          isTalking: false,
          others: last.others,
          code: last.code,
        );
      }
      _ends[speaker] ??= Timer(linger, () {
        _ends.remove(speaker);
        _toMe.remove(speaker);
        notifyListeners();
      });
    }
  }

  WhisperToMe? whisperFrom(String speaker) => _toMe[speaker];

  bool isWhisperingToMe(String userId) => _toMe.values.any(
    (one) => one.isTalking && one.speaker.split(':').first == userId,
  );

  /// Whether one of someone's devices hears this person's whisper now.
  bool hearsMe(String userId) =>
      listeners.any((device) => device.userId == userId);

  String nameOf(String userId) =>
      _session.nameOf(userId, serverId: _session.callServerId);

  @override
  void dispose() {
    unawaited(_onKeys.cancel());
    hotkeys.removeListener(_update);
    _session.removeListener(_update);
    _settings.removeListener(_update);
    _session.callState.removeListener(_onCall);
    _session.showsWhispers = false;
    _warning?.cancel();
    for (final timer in _ends.values) {
      timer.cancel();
    }
    unawaited(_news.close());
    if (_targets.isNotEmpty) unawaited(_calls.setWhisperTargets(const []));
    if (_down != null) unawaited(_calls.loseWhisperKey());
    super.dispose();
  }
}
