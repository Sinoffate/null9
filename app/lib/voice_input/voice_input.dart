import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:global_keys/global_keys.dart';

import '../call/call_access.dart';
import '../call/call_service.dart';
import '../call/microphone_test.dart';
import 'voice_gate.dart';
import 'voice_settings.dart';

/// Applies a person's microphone choices to their calls.
///
/// Join through [join], so that nobody is heard before they speak up or hold
/// their key.
class VoiceInput extends ChangeNotifier {
  VoiceInput({
    required this.calls,
    required this.watcher,
    required this.test,
    required this.save,
    this._settings = const VoiceSettings(),
  }) {
    _gate = VoiceGate(
      setOpen: (open) => unawaited(_setOpen(open)),
      level: calls.microphoneLevel,
      talkKeyWatcher: watcher,
    );
    _lost = watcher?.lost.listen((_) => unawaited(_applyGate()));
    calls.state.addListener(_onCall);
    unawaited(calls.setNoiseSuppression(_settings.noise));
  }

  final CallService calls;

  /// Null where the system has no way to watch a key.
  final HoldWatcher? watcher;

  /// Whether push to talk uses a button on the screen, because there is no key.
  bool get usesButton => watcher == null;

  /// The test that the settings use. It picks devices for the whole app, so it
  /// has to end before a call begins.
  final MicrophoneTest test;

  /// Keeps the settings on this device.
  final Future<void> Function(VoiceSettings settings) save;

  /// How often to look for unplugged devices during a call.
  static const deviceCheck = Duration(seconds: 2);

  late final VoiceGate _gate;
  StreamSubscription<void>? _lost;
  Timer? _devices;
  var _isInCall = false;
  var _isCheckingDevices = false;
  var _isDisposed = false;

  VoiceSettings get settings => _settings;
  VoiceSettings _settings;

  /// What came of watching the talk key, or null before that was tried.
  StartResult? get keyResult => _keyResult;
  StartResult? _keyResult;

  /// Something the person should know, such as an unplugged microphone.
  String? get notice => _notice;
  String? _notice;

  late final _microphone = _Device(
    'microphone',
    calls.microphones,
    calls.useMicrophone,
  );
  late final _speaker = _Device('speaker', calls.speakers, calls.useSpeaker);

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
    await test.stop();
    if (isCancelled?.call() ?? false) return;
    await calls.join(
      access,
      microphoneOpen: false,
      isMuted: isMuted,
      isDeafened: isDeafened,
    );
  }

  /// Says whether the person holds the button on the screen.
  void hold(bool held) => _gate.hold(held);

  /// Says that something took the button away from the finger.
  void letGo() => _gate.letGo();

  Future<void> change(VoiceSettings settings) async {
    final old = _settings;
    _settings = settings;
    _notice = null;
    if (settings.talkKey != old.talkKey) _keyResult = null;
    notifyListeners();
    unawaited(save(settings));
    if (settings.mode != old.mode ||
        settings.talkKey != old.talkKey ||
        settings.threshold != old.threshold) {
      if (_isInCall) {
        await _applyGate();
      } else if (settings.talkKey != old.talkKey ||
          (settings.mode != old.mode &&
              settings.mode == VoiceMode.pushToTalk)) {
        // Also when the mode changes, because KDE forgets a key that was not asked for
        // during the calls in between.
        await _tryKey();
      }
    }
    if (settings.noise != old.noise) {
      await calls.setNoiseSuppression(settings.noise);
    }
    if (_isInCall) await _checkDevices();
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
    // A call that began in the meantime uses the key now.
    if (!_isInCall) await watcher?.stop();
    _setKeyResult(result);
  }

  Future<void> _applyGate() async {
    if (!_isInCall) return;
    _setKeyResult(await _gate.apply(_settings));
  }

  void _setKeyResult(StartResult? result) {
    // Null and "stopped" say that something newer took over.
    if (_isDisposed || result == null) return;
    if (result case CannotWatch(reason: CannotWatchReason.stopped)) return;
    _keyResult = result;
    notifyListeners();
  }

  void _onCall() {
    final isInCall = switch (calls.state.value.phase) {
      CallPhase.inCall || CallPhase.reconnecting => true,
      CallPhase.idle || CallPhase.joining => false,
    };
    if (isInCall == _isInCall) return;
    _isInCall = isInCall;
    _devices?.cancel();
    if (isInCall) {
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
    try {
      await calls.setMicrophoneOpen(open);
    } on CallException catch (error) {
      _tell(error.message);
    }
  }

  Future<void> _checkDevices() async {
    if (_isCheckingDevices) return;
    _isCheckingDevices = true;
    try {
      final messages = [
        await _microphone.check(_settings.microphoneId),
        await _speaker.check(_settings.speakerId),
      ].nonNulls;
      if (messages.isNotEmpty) _tell(messages.join(' '));
    } on CallException catch (error) {
      _tell(error.message);
    } finally {
      _isCheckingDevices = false;
    }
  }

  void _tell(String message) {
    if (_isDisposed || message == _notice) return;
    _notice = message;
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    calls.state.removeListener(_onCall);
    _devices?.cancel();
    unawaited(_lost?.cancel());
    unawaited(_gate.stop());
    super.dispose();
  }
}

/// Keeps a call on the chosen device, or on another one while that is gone.
///
/// It only ever picks a device. Muting is up to the call, so a new microphone
/// starts out as muted as the old one.
class _Device {
  _Device(this.kind, this.load, this.use);

  final String kind;
  final Future<List<AudioDevice>> Function() load;
  final Future<void> Function(AudioDevice device) use;

  AudioDevice? _inUse;

  void reset() => _inUse = null;

  /// Returns what to tell the person, if anything changed by itself.
  Future<String?> check(String? chosenId) async {
    final devices = await load();
    AudioDevice? find(String? id) =>
        devices.where((device) => device.id == id).firstOrNull;
    final before = _inUse;
    final chosen = find(chosenId);
    if (chosen != null) {
      if (before?.id == chosen.id) return null;
      await _use(chosen);
      return null;
    }
    // The system handles its own choice, until this has picked another device.
    if (before == null && chosenId == null) return null;
    if (before != null && find(before.id) != null) return null;
    final next = devices.firstOrNull;
    _inUse = null;
    if (next == null) return 'No $kind is connected.';
    await _use(next);
    return before == null
        ? 'Your $kind is not connected. Using ${next.name}.'
        : '${before.name} was unplugged. Using ${next.name}.';
  }

  Future<void> _use(AudioDevice device) async {
    await use(device);
    _inUse = device;
  }
}
