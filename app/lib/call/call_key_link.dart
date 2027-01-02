import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'call_encryption.dart';
import 'call_key_library.dart';
import 'key_agreement.dart';
import 'keys/api.dart';
import 'recording_agreement.dart';
import 'whisper_agreement.dart';

/// Carries the call key messages of one voice channel to and from the Null9 server.
abstract interface class KeyChannel {
  String get channelId;

  /// Everything from the server whose type starts with `call_` or `whisper_`.
  Stream<Map<String, Object?>> get messages;

  /// Fires when there is a new connection after one was lost.
  Stream<void> get reconnections;

  /// Fires as soon as the connection is lost.
  Stream<void> get disconnections;

  /// Whether there is a connection now.
  bool get isConnected;

  /// Without a connection the message is lost. The next one starts by catching up.
  void send(Map<String, Object?> message);

  /// Our device keys on that server.
  CallDevices get devices;

  /// The name to show for someone, by their user id.
  String nameOf(String userId);

  /// Fires when [nameOf] may answer something else.
  Stream<void> get nameChanges;

  /// What this app knows about someone's device, by its public key as text.
  DeviceTrust trustOf(String userId, String deviceKey);

  /// Whom the person let listen to their whispers on that server.
  WhisperAnswers get whisperAnswers;

  /// Whether whispers from someone are played. Never say yes unless the app shows who
  /// whispers.
  bool acceptsWhispersFrom(String userId);

  /// Fires when [acceptsWhispersFrom] may answer something else.
  Stream<void> get whisperChanges;

  /// Access for whispering to another voice channel, from
  /// `POST /channels/{channel}/whisper`.
  Future<({String server, String token})> whisperAccess(String channelId);
}

/// Keeps one secret in the system's key store, and nowhere else.
abstract interface class SecretStore {
  /// Whether one was saved and never deleted on purpose. This is known even if the key
  /// store has lost it.
  bool get wasSaved;

  /// What was saved, or null. Throws a [SecretStoreException] if it can't be read now.
  Future<String?> load();
  Future<void> save(String secret);
  Future<void> clear();
}

/// The system's key store could not be used.
class SecretStoreException implements Exception {
  const SecretStoreException();
}

/// Why others will see this device as a new one.
enum DeviceKeyProblem {
  /// The key store has lost the key, or it is damaged. There will be a new one.
  lost,

  /// The key store can't be used, so this key is gone once the app closes.
  notKept,
}

/// What this app knows about one device in a call. Only [verified] is a sign of trust. The
/// others go from the most serious to the least.
enum DeviceTrust {
  /// The person compared a code with this person on this device.
  verified,

  /// It has the key of a device that was verified for someone else.
  wrongPerson,

  /// It was verified once, and the person took that back.
  removed,

  /// Another device of this person was verified, and this one was not.
  otherDevice,

  /// It has a name that looks like that of someone else who was verified.
  sameName,

  /// This person was in an earlier call, and never with this device.
  newDevice,
  notVerified;

  /// Whether something is wrong, or may well be.
  bool get isWarning => switch (this) {
    wrongPerson || removed || otherDevice || sameName => true,
    verified || newDevice || notVerified => false,
  };
}

/// Our device key for one account, until the person signs out. So others can tell that the
/// same device came back.
class CallDevices {
  /// Without a [store], the key is gone once the app closes. The store is that of
  /// [accountId]. [onProblem] runs before a new key is made.
  CallDevices({this._accountId, this._store, this._onProblem});

  final String? _accountId;
  final SecretStore? _store;
  final void Function(DeviceKeyProblem problem)? _onProblem;
  final _kept = <String, Future<CallDevice>>{};
  bool _isDisposed = false;

  /// Our device for one call. Dispose it afterwards, with its unused key packages.
  Future<CallDevice> forCall(String identity) async {
    // The server gives out the name. A false one must not replace the key that is saved.
    final isOurs = identity.split(':').first == _accountId;
    final store = isOurs && !_isDisposed ? _store : null;
    try {
      final device = await (_kept[identity] ??= _open(identity, store));
      return device.forCall();
    } on CallKeyError {
      unawaited(_kept.remove(identity));
      rethrow;
    }
  }

  Future<CallDevice> _open(String identity, SecretStore? store) async {
    if (store == null) return CallDevice(identity: identity);
    final String? saved;
    try {
      saved = await store.load();
    } on SecretStoreException {
      // It may only be locked, so the key in there is left alone.
      _onProblem?.call(DeviceKeyProblem.notKept);
      return CallDevice(identity: identity);
    }
    if (saved != null) {
      if (_decode(identity, saved) case final device?) return device;
    }
    if (saved != null || store.wasSaved) {
      _onProblem?.call(DeviceKeyProblem.lost);
    }
    final device = CallDevice(identity: identity);
    if (_isDisposed) return device;
    try {
      await store.save(_encode(device));
    } on SecretStoreException {
      if (!_isDisposed) _onProblem?.call(DeviceKeyProblem.notKept);
    }
    return device;
  }

  static String _encode(CallDevice device) {
    final key = device.save();
    try {
      return base64Encode(key);
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  /// Null if it is damaged.
  static CallDevice? _decode(String identity, String saved) {
    Uint8List? key;
    try {
      key = base64Decode(saved);
      return CallDevice.load(identity: identity, saved: key);
    } on FormatException {
      return null;
    } on CallKeyError {
      return null;
    } finally {
      key?.fillRange(0, key.length, 0);
    }
  }

  /// Forgets the key. A call that is still ending has its own hold on it.
  void dispose() {
    _isDisposed = true;
    for (final device in _kept.values) {
      device.then((device) => device.dispose()).ignore();
    }
    _kept.clear();
  }
}

/// Our place in the keys of one call, from joining to leaving.
class CallKeyLink implements WhisperHost {
  CallKeyLink._(
    this.channel,
    this.me,
    this._device,
    this._encryption,
    this._onChanged,
    this._onWhispersChanged,
    void Function(RecordingEnd why) onRecordingEnded,
  ) {
    recordings = RecordingAgreement(
      channelId: channel.channelId,
      send: channel.send,
      onChanged: _onChanged,
      onEnded: onRecordingEnded,
      isConnected: () => channel.isConnected,
    );
    whispers = WhisperAgreement(
      me: me,
      host: this,
      answers: channel.whisperAnswers,
      onChanged: _onWhispersChanged,
    );
    _keys = KeyAgreement(
      channelId: channel.channelId,
      device: _device,
      keys: _encryption.keys!,
      send: channel.send,
      onChanged: _changed,
      isTaken: whispers.isTaken,
    );
    _listening = [
      channel.messages.listen((message) {
        recordings.receive(message);
        _keys.receive(message);
        whispers.receive(message);
      }),
      channel.reconnections.listen((_) {
        // The server takes nothing about whispers before the call itself is back.
        _keys.reconnected();
        _isConnected = true;
        whispers.reconnected();
      }),
      channel.disconnections.listen((_) {
        _isConnected = false;
        recordings.disconnected();
        whispers.callChanged();
      }),
      channel.whisperChanges.listen((_) => whispers.callChanged()),
      channel.nameChanges.listen((_) => _onChanged()),
    ];
  }

  /// Starts agreeing on keys for [encryption]. [onChanged] runs after every change. When
  /// there are no keys any more, it must close every track before it returns.
  /// [onWhispersChanged] is the same for each whisper. When [onRecordingEnded] runs, our
  /// recording must take nothing more by the time that it returns.
  static Future<CallKeyLink> open({
    required KeyChannel channel,
    required String me,
    required CallEncryption encryption,
    required void Function() onChanged,
    required void Function() onWhispersChanged,
    required void Function(RecordingEnd why) onRecordingEnded,
  }) async {
    await loadCallKeyLibrary();
    return CallKeyLink._(
      channel,
      me,
      await channel.devices.forCall(me),
      encryption,
      onChanged,
      onWhispersChanged,
      onRecordingEnded,
    );
  }

  static const _longestWait = Duration(seconds: 30);

  final KeyChannel channel;

  /// Our identity in the call.
  final String me;
  final CallDevice _device;
  final CallEncryption _encryption;
  final void Function() _onChanged;
  final void Function() _onWhispersChanged;
  late final WhisperAgreement whispers;
  late final RecordingAgreement recordings;

  /// Without a connection there are no whispers. After a new one, only once the call has
  /// caught up.
  late bool _isConnected = channel.isConnected;
  late final KeyAgreement _keys;
  late final List<StreamSubscription<void>> _listening;
  final _firstAnswer = Completer<void>();

  KeyPhase get phase => _keys.phase;
  String? get reason => _keys.reason;

  /// The key of the Null9 server while there are keys, also without a connection to it.
  Uint8List? get serverKeyOfCall => _keys.serverKey;

  /// Everyone who has the keys, as LiveKit names them.
  Iterable<String> get people => _keys.members.map((member) => member.identity);

  /// The public device key of each of them, as text.
  Map<String, String> get deviceKeys => {
    for (final member in _keys.members)
      member.identity: base64Encode(member.deviceKey),
  };

  /// The call code as people read it to each other, or null without keys.
  String? get code => _keys.code.isEmpty ? null : _asText(_keys.code);

  /// The code to compare with the person on one device, or null without keys. It shows that
  /// both apps mean the same two devices.
  String? personCode(String identity) {
    final code = _keys.personCode(identity);
    return code == null ? null : _asText(code);
  }

  static String _asText(List<int> code) =>
      code.map((group) => '$group'.padLeft(5, '0')).join(' ');

  /// Completes once there are keys, or when it is clear that there will be none.
  Future<void> join() {
    _keys.join();
    return _firstAnswer.future.timeout(_longestWait, onTimeout: () {});
  }

  /// This device went to another network. Nothing is sent until the server has said which
  /// keys are in use.
  void networkChanged() => _keys.networkChanged();

  /// Whether that is so now.
  bool get isHeld => _keys.isHeld;

  void _changed() {
    // Before anything else, because the keys go as soon as this returns.
    _encryption
      ..hasKeys = phase == KeyPhase.ready
      ..isHeld = _keys.isHeld;
    if (phase != KeyPhase.joining && !_firstAnswer.isCompleted) {
      _firstAnswer.complete();
    }
    _onChanged();
    whispers.callChanged();
  }

  // What whispers need

  @override
  String get channelId => channel.channelId;

  @override
  List<int>? get serverKey => _isConnected ? _keys.serverKey : null;

  @override
  String? keyInCall(String identity) => deviceKeys[identity];

  @override
  DeviceTrust trustOf(String userId, String deviceKey) =>
      channel.trustOf(userId, deviceKey);

  @override
  bool accepts(String userId) => channel.acceptsWhispersFrom(userId);

  @override
  CallDevice newDevice() => _device.forCall();

  @override
  void send(Map<String, Object?> message) => channel.send(message);

  void close() {
    for (final one in _listening) {
      unawaited(one.cancel());
    }
    whispers.close();
    recordings.close();
    _keys.leave();
    if (!_firstAnswer.isCompleted) _firstAnswer.complete();
    // The unused key packages go with it.
    _device.dispose();
  }
}

/// What to tell someone whose call ended for [reason], as the server named it.
String whyCallEnded(String? reason) => switch (reason) {
  'removed' => 'You were removed from the call.',
  'channel_deleted' => 'The call was ended, because its channel is gone.',
  'forbidden' => 'You may not join this call.',
  'full' => 'This call is full.',
  'unavailable' =>
    'Calls do not work on this server right now. Try again later.',
  'timed_out' => 'The connection was lost.',
  _ => 'The server had a problem with this call, so you left it.',
};
