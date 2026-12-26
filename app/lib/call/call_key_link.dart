import 'dart:async';
import 'dart:convert';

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
}

/// Our device key on one server, from signing in to signing out or closing the app. So
/// others can tell that the same device came back.
class CallDevices {
  final _kept = <String, CallDevice>{};

  /// Our device for one call. Dispose it afterwards, with its unused key packages.
  CallDevice forCall(String identity) =>
      (_kept[identity] ??= CallDevice(identity: identity)).forCall();

  /// Forgets the key. A call that is still ending has its own hold on it.
  void dispose() {
    for (final device in _kept.values) {
      device.dispose();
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
      channel.devices.forCall(me),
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
  String? get code => _keys.code.isEmpty
      ? null
      : _keys.code.map((group) => '$group'.padLeft(5, '0')).join(' ');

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
