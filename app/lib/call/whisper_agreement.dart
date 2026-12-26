import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'key_messages.dart';
import 'keys/api.dart';
import 'keys/whispers.dart';
import 'media_keys.dart';
import 'whispers.dart';

/// What the app knows about a device key from before this call.
enum DeviceTrust {
  /// The person verified this key for this user id.
  verified,

  /// A key that the person verified for someone else. Nobody can confirm it.
  wrongPerson,
  notVerified,
}

/// What whispers need from the call that they are part of.
abstract interface class WhisperHost {
  /// The voice channel that we are in.
  String get channelId;

  /// The key of the Null9 server, or null while we are not in the group of the call or
  /// not connected to that server.
  List<int>? get serverKey;

  /// The device key that someone has in the group of our call, as text. Null for those who
  /// are not in it.
  String? keyInCall(String identity);
  DeviceTrust trustOf(String userId, String deviceKey);

  /// Whether this device plays whispers from someone.
  bool accepts(String userId);

  /// Our own device, without anything from other groups.
  CallDevice newDevice();
  void send(Map<String, Object?> message);
}

/// Whom the person let listen, or left out, by device and its key. It lasts as long as
/// they are signed in, so that each device key is asked about once.
class WhisperAnswers {
  final _answers = <(String, String), bool>{};
}

/// The keys of one whisper group, and the place where the media library has them.
abstract class Whisper {
  Whisper._(this.groupId, this.channelId);

  final String groupId;

  /// Where the listeners are.
  final String channelId;

  /// The name of its key in the media library, and of its track. Never the same as that of
  /// a person's normal voice.
  String get keyName => nameOf(groupId);

  static String nameOf(String groupId) => '$_prefix$groupId';

  /// Whether a track with this name should be a whisper. No person is ever named like it.
  static bool isName(String name) => name.startsWith(_prefix);
  static const _prefix = 'whisper:';

  /// The epoch of the newest key. Null without any.
  int? get epoch => _epoch;
  int? _epoch;

  /// Six groups of five digits, for comparing.
  List<int> code = const [];

  /// Gone for good. Nothing may be sent or played any more.
  bool get isOver => _isOver;
  bool _isOver = false;

  MediaKeys? _keys;

  /// From now on, [keys] gets every key of this whisper.
  void giveKeysTo(MediaKeys keys) {
    unawaited(_keys?.clear());
    _keys = keys;
    _give();
  }

  /// The place for the keys has gone, for example with its connection.
  void takeKeysBack() {
    unawaited(_keys?.clear());
    _keys = null;
  }

  Uint8List _mediaKey();

  void _give() {
    final keys = _keys;
    final epoch = _epoch;
    if (keys == null || epoch == null) return;
    keys
      ..load(epoch, {keyName: _mediaKey()})
      // Only the speaker sends, so there is nobody to wait for.
      ..everyoneHas(epoch);
  }

  void _stop() {
    _isOver = true;
    _epoch = null;
    takeKeysBack();
  }
}

/// A whisper that this device sends.
class SentWhisper extends Whisper {
  SentWhisper._(super.groupId, super.channelId, this._group) : super._();

  final SpeakerGroup _group;

  /// Everyone who hears it, from the group itself and not from the server.
  List<WhisperDevice> listeners = const [];
  final _offers = <String, _Offer>{};

  bool _isStarted = false;

  /// The server removes someone, or may do so without our knowing.
  bool _isWaiting = false;

  /// We are back after a lost connection, and don't have the list yet.
  bool _isResuming = false;
  Timer? _removeWithin;

  /// Whether everyone in the group may hear what is said now, and someone does.
  bool get mayBeHeard =>
      _isStarted &&
      !_isOver &&
      !_isWaiting &&
      !_isResuming &&
      _removeWithin == null &&
      listeners.isNotEmpty;

  /// Someone is being removed. Nobody hears anything until that is done.
  bool get isPaused => _isWaiting || _isResuming || _removeWithin != null;

  @override
  Uint8List _mediaKey() => _group.mediaKey();

  @override
  void _stop() {
    super._stop();
    _removeWithin?.cancel();
    _removeWithin = null;
    listeners = const [];
    _offers.clear();
    _group.stop();
  }
}

class _Offer {
  _Offer(this.device, this.reference, this.verdict);

  final WhisperDevice device;
  final Uint8List reference;
  _Verdict verdict;
  bool isLetIn = false;
}

enum _Verdict { letIn, ask, leaveOut, wrongDevice, wait }

/// One target, and the group that serves it now.
class WhisperPlan {
  WhisperPlan._(this.target);

  WhisperTarget target;
  SentWhisper? _whisper;

  /// Null before it has started, and after it ended.
  SentWhisper? get whisper => _whisper;

  /// Why it does not start again by itself.
  WhisperProblem? get problem => _problem;
  WhisperProblem? _problem;

  bool _isSettled = false;
  Timer? _settles;
  Timer? _again;

  /// Runs for a while after it started again by itself.
  Timer? _startedAgain;

  /// Devices that may listen once the person says so.
  List<WhisperDevice> get asking => _with(_Verdict.ask);

  /// Devices that claim to be someone in our call, but are not. They stay out.
  List<WhisperDevice> get impostors => _with(_Verdict.wrongDevice);

  List<WhisperDevice> _with(_Verdict verdict) => [
    for (final offer in _whisper?._offers.values ?? const <_Offer>[])
      if (offer.verdict == verdict) offer.device,
  ];

  /// Those chosen by name of whom no device is there. The server never says why.
  Set<String> get notAvailable {
    if (!_isSettled) return const {};
    final whisper = _whisper;
    final there = {
      for (final device in whisper?.listeners ?? const <WhisperDevice>[])
        device.userId,
      for (final offer in whisper?._offers.values ?? const <_Offer>[])
        offer.device.userId,
    };
    return (target.people ?? const {}).difference(there);
  }

  void _stop() {
    _settles?.cancel();
    _again?.cancel();
    _whisper?._stop();
    _whisper = null;
  }
}

/// A whisper from someone else that this device listens to.
class HeardWhisper extends Whisper {
  HeardWhisper._(super.groupId, super.channelId, this.speaker, this._device)
    : super._();

  /// The device that whispers. Until [isJoined], only the server says so.
  final String speaker;
  final CallDevice _device;
  ListenerGroup? _group;
  Timer? _resumeWithin;

  bool get isJoined => _group != null;

  /// Whether the speaker's key is known from our call or was verified before.
  bool get isSpeakerKnown => _isSpeakerKnown;
  bool _isSpeakerKnown = false;

  /// Who else in this channel hears it.
  List<WhisperDevice> others = const [];

  @override
  Uint8List _mediaKey() => _group!.mediaKey();

  @override
  void _stop() {
    super._stop();
    _resumeWithin?.cancel();
    others = const [];
    _group?.stop();
    _group = null;
    _device.dispose();
  }
}

/// Agrees the keys of whispers, both those that we send and those that we hear, through
/// the Null9 server.
///
/// This follows "Whispers" in `docs/call-key-messages.md`.
class WhisperAgreement {
  WhisperAgreement({
    required this.me,
    required this._host,
    required this._answers,
    required this._onChanged,
    this._create = SpeakerGroup.create,
    this._join = ListenerGroup.join,
  });

  static const _tryAgainAfter = Duration(seconds: 5);

  /// When someone who is not there counts as not available.
  static const _settleAfter = Duration(seconds: 3);

  /// How long the server has to remove someone whom the person dropped.
  static const _removeWithin = Duration(seconds: 10);
  static const _resumeWithin = Duration(seconds: 30);

  /// A whisper that ends starts again by itself once in this time.
  static const _startAgainOnceIn = Duration(minutes: 1);
  static const _mostHeard = 50;

  /// Our own identity.
  final String me;
  final WhisperHost _host;
  final WhisperAnswers _answers;

  /// Runs after every change, and before the server hears of it. When a whisper may not be
  /// heard any more, sending and playing it must stop before this returns.
  final void Function() _onChanged;

  final SpeakerGroup Function({
    required CallDevice device,
    required String groupId,
    required List<int> serverKey,
    required String channelId,
  })
  _create;
  final ListenerGroup Function({
    required CallDevice device,
    required String groupId,
    required List<int> serverKey,
    required String channelId,
    required String speaker,
    required int epoch,
    required List<int> confirmationTag,
    required List<int> welcome,
  })
  _join;

  final _plans = <WhisperPlan>[];
  final _heard = <String, HeardWhisper>{};
  bool _isClosed = false;

  /// What the person set up, in that order.
  List<WhisperPlan> get plans => List.unmodifiable(_plans);

  /// Whispers that we have the keys of.
  Iterable<HeardWhisper> get heard =>
      _heard.values.where((whisper) => whisper.isJoined);

  /// Whether what is said now may go out as this whisper.
  bool mayWhisper(SentWhisper whisper) =>
      whisper.mayBeHeard && _host.serverKey != null;

  /// Whether a group of a call may not have this id.
  bool isTaken(String groupId) =>
      _heard.containsKey(groupId) || _planOf(groupId) != null;

  // What the person does

  /// Sets everyone whom the person can whisper to. Groups that stay keep their keys.
  void setTargets(List<WhisperTarget> targets) {
    final old = [..._plans];
    _plans.clear();
    for (final target in targets) {
      final plan = old
          .where(
            (plan) =>
                plan.target.keyId == target.keyId &&
                plan.target.channelId == target.channelId,
          )
          .firstOrNull;
      if (plan == null) {
        final added = WhisperPlan._(target);
        _plans.add(added);
        _start(added);
        continue;
      }
      old.remove(plan);
      _plans.add(plan);
      if (!plan.target.reachesTheSameAs(target)) _choose(plan, target);
    }
    for (final plan in old) {
      plan._startedAgain?.cancel();
      _leave(plan);
    }
    _onChanged();
  }

  void _choose(WhisperPlan plan, WhisperTarget target) {
    plan.target = target;
    final whisper = plan._whisper;
    if (whisper == null) {
      plan._problem = null;
      return _start(plan);
    }
    for (final MapEntry(key: identity, value: offer)
        in whisper._offers.entries.toList()) {
      if (target.includes(offer.device.userId)) continue;
      whisper._offers.remove(identity);
      whisper._group.withdraw(device: identity);
    }
    _checkListeners(plan, whisper);
    _settle(plan);
    _onChanged();
    _tell(whisper, 'whisper_choose', {'to': target.to});
  }

  /// Starts whispers that ended, because the person pressed their key.
  void pressed(String keyId) {
    for (final plan in _plans.where((plan) => plan.target.keyId == keyId)) {
      if (plan._whisper == null) _start(plan);
    }
    _onChanged();
  }

  /// The person decided whether a device may listen. This holds for its key, not its name.
  void answer(WhisperDevice device, {required bool mayListen}) {
    _answers._answers[(device.identity, device.deviceKey)] = mayListen;
    _judgeAgain();
  }

  /// Asks about everyone again whom the person left out before.
  void askAgain() {
    _answers._answers.removeWhere((_, mayListen) => !mayListen);
    _judgeAgain();
  }

  /// Leaves every whisper. This can't be used afterwards.
  void close() {
    _isClosed = true;
    final sent = [for (final plan in _plans) ?plan._whisper];
    for (final plan in _plans) {
      plan._startedAgain?.cancel();
      plan._stop();
    }
    final heard = _heard.values.toList();
    _heard.clear();
    for (final whisper in heard) {
      whisper._stop();
    }
    _onChanged();
    for (final whisper in [...sent, ...heard]) {
      _tell(whisper, 'whisper_leave');
    }
  }

  // What happens to the call

  /// Someone's keys in the call have changed, or we joined its group or left it.
  void callChanged() {
    if (_isClosed) return;
    if (_host.serverKey != null) {
      for (final plan in [..._plans]) {
        final whisper = plan._whisper;
        if (whisper == null) {
          if (plan._problem == null && plan._again == null) _start(plan);
        } else if (whisper.listeners.any(_isImpostor)) {
          _end(plan, WhisperProblem.wrongDevice);
        }
      }
      for (final whisper in heard.toList()) {
        if (!_isTrusted(whisper)) _refuse(whisper);
      }
    }
    // Whoever is blocked now stops being heard at once.
    for (final whisper in _heard.values.toList()) {
      if (!_host.accepts(whisper.speaker.split(':').first)) _refuse(whisper);
    }
    _judgeAgain();
  }

  /// There is a new connection to the server. Call this once the call has said so there.
  void reconnected() {
    // Before anything below makes the app look at them again.
    for (final plan in _plans) {
      if (plan._whisper case final whisper? when whisper._isStarted) {
        whisper._isResuming = true;
      }
    }
    for (final whisper in _heard.values.toList()) {
      final group = whisper._group;
      if (group == null) {
        // The server has forgotten the invite.
        _forget(whisper);
        continue;
      }
      whisper._resumeWithin?.cancel();
      whisper._resumeWithin = Timer(_resumeWithin, () => _forget(whisper));
      _resume(whisper, group.epoch(), group.confirmationTag());
    }
    for (final plan in _plans) {
      final whisper = plan._whisper;
      if (whisper == null) continue;
      if (!whisper._isStarted) {
        plan._whisper = null;
        whisper._stop();
        _start(plan);
        continue;
      }
      final group = whisper._group;
      _resume(whisper, group.epoch(), group.confirmationTag());
    }
    _onChanged();
  }

  void _resume(Whisper whisper, int epoch, Uint8List tag) => _tell(
    whisper,
    'whisper_resume',
    {'epoch': epoch, 'confirmation_tag': base64Encode(tag)},
  );

  /// Takes any message from the server, and ignores those that are not about whispers.
  void receive(Map<String, Object?> message) {
    final id = message['group_id'];
    if (id is! String || _isClosed) return;
    final plan = _planOf(id);
    final heard = _heard[id];
    try {
      if (message['type'] == 'whisper_invite') {
        _invited(id, message);
      } else if (plan != null) {
        _receiveOwn(plan, plan._whisper!, message);
      } else if (heard != null) {
        _receiveHeard(heard, message);
      }
    } on Unreadable {
      // A newer server may have changed it. If it mattered, the next commit shows it.
    } on CallKeyError {
      // The library itself failed.
      if (plan != null) _endAndStartAgain(plan);
      if (heard != null) _outOfStep(heard, 0);
    }
  }

  // Whispers that we send

  void _start(WhisperPlan plan, {bool again = false}) {
    plan._again?.cancel();
    plan._again = null;
    final serverKey = _host.serverKey;
    // Entering the call starts it.
    if (serverKey == null || _isClosed) return;
    plan._problem = null;
    final id = _newId();
    final device = _host.newDevice();
    final SpeakerGroup group;
    try {
      group = _create(
        device: device,
        groupId: id,
        serverKey: serverKey,
        channelId: plan.target.channelId,
      );
    } on CallKeyError {
      plan._problem = WhisperProblem.failed;
      return;
    } finally {
      // The group has its own hold on it.
      device.dispose();
    }
    final whisper = plan._whisper = SentWhisper._(
      id,
      plan.target.channelId,
      group,
    );
    _use(whisper);
    _tell(whisper, 'whisper_start', {
      'channel_id': plan.target.channelId,
      'to': plan.target.to,
      'group_info': base64Encode(group.takeGroupInfo()!),
      if (again) 'again': true,
    });
  }

  void _receiveOwn(
    WhisperPlan plan,
    SentWhisper whisper,
    Map<String, Object?> message,
  ) {
    final group = whisper._group;
    switch (message['type']) {
      case 'whisper_started':
        whisper._isStarted = true;
        _settle(plan);
      case 'whisper_offer':
        _offered(plan, whisper, message);
      case 'whisper_offer_ended':
        final device = message.text('device');
        whisper._offers.remove(device);
        group.withdraw(device: device);
        _settle(plan);
        _onChanged();
      case 'whisper_proposals':
        _proposals(plan, whisper, message);
      case 'whisper_commit':
        _ownCommit(plan, whisper, message);
      case 'whisper_ended':
        _ended(plan, whisper, message['reason']);
      case 'whisper_refused':
        _refused(plan, whisper, message['about'], message['code']);
    }
  }

  void _offered(
    WhisperPlan plan,
    SentWhisper whisper,
    Map<String, Object?> message,
  ) {
    final identity = message.text('device');
    if (!plan.target.includes(identity.split(':').first)) return;
    final WhisperOffer offer;
    try {
      offer = whisper._group.offer(
        device: identity,
        keyPackage: message.bytes('key_package'),
      );
    } on CallKeyError {
      return; // Under another name, or broken. It stays out.
    }
    final key = base64Encode(offer.deviceKey);
    // The server repeats an offer after a lost connection, and then has to hear the answer
    // again. Letting one key package in says nothing about another.
    whisper._offers[identity] = _Offer(
      _describe(identity, key),
      offer.reference,
      _Verdict.wait,
    );
    _judge(plan, whisper);
    _onChanged();
  }

  void _judgeAgain() {
    for (final plan in [..._plans]) {
      final whisper = plan._whisper;
      if (whisper == null) continue;
      _judge(plan, whisper);
      if (!whisper.isOver) _checkListeners(plan, whisper);
    }
    _onChanged();
  }

  /// Lets in every device on offer that passes, once.
  void _judge(WhisperPlan plan, SentWhisper whisper) {
    final packages = <String>[];
    for (final MapEntry(key: identity, value: offer)
        in whisper._offers.entries.toList()) {
      final device = _describe(identity, offer.device.deviceKey);
      final verdict = _verdict(whisper, device);
      if (offer.isLetIn) {
        if (verdict == _Verdict.letIn || verdict == _Verdict.wait) continue;
        // The server can't be told that, and would go on proposing it.
        return _startAnew(plan);
      }
      offer.verdict = verdict;
      if (verdict != _Verdict.letIn) continue;
      whisper._group.letIn(reference: offer.reference);
      offer.isLetIn = true;
      packages.add(base64Encode(offer.reference));
    }
    if (packages.isEmpty) return;
    _tell(whisper, 'whisper_let_in', {'packages': packages});
  }

  /// See "Which devices may be added" in `docs/whisper-keys.md`.
  _Verdict _verdict(SentWhisper whisper, WhisperDevice device) {
    if (_host.serverKey == null) return _Verdict.wait;
    if (_isImpostor(device)) return _Verdict.wrongDevice;
    if (_host.keyInCall(device.identity) != null) return _Verdict.letIn;
    // Everyone who can hear us in our own channel is in our call. Someone who has just
    // joined may be in its group in a moment.
    if (whisper.channelId == _host.channelId) return _Verdict.wait;
    if (_host.trustOf(device.userId, device.deviceKey) ==
        DeviceTrust.verified) {
      return _Verdict.letIn;
    }
    return switch (_answers._answers[(device.identity, device.deviceKey)]) {
      true => _Verdict.letIn,
      false => _Verdict.leaveOut,
      null => _Verdict.ask,
    };
  }

  bool _isImpostor(WhisperDevice device) {
    final inCall = _host.keyInCall(device.identity);
    return inCall != null && inCall != device.deviceKey ||
        _host.trustOf(device.userId, device.deviceKey) ==
            DeviceTrust.wrongPerson;
  }

  WhisperDevice _describe(String identity, String deviceKey) => WhisperDevice(
    identity,
    deviceKey,
    isKnown:
        _host.keyInCall(identity) == deviceKey ||
        _host.trustOf(identity.split(':').first, deviceKey) ==
            DeviceTrust.verified,
  );

  void _proposals(
    WhisperPlan plan,
    SentWhisper whisper,
    Map<String, Object?> message,
  ) {
    final group = whisper._group;
    final epoch = message.number('epoch');
    if (epoch != group.epoch()) return;
    final isTaken = _take(plan, whisper, message.list('proposals'));
    if (whisper.isOver) return;
    whisper._isResuming = false;
    whisper._isWaiting = !isTaken || group.isRemoving();
    _onChanged();
    if (!isTaken || message['commit_now'] != true) return;
    final made = group.commit();
    final welcome = made.welcome;
    _tell(whisper, 'whisper_commit', {
      'epoch': epoch,
      'commit': base64Encode(made.commit),
      if (welcome != null) 'welcome': base64Encode(welcome),
    });
  }

  /// Whether the list can be used.
  bool _take(WhisperPlan plan, SentWhisper whisper, List<Uint8List> proposals) {
    try {
      final group = whisper._group;
      group.setProposals(epoch: group.epoch(), proposals: proposals);
      return true;
    } on CallKeyError catch (error) {
      // An honest server never lists someone whom this app did not let in.
      if (error == CallKeyError.brokenRule) {
        _end(plan, WhisperProblem.notPrivate);
      }
      // Otherwise the person has just taken someone back, and a new list follows.
      return false;
    }
  }

  void _ownCommit(
    WhisperPlan plan,
    SentWhisper whisper,
    Map<String, Object?> message,
  ) {
    final group = whisper._group;
    final epoch = message.number('epoch');
    if (group.receiveCommit(epoch: epoch, commit: message.bytes('commit')) !=
        CommitResult.newEpoch) {
      if (epoch >= (whisper.epoch ?? 0)) _endAndStartAgain(plan);
      return;
    }
    whisper._isWaiting = false;
    _use(whisper);
    whisper._offers.removeWhere(
      (identity, offer) =>
          offer.isLetIn &&
          whisper.listeners.any(
            (one) =>
                one.identity == identity &&
                one.deviceKey == offer.device.deviceKey,
          ),
    );
    _checkListeners(plan, whisper);
    _settle(plan);
    _onChanged();
  }

  /// Uses the group's current epoch.
  void _use(SentWhisper whisper) {
    final group = whisper._group;
    whisper
      .._epoch = group.epoch()
      ..code = group.code()
      ..listeners = [
        for (final member in group.members().skip(1))
          _describe(member.identity, base64Encode(member.deviceKey)),
      ]
      .._give();
  }

  /// Sends nothing while someone listens who no longer should.
  void _checkListeners(WhisperPlan plan, SentWhisper whisper) {
    whisper.listeners = [
      for (final one in whisper.listeners)
        _describe(one.identity, one.deviceKey),
    ];
    bool isLeftOut(WhisperDevice one) =>
        !one.isKnown &&
        _answers._answers[(one.identity, one.deviceKey)] == false;
    // The server does not know of that, so it would not remove them.
    if (whisper.listeners.any(isLeftOut)) return _startAnew(plan);
    final isExtra = whisper.listeners.any(
      (one) => !plan.target.includes(one.userId),
    );
    if (!isExtra) {
      whisper._removeWithin?.cancel();
      whisper._removeWithin = null;
    } else {
      whisper._removeWithin ??= Timer(_removeWithin, () {
        _endAndStartAgain(plan);
      });
    }
  }

  void _ended(WhisperPlan plan, SentWhisper whisper, Object? reason) {
    switch (reason) {
      case 'over' || 'rejected' || 'timed_out':
        plan._whisper = null;
        whisper._stop();
        _startAgain(plan);
      case 'not_in_call':
        plan._whisper = null;
        whisper._stop();
        _startSoon(plan);
      default:
        plan._whisper = null;
        whisper._stop();
        plan._problem = WhisperProblem.notAllowed;
    }
    _onChanged();
  }

  void _refused(
    WhisperPlan plan,
    SentWhisper whisper,
    Object? about,
    Object? code,
  ) {
    if (code == 'not_in_call') {
      // The connection does not speak for our call yet.
      plan._whisper = null;
      whisper._stop();
      _startSoon(plan);
      return _onChanged();
    }
    switch (about) {
      case 'whisper_start':
        plan._whisper = null;
        whisper._stop();
        switch (code) {
          case 'forbidden':
            plan._problem = WhisperProblem.notAllowed;
          case 'full':
            plan._problem = WhisperProblem.tooMany;
          case 'slow_down' || 'unavailable':
            _startSoon(plan);
          default:
            plan._problem = WhisperProblem.failed;
        }
        _onChanged();
      case 'whisper_choose' || 'whisper_let_in' || 'whisper_resume'
          when code != 'stale':
        // Nothing would come of it any more. The new group tells the server everything.
        _endAndStartAgain(plan);
    }
  }

  void _endAndStartAgain(WhisperPlan plan) {
    _leave(plan);
    _startAgain(plan);
    _onChanged();
  }

  void _startAgain(WhisperPlan plan) {
    if (plan._startedAgain?.isActive ?? false) {
      plan._problem = WhisperProblem.keepsEnding;
      return;
    }
    plan._startedAgain = Timer(_startAgainOnceIn, () {});
    _start(plan, again: true);
  }

  void _startSoon(WhisperPlan plan) {
    plan._again?.cancel();
    plan._again = Timer(_tryAgainAfter, () {
      _start(plan, again: true);
      _onChanged();
    });
  }

  /// Makes a new group because of what the person did.
  void _startAnew(WhisperPlan plan) {
    _leave(plan);
    _start(plan);
    _onChanged();
  }

  void _end(WhisperPlan plan, WhisperProblem problem) {
    _leave(plan);
    plan._problem = problem;
    _onChanged();
  }

  /// Something that this app needs for a whisper failed.
  void fail(SentWhisper whisper) {
    final plan = _planOf(whisper.groupId);
    if (plan != null) _end(plan, WhisperProblem.failed);
  }

  void _leave(WhisperPlan plan) {
    final whisper = plan._whisper;
    plan._stop();
    if (whisper == null) return;
    // Before the server hears of it.
    _onChanged();
    _tell(whisper, 'whisper_leave');
  }

  void _settle(WhisperPlan plan) {
    plan._isSettled = false;
    plan._settles?.cancel();
    plan._settles = Timer(_settleAfter, () {
      plan._isSettled = true;
      _onChanged();
    });
  }

  WhisperPlan? _planOf(String groupId) =>
      _plans.where((plan) => plan._whisper?.groupId == groupId).firstOrNull;

  // Whispers that we hear

  void _invited(String id, Map<String, Object?> message) {
    // Another group with the same id would take over the keys of this one.
    if (isTaken(id)) return;
    final speaker = message.text('speaker');
    final channelId = message.text('channel_id');
    final serverKey = _host.serverKey;
    final isWanted =
        serverKey != null &&
        base64Encode(serverKey) == message['server_key'] &&
        channelId == _host.channelId &&
        speaker != me &&
        _heard.length < _mostHeard &&
        _host.accepts(speaker.split(':').first);
    if (!isWanted) {
      return _host.send({'type': 'whisper_leave', 'group_id': id});
    }
    final whisper = _heard[id] = HeardWhisper._(
      id,
      channelId,
      speaker,
      _host.newDevice(),
    );
    _tell(whisper, 'whisper_accept', {
      'key_package': base64Encode(whisper._device.keyPackage()),
    });
  }

  void _receiveHeard(HeardWhisper whisper, Map<String, Object?> message) {
    switch (message['type']) {
      case 'whisper_welcome':
        _welcomed(whisper, message);
      case 'whisper_commit':
        _heardCommit(whisper, message);
      case 'whisper_resumed':
        whisper._resumeWithin?.cancel();
      case 'whisper_ended':
        _forget(whisper);
      case 'whisper_refused' when message['about'] != 'whisper_leave':
        _forget(whisper);
    }
  }

  void _welcomed(HeardWhisper whisper, Map<String, Object?> message) {
    final serverKey = _host.serverKey;
    if (whisper.isJoined) return;
    if (serverKey == null) return _refuse(whisper);
    final epoch = message.number('epoch');
    try {
      whisper._group = _join(
        device: whisper._device,
        groupId: whisper.groupId,
        serverKey: serverKey,
        channelId: whisper.channelId,
        speaker: whisper.speaker,
        epoch: epoch,
        confirmationTag: message.bytes('confirmation_tag'),
        welcome: message.bytes('welcome'),
      );
    } on CallKeyError catch (error) {
      return error == CallKeyError.brokenRule
          ? _refuse(whisper)
          : _reject(whisper, epoch, 'welcome');
    }
    if (!_isTrusted(whisper)) return _refuse(whisper);
    _hear(whisper);
  }

  void _heardCommit(HeardWhisper whisper, Map<String, Object?> message) {
    final group = whisper._group;
    if (group == null) return;
    final own = group.epoch();
    final epoch = message.number('epoch');
    final commit = message.bytes('commit');
    if (epoch == own) {
      try {
        group.setProposals(epoch: epoch, proposals: message.list('proposals'));
      } on CallKeyError {
        // It then refuses the commit too.
      }
    }
    final CommitResult result;
    try {
      result = group.receiveCommit(epoch: epoch, commit: commit);
    } on CallKeyError catch (error) {
      return switch (error) {
        CallKeyError.brokenRule => _refuse(whisper),
        CallKeyError.missingProposal => _outOfStep(whisper, epoch),
        CallKeyError.unusable => _reject(whisper, epoch, 'commit'),
      };
    }
    switch (result) {
      case CommitResult.alreadyUsed:
        break;
      case CommitResult.outOfStep:
        _outOfStep(whisper, own);
      case CommitResult.removed:
        _forget(whisper);
      case CommitResult.newEpoch:
        if (!_isTrusted(whisper)) return _refuse(whisper);
        _hear(whisper);
    }
  }

  void _hear(HeardWhisper whisper) {
    final group = whisper._group!;
    whisper
      .._epoch = group.epoch()
      ..code = group.code()
      .._give();
    _onChanged();
  }

  /// Checks the devices in a whisper that we hear against our call.
  bool _isTrusted(HeardWhisper whisper) {
    final [speaker, ...others] = [
      for (final member in whisper._group!.members())
        _describe(member.identity, base64Encode(member.deviceKey)),
    ];
    whisper._isSpeakerKnown = speaker.isKnown;
    whisper.others = [
      for (final one in others)
        if (one.identity != me) one,
    ];
    // Our own entry is there too, and the library has checked it.
    return ![speaker, ...whisper.others].any(_isImpostor);
  }

  void _refuse(HeardWhisper whisper) {
    _forget(whisper);
    _tell(whisper, 'whisper_leave');
  }

  void _reject(HeardWhisper whisper, int epoch, String what) {
    _forget(whisper);
    _tell(whisper, 'whisper_rejected', {'epoch': epoch, 'what': what});
  }

  void _outOfStep(HeardWhisper whisper, int epoch) {
    _forget(whisper);
    _tell(whisper, 'whisper_out_of_step', {'epoch': epoch});
  }

  void _forget(HeardWhisper whisper) {
    if (_heard[whisper.groupId] == whisper) _heard.remove(whisper.groupId);
    if (whisper.isOver) return;
    whisper._stop();
    _onChanged();
  }

  void _tell(
    Whisper whisper,
    String type, [
    Map<String, Object?> more = const {},
  ]) => _host.send({'type': type, 'group_id': whisper.groupId, ...more});

  /// A random UUID, version 4.
  static String _newId() {
    final random = Random.secure();
    final bytes = [for (var i = 0; i < 16; i++) random.nextInt(256)];
    bytes[6] = bytes[6] & 0x0f | 0x40;
    bytes[8] = bytes[8] & 0x3f | 0x80;
    final text = [
      for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0'),
    ].join();
    return [
      text.substring(0, 8),
      text.substring(8, 12),
      text.substring(12, 16),
      text.substring(16, 20),
      text.substring(20),
    ].join('-');
  }
}
