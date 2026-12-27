import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'call_encryption.dart';
import 'call_key_library.dart';
import 'key_agreement.dart';
import 'keys/api.dart';

/// Carries the call key messages of one voice channel to and from the Null9 server.
abstract interface class KeyChannel {
  String get channelId;

  /// Everything from the server whose type starts with `call_`.
  Stream<Map<String, Object?>> get messages;

  /// Fires when there is a new connection after one was lost.
  Stream<void> get reconnections;

  /// Without a connection the message is lost. The next one starts by catching up.
  void send(Map<String, Object?> message);

  /// Our device keys on that server.
  CallDevices get devices;

  /// The name to show for someone, by their user id.
  String nameOf(String userId);

  /// What this app knows about someone's device, by its public key as text.
  DeviceTrust trustOf(String userId, String deviceKey);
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

/// Our device key on one server, from signing in to signing out. So others can tell that
/// the same device came back.
class CallDevices {
  /// Without a [store], the key is gone once the app closes. [onProblem] runs before a
  /// new key is made.
  CallDevices({this._store, this._onProblem});

  final SecretStore? _store;
  final void Function(DeviceKeyProblem problem)? _onProblem;
  final _kept = <String, Future<CallDevice>>{};
  bool _isDisposed = false;

  /// Our device for one call. Dispose it afterwards, with its unused key packages.
  Future<CallDevice> forCall(String identity) async {
    // Only the first belongs to this sign-in. No honest server names us differently later.
    final store = _kept.isEmpty && !_isDisposed ? _store : null;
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
      await store.save(_encode(identity, device));
      // Signing out has already cleared the store, and must stay the last word.
      if (_isDisposed) await store.clear();
    } on SecretStoreException {
      if (!_isDisposed) _onProblem?.call(DeviceKeyProblem.notKept);
    }
    return device;
  }

  static String _encode(String identity, CallDevice device) {
    final key = device.save();
    try {
      return jsonEncode({'device': identity, 'key': base64Encode(key)});
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  /// Null if it is damaged, or belongs to another sign-in.
  static CallDevice? _decode(String identity, String saved) {
    Uint8List? key;
    try {
      final json = jsonDecode(saved) as Map<String, Object?>;
      if (json['device'] != identity) return null;
      key = base64Decode(json['key'] as String);
      return CallDevice.load(identity: identity, saved: key);
    } on FormatException {
      return null;
    } on TypeError {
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
class CallKeyLink {
  CallKeyLink._(
    this.channel,
    this.me,
    this._device,
    this._encryption,
    this._onChanged,
  ) {
    _keys = KeyAgreement(
      channelId: channel.channelId,
      device: _device,
      keys: _encryption.keys!,
      send: channel.send,
      onChanged: _changed,
    );
    _listening = [
      channel.messages.listen(_keys.receive),
      channel.reconnections.listen((_) => _keys.reconnected()),
    ];
  }

  /// Starts agreeing on keys for [encryption]. [onChanged] runs after every change. When
  /// there are no keys any more, it must close every track before it returns.
  static Future<CallKeyLink> open({
    required KeyChannel channel,
    required String me,
    required CallEncryption encryption,
    required void Function() onChanged,
  }) async {
    await loadCallKeyLibrary();
    return CallKeyLink._(
      channel,
      me,
      await channel.devices.forCall(me),
      encryption,
      onChanged,
    );
  }

  static const _longestWait = Duration(seconds: 30);

  final KeyChannel channel;

  /// Our identity in the call.
  final String me;
  final CallDevice _device;
  final CallEncryption _encryption;
  final void Function() _onChanged;
  late final KeyAgreement _keys;
  late final List<StreamSubscription<void>> _listening;
  final _firstAnswer = Completer<void>();

  KeyPhase get phase => _keys.phase;
  String? get reason => _keys.reason;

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

  void _changed() {
    // Before anything else, because the keys go as soon as this returns.
    _encryption.hasKeys = phase == KeyPhase.ready;
    if (phase != KeyPhase.joining && !_firstAnswer.isCompleted) {
      _firstAnswer.complete();
    }
    _onChanged();
  }

  void close() {
    for (final one in _listening) {
      unawaited(one.cancel());
    }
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
