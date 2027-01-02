import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'key_messages.dart';
import 'keys/api.dart';
import 'media_keys.dart';

enum KeyPhase {
  /// Waiting for a group. There are no keys, so nothing may be sent or played.
  joining,

  /// In the group, with keys.
  ready,

  /// Not in the call any more.
  ended,

  /// The server passed on something that an honest one would have refused. Only the
  /// person can join again.
  notPrivate,
}

/// Agrees the keys of one call with everyone in it, through the Null9 server.
///
/// This follows `docs/call-key-messages.md`. What is in the messages is made and checked
/// by the call key library.
class KeyAgreement {
  KeyAgreement({
    required this.channelId,
    required this._device,
    required this._keys,
    required this._send,
    required this._onChanged,
    this._isTaken = _isNeverTaken,
    this._create = CallGroup.create,
    this._join = CallGroup.join,
  });

  /// How long to wait after the server refused something for now.
  static const _tryAgainAfter = Duration(seconds: 5);

  /// The server removes a device that has not come back by then.
  static const _resumeWithin = Duration(seconds: 30);

  final String channelId;
  final CallDevice _device;
  final MediaKeys _keys;
  final void Function(Map<String, Object?> message) _send;

  /// Runs after every change, and always before the server hears of it. When [phase] is
  /// no longer [KeyPhase.ready], sending and playing must stop before this returns.
  final void Function() _onChanged;

  /// Whether something else uses a group with this id, such as a whisper.
  final bool Function(String groupId) _isTaken;
  static bool _isNeverTaken(String groupId) => false;

  final CallGroup Function({
    required CallDevice device,
    required String groupId,
    required List<int> serverKey,
  })
  _create;
  final CallGroup Function({
    required CallDevice device,
    required String groupId,
    required List<int> serverKey,
    required int epoch,
    required List<int> confirmationTag,
    required List<int> welcome,
  })
  _join;

  KeyPhase _phase = KeyPhase.ended;
  KeyPhase get phase => _phase;

  /// Why the call ended or has to be joined again, as the server named it.
  String? reason;

  /// Everyone in the group, each device by itself.
  List<CallMember> members = const [];

  /// Six groups of five digits. Those who see the same code share one group.
  List<int> code = const [];

  /// Twelve groups of five digits that only this device and [identity] can compare, or null
  /// without one. They change with every epoch.
  List<int>? personCode(String identity) {
    if (_phase != KeyPhase.ready) return null;
    try {
      return _group?.personCode(other: identity);
    } on CallKeyError {
      return null;
    }
  }

  CallGroup? _group;

  /// The group that we are in, or were told to make or wait for.
  String? _groupId;
  Uint8List? _serverKey;

  /// The key of the server, while we are in the group. Every group of this call has it.
  Uint8List? get serverKey => _phase == KeyPhase.ready ? _serverKey : null;
  Timer? _timer;

  /// Runs until the server has resumed the call on this connection.
  Timer? _resumeLimit;
  Timer? _resumeAgain;

  /// Whether nothing may be sent, because this device went to another network and the keys
  /// can have changed meanwhile. Until the server has said so, nobody here knows.
  bool get isHeld => _isHeld;
  bool _isHeld = false;

  /// The epoch that the group is in by the word of the server, since then.
  int? _heldFor;

  bool get _isActive => _phase == KeyPhase.joining || _phase == KeyPhase.ready;

  /// Enters the call. Only the person may do this after [KeyPhase.notPrivate].
  void join() {
    _stop(KeyPhase.joining);
    _tell('call_join', {'key_package': base64Encode(_device.keyPackage())});
  }

  void leave() {
    if (!_isActive) return;
    _stop(KeyPhase.ended);
    _tell('call_leave');
  }

  /// This device went to another network, and the connection to the server is being made
  /// anew. Call this before anything is sent over the new network.
  void networkChanged() {
    if (_phase != KeyPhase.ready) return;
    _isHeld = true;
    _heldFor = null;
    _onChanged();
  }

  /// Sends again once we have the keys that the server named, and use them.
  Future<void> _letGo() async {
    final group = _group;
    final epoch = _heldFor;
    if (!_isHeld || group == null || epoch == null) return;
    if (group.epoch() < epoch) return;
    // The others have had them for a while.
    await _keys.useNow(group.epoch());
    if (_group != group || _heldFor != epoch || !_isHeld) return;
    _isHeld = false;
    _onChanged();
  }

  /// There is a new connection to the server, after an old one was lost.
  void reconnected() {
    final group = _group;
    if (!_isActive) return;
    if (group == null) return join();
    _resumed();
    _resumeLimit = Timer(_resumeWithin, join);
    _resume(group);
  }

  void _resume(CallGroup group) {
    _tellGroup('call_resume', {
      'epoch': group.epoch(),
      'confirmation_tag': base64Encode(group.confirmationTag()),
    });
  }

  void _resumed() {
    _resumeLimit?.cancel();
    _resumeAgain?.cancel();
  }

  /// Takes any message from the server, and ignores those that are not for this call.
  void receive(Map<String, Object?> message) {
    if (message['channel_id'] != channelId || !_isActive) return;
    try {
      _receive(message);
    } on Unreadable {
      // A newer server may have changed it. If it mattered, the next commit shows it.
    } on CallKeyError {
      // The library itself failed, so start again.
      _outOfStep(0);
    }
  }

  void _receive(Map<String, Object?> message) {
    switch (message['type']) {
      case 'call_create_group':
        return _createGroup(message);
      case 'call_wait':
        final id = message.text('group_id');
        final serverKey = message.bytes('server_key');
        if (_isTaken(id)) return;
        _stop(KeyPhase.joining);
        _groupId = id;
        _serverKey = serverKey;
        return;
      case 'call_rejoin':
        reason = _word(message['reason']);
        return join();
      case 'call_ended':
        reason = _word(message['reason']);
        return _stop(KeyPhase.ended);
      case 'call_refused':
        return _refused(message['about'], message['code']);
    }
    // Epochs start again in every group, so look at the group first.
    if (_groupId == null || message['group_id'] != _groupId) return;
    if (message['type'] == 'call_welcome') return _welcome(message);
    final group = _group;
    if (group == null) return;
    switch (message['type']) {
      case 'call_resumed':
        final epoch = message.number('epoch');
        _resumed();
        _heldFor = epoch;
        unawaited(_letGo());
      case 'call_proposals':
        _proposals(group, message);
      case 'call_commit':
        _commit(group, message);
      case 'call_everyone_ready':
        _keys.everyoneHas(message.number('epoch'));
    }
  }

  void _createGroup(Map<String, Object?> message) {
    final id = message.text('group_id');
    final serverKey = message.bytes('server_key');
    if (_isTaken(id)) return;
    _stop(KeyPhase.joining);
    final CallGroup group;
    try {
      group = _create(device: _device, groupId: id, serverKey: serverKey);
    } on CallKeyError {
      return; // The server gives this up after 10 seconds.
    }
    _groupId = id;
    _serverKey = serverKey;
    _enter(group);
    _tellGroup('call_group_created', {
      'group_info': base64Encode(group.takeGroupInfo()!),
    });
  }

  void _welcome(Map<String, Object?> message) {
    final serverKey = _serverKey;
    if (_group != null || serverKey == null) return;
    final epoch = message.number('epoch');
    final CallGroup group;
    try {
      group = _join(
        device: _device,
        groupId: _groupId!,
        serverKey: serverKey,
        epoch: epoch,
        confirmationTag: message.bytes('confirmation_tag'),
        welcome: message.bytes('welcome'),
      );
    } on CallKeyError catch (error) {
      return _giveUp(error, epoch, 'welcome');
    }
    _enter(group);
    _tellGroup('call_ready', {'epoch': epoch});
  }

  void _proposals(CallGroup group, Map<String, Object?> message) {
    if (message.number('epoch') != group.epoch()) return;
    _timer?.cancel();
    final wait = message['commit_after_ms'];
    if (!_take(group, message.list('proposals')) || wait is! int) return;
    _timer = Timer(Duration(milliseconds: wait < 0 ? 0 : wait), () {
      final NewCommit made;
      try {
        made = group.commit();
      } on CallKeyError {
        return; // The next person in line does it.
      }
      final welcome = made.welcome;
      _tellGroup('call_commit', {
        'epoch': group.epoch(),
        'commit': base64Encode(made.commit),
        if (welcome != null) 'welcome': base64Encode(welcome),
      });
    });
  }

  /// Whether the list can be used. Someone who refuses it must not commit, and will
  /// refuse a commit that uses it.
  bool _take(CallGroup group, List<Uint8List> proposals) {
    try {
      group.setProposals(epoch: group.epoch(), proposals: proposals);
      return true;
    } on CallKeyError {
      return false;
    }
  }

  void _commit(CallGroup group, Map<String, Object?> message) {
    final epoch = message.number('epoch');
    final commit = message.bytes('commit');
    if (epoch == group.epoch() && message['proposals'] != null) {
      _take(group, message.list('proposals'));
    }
    final CommitResult result;
    final own = group.epoch();
    try {
      result = group.receiveCommit(epoch: epoch, commit: commit);
    } on CallKeyError catch (error) {
      return _giveUp(error, epoch, 'commit');
    }
    switch (result) {
      case CommitResult.alreadyUsed:
        break;
      case CommitResult.outOfStep:
        _outOfStep(own);
      case CommitResult.removed:
        _stop(KeyPhase.ended);
      case CommitResult.newEpoch:
        _timer?.cancel();
        _enter(group);
        _tellGroup('call_ready', {'epoch': group.epoch()});
        unawaited(_letGo());
    }
  }

  void _giveUp(CallKeyError error, int epoch, String what) {
    switch (error) {
      case CallKeyError.brokenRule:
        _stop(KeyPhase.notPrivate);
        _tell('call_leave');
      case CallKeyError.missingProposal:
        _outOfStep(epoch);
      case CallKeyError.unusable:
        final id = _groupId;
        _stop(KeyPhase.joining);
        _tell('call_rejected', {'group_id': id, 'epoch': epoch, 'what': what});
    }
  }

  void _outOfStep(int epoch) {
    final id = _groupId;
    _stop(KeyPhase.joining);
    _tell('call_out_of_step', {'group_id': id, 'epoch': epoch});
  }

  void _refused(Object? about, Object? code) {
    if (code == 'not_in_call') {
      // Resuming comes first, and joining again when that is refused too.
      return about == 'call_resume' ? join() : reconnected();
    }
    switch (about) {
      case 'call_join' when code == 'slow_down':
        _joinLater();
      case 'call_join':
        _refuse(code);
      case 'call_resume':
        _resumeRefused(code);
      case 'call_rejected' || 'call_out_of_step'
          when _phase == KeyPhase.joining && _groupId == null:
        // The server still counts us in, so nothing more would come.
        code == 'forbidden' ? _refuse(code) : _joinLater();
    }
  }

  void _resumeRefused(Object? code) {
    final group = _group;
    if (group == null) return;
    switch (code) {
      case 'slow_down' || 'unavailable':
        _resumeAgain?.cancel();
        _resumeAgain = Timer(_tryAgainAfter, () => _resume(group));
      case 'forbidden':
        _refuse(code);
      default:
        join();
    }
  }

  void _refuse(Object? code) {
    reason = _word(code);
    _stop(KeyPhase.ended);
  }

  void _joinLater() {
    _timer?.cancel();
    _timer = Timer(_tryAgainAfter, join);
  }

  /// Uses the group's current epoch.
  void _enter(CallGroup group) {
    _group = group;
    members = group.members();
    code = group.callCode();
    _keys.load(group.epoch(), {
      for (final CallMember(:identity) in members)
        identity: group.mediaKey(sender: identity),
      for (final CallMember(:identity) in members)
        soundKeyOf(identity): group.soundKey(sender: identity),
      for (final CallMember(:identity) in members)
        cameraKeyOf(identity): group.cameraKey(sender: identity),
    });
    _phase = KeyPhase.ready;
    reason = null;
    _onChanged();
  }

  /// Forgets the group and all its keys. Until the server names another group, messages
  /// about this one are ignored.
  void _stop(KeyPhase next) {
    _timer?.cancel();
    _resumed();
    _phase = next;
    // Without keys nothing is sent anyway.
    _isHeld = false;
    members = const [];
    code = const [];
    _onChanged();
    unawaited(_keys.clear());
    _group?.stop();
    _group = null;
    _groupId = null;
    _serverKey = null;
  }

  static String? _word(Object? value) => value is String ? value : null;

  void _tell(String type, [Map<String, Object?> more = const {}]) =>
      _send({'type': type, 'channel_id': channelId, ...more});

  void _tellGroup(String type, Map<String, Object?> more) =>
      _tell(type, {'group_id': _groupId, ...more});
}
