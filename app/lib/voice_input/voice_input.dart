import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:global_keys/global_keys.dart';

import '../call/call_access.dart';
import '../call/call_service.dart';
import '../call/message_recorder.dart';
import '../call/microphone_test.dart';
import 'game_voice.dart';
import 'streams_speaker_watch.dart';
import 'voice_gate.dart';
import 'voice_settings.dart';

/// What needs the microphone.
enum _Use { none, viewers, call }

/// Applies a person's microphone choices to their calls, and to what those who watch their
/// stream hear of them outside a call.
///
/// Join through [join], so that nobody is heard before they speak up or hold
/// their key.
class VoiceInput extends ChangeNotifier {
  VoiceInput({
    required this.calls,
    required this.watcher,
    required this.test,
    required this.recorder,
    required this.save,
    VoiceSettings settings = const VoiceSettings(),
  }) : _settings = settings,
       _normal = settings {
    _gate = VoiceGate(
      setOpen: (open) => unawaited(_setOpen(open)),
      level: calls.voiceLevel,
      talkKeyWatcher: watcher,
      isForSoftVoice: () => calls.nightVoice.isOn,
    );
    _lost = watcher?.lost.listen((_) => unawaited(_applyGate()));
    calls.state.addListener(_onUse);
    calls.viewerVoice.state.addListener(_onUse);
    calls.state.addListener(_onReadyForGame);
    unawaited(calls.setNoiseSuppression(_settings.noise));
    _streams = StreamsSpeakerWatch(
      calls: calls,
      settings: () => _settings,
      tell: _tell,
    );
    _applyLoudness();
  }

  final CallService calls;

  /// Null where the system has no way to watch a key.
  final HoldWatcher? watcher;

  /// Whether push to talk uses a button on the screen, because there is no key.
  bool get usesButton => watcher == null;

  /// The test that the settings use. It picks devices for the whole app, so it
  /// has to end before a call begins.
  final MicrophoneTest test;

  /// Records voice messages. It ends before a call begins too.
  final MessageRecorder recorder;

  /// Keeps the settings on this device.
  final Future<void> Function(VoiceSettings settings) save;

  /// How often to look for unplugged devices during a call.
  static const deviceCheck = Duration(seconds: 2);

  late final VoiceGate _gate;
  StreamSubscription<void>? _lost;
  Timer? _devices;
  var _use = _Use.none;

  /// How many calls are being joined. The call service doesn't know of them at first.
  var _joining = 0;
  var _isCheckingDevices = false;
  var _isDisposed = false;

  /// What counts now.
  VoiceSettings get settings => _settings;
  VoiceSettings _settings;

  /// The talk key for when no game has one of its own.
  HoldTrigger? get normalKey => _normal.talkKey;

  /// What opens the microphone then.
  VoiceMode get normalMode => _normal.mode;

  /// What the person chose for when no game has settings of its own.
  VoiceSettings _normal;

  /// What the game that runs now has in place of that.
  GameVoice? _game;

  /// What [useForGame] asked for and can't have yet, and what to say then.
  ({GameVoice? game, String? notice, String why})? _next;
  var _isMutingForGame = false;

  /// Set once a game changed push to talk to talking by voice, until the person unmutes
  /// themselves in a call. Until then, calls start muted. Says why, as [mutedBecause] does.
  String? _startsMuted;
  bool get startsMuted => _startsMuted != null;

  /// What muted the person, such as "Valheim started". Null once they unmute, and if they
  /// did it themselves.
  String? get mutedBecause => calls.state.value.isMuted ? _mutedBecause : null;
  String? _mutedBecause;

  /// What came of watching the talk key, or null before that was tried.
  StartResult? get keyResult => _keyResult;
  StartResult? _keyResult;

  /// Something the person should know, such as an unplugged microphone.
  String? get notice => _notice;
  String? _notice;

  /// Where Null9's own sounds go now. While their speaker is unplugged during a call, they
  /// go where the voices go.
  String? get speakerForSounds => _isSoundsSpeakerGone
      ? _settings.speakerId
      : _settings.soundsSpeakerId ?? _settings.speakerId;
  var _isSoundsSpeakerGone = false;

  late final _microphone = _Device(
    'microphone',
    calls.microphones,
    calls.useMicrophone,
    // A call opens the first one, unless told otherwise.
    startsWithFirst: true,
    canMove: calls.systemMovesMicrophone,
    beforeOther: _closeForOther,
  );
  late final _speaker = _Device('speaker', calls.speakers, calls.useSpeaker);
  late final StreamsSpeakerWatch _streams;

  /// Where the person hears streams and their own soundboard now.
  String? get speakerForStreams => _streams.isAway
      ? _settings.speakerId
      : _settings.streamsSpeakerId ?? _settings.speakerId;

  /// Joins with the microphone closed, whatever the mode.
  ///
  /// Leaving before the call service knows of the call can't cancel it there, so
  /// [isCancelled] is asked again before that. Someone who joins [isMuted] stays so
  /// until they unmute themselves, and likewise if they join [isDeafened].
  Future<void> join(
    CallAccess access, {
    bool Function()? isCancelled,
    bool isMuted = false,
    bool isDeafened = false,
  }) async {
    _joining++;
    try {
      await test.stop();
      await recorder.stop();
      if (isCancelled?.call() ?? false) return;
      await calls.join(
        access,
        microphoneOpen: false,
        isMuted: isMuted || _startsMuted != null,
        isDeafened: isDeafened,
      );
      if (_startsMuted case final why? when calls.state.value.isMuted) {
        _tellMuted(why);
      }
    } finally {
      _joining--;
      _onReadyForGame();
    }
  }

  /// The microphone that the person chose. Null stands for the system's choice, which also
  /// takes the place of one that is gone, as in a call.
  Future<AudioDevice?> chosenMicrophone() async {
    final id = _settings.microphoneId;
    if (id == null) return null;
    final all = await calls.microphones();
    return all.where((device) => device.id == id).firstOrNull;
  }

  /// Whether nothing else needs the microphone, so that a voice message can have it.
  bool get canRecord =>
      _joining == 0 &&
      calls.state.value.phase == CallPhase.idle &&
      !calls.viewerVoice.state.value.isOn;

  /// Records a voice message with the chosen microphone and noise removal, until
  /// [recorder] stops. That can happen by itself, because a call goes first. Then
  /// [onEnded] is called. Does nothing if [isCancelled] answers true before the microphone
  /// opens. Throws a [CallException] if it can't record.
  Future<void> record({
    required void Function(Uint8List sound) onSound,
    required void Function() onEnded,
    required bool Function() isCancelled,
  }) async {
    await test.stop();
    final microphone = await chosenMicrophone();
    if (isCancelled()) return;
    if (!canRecord) {
      throw const CallException('A call is using the microphone.');
    }
    await recorder.start(
      onSound: onSound,
      onEnded: onEnded,
      microphone: microphone,
      noise: _settings.noise,
    );
  }

  /// Whether the microphone would open now without the person doing anything more, once
  /// nothing else keeps it closed.
  bool get opensByItself =>
      !calls.state.value.isMuted &&
      (_settings.mode == VoiceMode.voiceActivation || _gate.isOpen);

  /// Called when the person presses the key or button to talk in a call, also while they
  /// are muted.
  void Function()? onTalkKey;

  /// Says whether the person holds the button on the screen.
  void hold(bool held) => _gate.hold(held);

  /// Says that something took the button away from the finger.
  void letGo() => _gate.letGo();

  Future<void> change(VoiceSettings settings) async {
    final old = _settings;
    _game = _game?.yielding(old, settings);
    if (_next case (:final game?, :final notice, :final why)) {
      _next = (game: game.yielding(old, settings), notice: notice, why: why);
    }
    if (settings.mode != old.mode) _startsMuted = null;
    _normal = _game?.under(settings, _normal) ?? settings;
    _settings = settings;
    _notice = null;
    if (settings.talkKey != old.talkKey) _keyResult = null;
    notifyListeners();
    unawaited(save(_normal));
    if (settings.mode != old.mode ||
        settings.talkKey != old.talkKey ||
        settings.threshold != old.threshold) {
      if (_use != _Use.none) {
        await _applyGate();
      } else if (settings.talkKey != old.talkKey ||
          (settings.mode != old.mode &&
              settings.mode == VoiceMode.pushToTalk)) {
        // Also when the mode changes, because KDE forgets a key that was not asked for
        // during the calls in between.
        await _tryKey();
      }
    }
    _applyLoudness();
    if (settings.noise != old.noise) {
      await calls.setNoiseSuppression(settings.noise);
    }
    if (settings.streamsSpeakerId != old.streamsSpeakerId ||
        settings.speakerId != old.speakerId) {
      _streams.onChanged();
    }
    if (_use != _Use.none) await _checkDevices();
  }

  void _applyLoudness() => calls
    ..setEvenVoices(_settings.evenVoices)
    ..setMicrophoneAlerts(_settings.microphoneAlerts);

  /// Uses [game] in place of some of the normal settings, until this is called again. Null
  /// goes back to them. Nothing of it is kept, and what the person changes meanwhile counts
  /// more. Says [notice] once it is in use. [why] says what happened, for [mutedBecause].
  ///
  /// It never opens the microphone. If talking would open it afterwards, the person is
  /// muted first. Outside a call, they are muted when they join the next one. It waits while they hold a key to talk or to whisper, are deafened, or
  /// join a call.
  void useForGame(
    GameVoice? game, {
    String? notice,
    String why = 'a game started or ended',
  }) {
    _next = (game: game, notice: notice, why: why);
    unawaited(_switchForGame());
  }

  /// Takes [key] away from push to talk, because a hotkey has it now. Otherwise one press
  /// would do both. A game's talk key and the normal one are two keys, and the other stays.
  void giveUpKey(HoldTrigger key) {
    if (_next case (:final game?, :final notice, :final why)
        when game.talkKey == key) {
      _next = (game: game.withoutKey(), notice: notice, why: why);
    }
    if (_game?.talkKey == null) {
      if (_settings.talkKey == key) {
        unawaited(change(_settings.withTalkKey(null)));
      }
      return;
    }
    if (_normal.talkKey == key) {
      _normal = _normal.withTalkKey(null);
      unawaited(save(_normal));
      _tell(
        'A hotkey has the key of push to talk now. Once the game ends, push to talk has '
        'no key.',
      );
    }
    if (_settings.talkKey != key) return;
    _game = _game!.withoutKey();
    _settings = _game!.over(_normal);
    _keyResult = null;
    notifyListeners();
    unawaited(_applyGate(afterRelease: true));
  }

  bool get _canSwitchForGame {
    final call = calls.state.value;
    return !_isDisposed &&
        _joining == 0 &&
        call.phase != CallPhase.joining &&
        !call.isDeafened &&
        call.whispers.heldKey == null &&
        !_gate.isHeldOpen;
  }

  /// Whether [settings] would let someone be heard who has to hold a key now.
  bool _opensWith(VoiceSettings settings) =>
      settings.mode == VoiceMode.voiceActivation &&
      _settings.mode != VoiceMode.voiceActivation &&
      switch (_use) {
        _Use.none => false,
        _Use.viewers => calls.viewerVoice.state.value.isOn,
        // A check for bad sound only borrows the microphone, and gives it back open.
        _Use.call =>
          !calls.state.value.isMuted || calls.state.value.opensAfterCheck,
      };

  /// Not at once, because the gate can be in the middle of a change.
  void _onReadyForGame() {
    if (_use == _Use.call && !calls.state.value.isMuted) {
      _startsMuted = null;
      if (_mutedBecause case final why?) {
        _mutedBecause = null;
        if (_notice == _mutedFor(why)) dismissNotice();
      }
    }
    if (_next != null) scheduleMicrotask(() => unawaited(_switchForGame()));
  }

  Future<void> _switchForGame() async {
    if (_isMutingForGame || _next == null || !_canSwitchForGame) return;
    VoiceSettings wanted() => _next!.game?.over(_normal) ?? _normal;
    String? muted;
    if (_opensWith(wanted())) {
      _isMutingForGame = true;
      try {
        muted = await _muteForGame(_next!.why);
      } finally {
        _isMutingForGame = false;
      }
      // Anything can have happened meanwhile.
      if (_next == null || !_canSwitchForGame || _opensWith(wanted())) return;
    }
    final old = _settings;
    final settings = _settings = wanted();
    final (:game, :notice, :why) = _next!;
    _game = game;
    _next = null;
    if (settings.mode != old.mode) {
      _startsMuted = settings.mode == VoiceMode.voiceActivation ? why : null;
    }
    final hasOtherKey = settings.talkKey != old.talkKey;
    if (hasOtherKey) _keyResult = null;
    if (muted != null && notice != null) _tell('$muted $notice');
    if (muted == null && notice != null) _tell(notice);
    notifyListeners();
    if (hasOtherKey || settings.mode != old.mode) {
      await _applyGate(afterRelease: true);
    }
  }

  static String _mutedFor(String why) =>
      'You are muted, because $why. Your voice opens the microphone now, so unmute '
      'yourself when you want to talk.';

  String _tellMuted(String why) {
    _mutedBecause = why;
    final message = _mutedFor(why);
    _tell(message);
    return message;
  }

  /// Answers what it told the person, if they are muted now.
  Future<String?> _muteForGame(String why) async {
    if (_use == _Use.viewers) {
      calls.viewerVoice.turnOff(
        'Viewers can\'t hear you, because $why and your voice opens the microphone now. '
        'Turn it on again when you want to talk.',
      );
      return null;
    }
    try {
      await calls.setMuted(true);
    } on CallException catch (error) {
      _tell(error.message);
      return null;
    }
    // A call that is closing has nothing left to mute.
    return calls.state.value.isMuted ? _tellMuted(why) : null;
  }

  void dismissNotice() {
    _notice = null;
    notifyListeners();
  }

  /// Desktops on Wayland ask for permission the first time. Ask while the person
  /// is in the settings, not in the middle of their next call.
  Future<void> _tryKey() async {
    final key = _settings.talkKey;
    if (key == null) return;
    final result = await watcher?.start(key);
    // What began in the meantime uses the key now.
    if (_use == _Use.none) await watcher?.stop();
    _setKeyResult(result);
  }

  Future<void> _applyGate({bool afterRelease = false}) async {
    if (_use == _Use.none) return;
    _setKeyResult(await _gate.apply(_settings, afterRelease: afterRelease));
  }

  void _setKeyResult(StartResult? result) {
    // Null and "stopped" say that something newer took over.
    if (_isDisposed || result == null) return;
    if (result case CannotWatch(reason: CannotWatchReason.stopped)) return;
    _keyResult = result;
    notifyListeners();
  }

  void _onUse() {
    if (!canRecord) unawaited(recorder.stop());
    final use = switch (calls.state.value.phase) {
      CallPhase.inCall || CallPhase.reconnecting => _Use.call,
      CallPhase.idle when calls.viewerVoice.state.value.isOn => _Use.viewers,
      CallPhase.idle || CallPhase.joining => _Use.none,
    };
    if (use == _use) return;
    _use = use;
    _devices?.cancel();
    if (use != _Use.none) {
      if (use == _Use.viewers) unawaited(test.stop());
      _microphone.reset();
      _speaker.reset();
      _devices = Timer.periodic(deviceCheck, (_) => unawaited(_checkDevices()));
      unawaited(_checkDevices());
      unawaited(_applyGate());
    } else {
      unawaited(_gate.stop());
    }
  }

  Future<void> _setOpen(bool open) async {
    if (!open) _onReadyForGame();
    try {
      await calls.setMicrophoneOpen(open);
    } on CallException catch (error) {
      _tell(error.message);
    }
    if (open && _use == _Use.call && _gate.isHeldOpen) onTalkKey?.call();
  }

  Future<void> _checkDevices() async {
    if (_isCheckingDevices) return;
    _isCheckingDevices = true;
    try {
      final messages = [
        await _microphone.check(_settings.microphoneId),
        // Nobody talks to them without a call.
        if (_use == _Use.call) await _speaker.check(_settings.speakerId),
      ].nonNulls;
      await _checkSoundsSpeaker();
      if (messages.isNotEmpty) _tell(messages.join(' '));
    } on CallException catch (error) {
      _tell(error.message);
    } finally {
      _isCheckingDevices = false;
    }
  }

  Future<void> _checkSoundsSpeaker() async {
    final chosen = _settings.soundsSpeakerId;
    final all = chosen == null ? null : await calls.speakers();
    _isSoundsSpeakerGone =
        all != null && !all.any((device) => device.id == chosen);
  }

  /// Nobody chose the microphone that comes next, so it must not open by itself. Answers
  /// whether the person has to unmute.
  Future<bool> _closeForOther() async {
    if (calls.state.value.isMuted) return false;
    if (_settings.mode == VoiceMode.pushToTalk) {
      // It opens with the next press, not with a key that is still held.
      await _applyGate(afterRelease: true);
      return false;
    }
    if (_use == _Use.viewers) {
      calls.viewerVoice.turnOff(
        'Viewers can\'t hear you any more, because your microphone was unplugged.',
      );
      return false;
    }
    await calls.setMuted(true);
    return true;
  }

  void _tell(String message) {
    if (_isDisposed || message == _notice) return;
    _notice = message;
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    calls.state.removeListener(_onUse);
    calls.viewerVoice.state.removeListener(_onUse);
    calls.state.removeListener(_onReadyForGame);
    _devices?.cancel();
    _streams.dispose();
    unawaited(_lost?.cancel());
    unawaited(_gate.stop());
    super.dispose();
  }
}

/// Keeps a call on the chosen device, or on another one while that is gone.
class _Device {
  _Device(
    this.kind,
    this.load,
    this.use, {
    this.startsWithFirst = false,
    this.canMove = false,
    this.beforeOther,
  });

  final String kind;
  final Future<List<AudioDevice>> Function() load;
  final Future<void> Function(AudioDevice device) use;

  /// Whether the system's choice is the first one listed. Otherwise it is not known.
  final bool startsWithFirst;

  /// Whether the system's choice can change by itself during the call.
  final bool canMove;

  /// Runs before a device that the person did not choose is used. Answers whether it
  /// muted them.
  final Future<bool> Function()? beforeOther;

  AudioDevice? _inUse;

  /// Whether there was none to use at the last look.
  var _hasNone = false;

  /// The chosen device that another one stands in for.
  String? _missingId;

  void reset() {
    _inUse = null;
    _missingId = null;
    _hasNone = false;
  }

  /// Returns what to tell the person, if anything changed by itself.
  Future<String?> check(String? chosenId) async {
    final devices = await load();
    final before = _inUse;
    final chosen = devices.where((device) => device.id == chosenId).firstOrNull;
    if (chosen != null) {
      if (before != chosen) await _use(chosen);
      final isBack = chosenId == _missingId;
      _missingId = null;
      return isBack ? '${chosen.realName} is connected again.' : null;
    }
    if (before == null && chosenId == null && !_hasNone) {
      // The system handles its own choice, as long as it is there.
      if (startsWithFirst) {
        _inUse = devices.firstOrNull;
        _hasNone = devices.isEmpty;
      }
      return null;
    }
    final isMoving = canMove && chosenId == null;
    if (before != null && before.isIn(devices)) {
      if (isMoving) _inUse = devices.first;
      return null;
    }
    final next = devices.firstOrNull;
    if (next == null && _hasNone) return null;
    final isMuted = await beforeOther?.call() ?? false;
    _inUse = null;
    _missingId = chosenId;
    if (next == null) {
      _hasNone = true;
      return isMuted
          ? 'No $kind is connected, so you are muted.'
          : 'No $kind is connected.';
    }
    if (isMoving) {
      // The system already did. Choosing one would keep it from doing so again.
      _inUse = next;
      _hasNone = false;
    } else {
      await _use(next);
    }
    final what = before != null
        ? '${before.realName} was unplugged'
        : 'Your $kind was not connected';
    return isMuted
        ? '$what, so you are muted. Unmute to use ${next.realName}.'
        : '$what. Using ${next.realName}.';
  }

  Future<void> _use(AudioDevice device) async {
    await use(device);
    _inUse = device;
    _hasNone = false;
  }
}
