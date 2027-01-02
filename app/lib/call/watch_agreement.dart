import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';

import 'key_messages.dart';
import 'keys/api.dart';
import 'keys/terminals.dart';
import 'keys/whispers.dart';
import 'media_keys.dart';
import 'picture_sizes.dart';
import 'pointing.dart';
import 'share_support.dart';

/// What the app can say about a device that shares or watches.
enum WatchTrust {
  /// It has the same key as in our call, or the person verified it.
  known,

  /// Nobody compared a code with it.
  notCompared,

  /// It would get one of the warnings in "What the app shows" in `docs/call-keys.md`.
  warned,

  /// It claims to be a device in our call, and is not.
  impostor,

  /// Only for a terminal, which nobody outside the call may see or show.
  notInCall,
}

/// What watching needs from the rest of the app.
abstract interface class WatchHost {
  /// The name of our own device.
  String? get identity;

  /// The key of this Null9 server, while we are in the group of a call there. Null
  /// without a call, or while we have no keys for it.
  List<int>? get serverKey;

  /// The device key that someone has in the group of our call, as text. Null for those who
  /// are not in it.
  String? keyInCall(String identity);

  /// What was known about a key before. Never [WatchTrust.impostor].
  WatchTrust trustOf(String userId, String deviceKey);

  /// The group of each share of someone in a channel, as the server says.
  Iterable<String> sharesOf(String channelId, String userId);

  /// Our own device, without anything from other groups.
  CallDevice newDevice();

  /// The newer formats that this device can play now.
  Set<ShareFormat> get playableFormats;

  /// It turned out that this device can't play [format].
  void cannotPlay(ShareFormat format);
  void send(Map<String, Object?> message);
}

/// A device in a watch group, or one that asks to get in.
@immutable
class WatchDevice {
  const WatchDevice(this.identity, this.deviceKey, this.trust);

  final String identity;

  /// Its public key, as text.
  final String deviceKey;
  final WatchTrust trust;

  String get userId => _userOf(identity);
}

String _userOf(String identity) => identity.split(':').first;

/// What a share sends. Each has a key of its own, because they go out at the same time.
enum WatchTrack {
  picture('watch:'),
  sound('watch-sound:'),

  /// What the sharer says, for those who don't hear them in a call.
  voice('watch-voice:');

  const WatchTrack(this.prefix);

  /// How the names of its tracks begin.
  final String prefix;
}

/// One watch group, and the places where the media library has its keys. After a problem,
/// a share goes on with another one.
class WatchGroup {
  WatchGroup._(this.groupId, this._makeKey);

  final String groupId;
  final Map<WatchTrack, Uint8List Function()> _makeKey;

  /// The name of a key in the media library, and of the track that uses it.
  String nameOf(WatchTrack track) => '${track.prefix}$groupId';

  /// The epoch of the newest key. Null without any.
  int? get epoch => _epoch;
  int? _epoch;
  final _keys = <WatchTrack, MediaKeys>{};
  bool _hasBoth = false;

  /// From now on, [keys] gets every key for [track] in this group, and nothing else does.
  /// [withSound] gives those of the picture the ones of the sound too, for a program that
  /// sends both.
  void giveKeysTo(MediaKeys? keys, WatchTrack track, {bool withSound = false}) {
    if (track == WatchTrack.picture) _hasBoth = withSound;
    unawaited(_keys.remove(track)?.clear());
    if (keys == null) return;
    _keys[track] = keys;
    _give(track);
  }

  void _use(int epoch) {
    _epoch = epoch;
    _keys.keys.forEach(_give);
  }

  void _give(WatchTrack track) {
    final epoch = _epoch;
    if (epoch == null) return;
    _keys[track]?.load(epoch, {
      for (final made in [
        track,
        if (_hasBoth && track == WatchTrack.picture) WatchTrack.sound,
      ])
        nameOf(made): _makeKey[made]!(),
    });
  }

  /// Everyone can use the keys of this epoch.
  void _everyoneHas(int epoch) {
    for (final keys in _keys.values) {
      keys.everyoneHas(epoch);
    }
  }

  /// Completes once a program that had a key has stopped sending. Null without one.
  Future<void>? _stop() {
    _epoch = null;
    for (final keys in _keys.values) {
      unawaited(keys.clear());
    }
    // Only a picture is ever sent by another program.
    final stopped = _keys[WatchTrack.picture]?.lendingStopped;
    _keys.clear();
    return stopped;
  }
}

/// Lets something happen again by itself three times a minute at most.
class _Tries {
  static const _most = 3;
  final _recent = <Timer>[];

  /// Runs once there is room again.
  void Function()? _waiting;

  bool get isLeft => _recent.length < _most;

  void use() {
    late final Timer timer;
    timer = Timer(const Duration(minutes: 1), () {
      _recent.remove(timer);
      final next = _waiting;
      _waiting = null;
      next?.call();
    });
    _recent.add(timer);
  }

  /// Runs [action] now, or when there is room for it.
  void run(void Function() action) {
    if (!isLeft) {
      _waiting = action;
      return;
    }
    use();
    action();
  }

  void stop() {
    _waiting = null;
    for (final timer in _recent) {
      timer.cancel();
    }
    _recent.clear();
  }
}

const _tryAgainAfter = Duration(seconds: 5);

/// The server lets go of a device that has not come back by then.
const _resumeWithin = Duration(seconds: 30);

/// The sharer says this often who may point, because a message can get lost.
const _sayPointerEvery = Duration(seconds: 5);

/// So a viewer who hears nothing for this long may not point any more.
const _pointerLasts = Duration(seconds: 15);

/// A stream that this device started. Its share needs no call.
typedef StreamPlace = ({
  /// The id of the message that its chat hangs from.
  String id,

  /// The public key of the Null9 server, which otherwise comes from the call. It says
  /// nothing about who anybody is.
  List<int> serverKey,
});

/// Why our own share ended.
enum OwnShareEnd {
  stopped,

  /// The stream was ended, perhaps on another device.
  over,
  notInCall,

  /// We may not share there any more.
  removed,

  /// The server tried something that an honest one never does.
  notPrivate,

  /// Only for a terminal: there was no answer to its start. An older server doesn't know
  /// terminals.
  noAnswer,
  failed,
}

/// The keys of the screen that this device shares, and who has them.
class SharedWatch {
  SharedWatch._(this._all, this.channelId, this.stream, String? streamId)
    : _streamId = stream?.id ?? streamId;

  /// How long the server has to remove someone whom the person took out.
  static const _removeWithin = Duration(seconds: 10);

  /// How long the server has to say that a terminal is started.
  static const _answerWithin = Duration(seconds: 10);

  final WatchAgreement _all;
  final String channelId;

  /// Null for a share that belongs to the call.
  final StreamPlace? stream;

  /// What the share is on the streams page. A share in the call has one too, unless the
  /// server knows none.
  String? get streamId => _streamId;
  String? _streamId;

  /// Null while there can be no group, for want of a call.
  List<int>? get _serverKey => stream?.serverKey ?? _all._host.serverKey;

  OwnShareEnd? get end => _end;
  OwnShareEnd? _end;

  /// Completes once [end] is known.
  Future<void> get ended => _ended.future;
  final _ended = Completer<void>();

  /// Null while there is none, for example without a call.
  WatchGroup? get group => _group;
  WatchGroup? _group;
  SpeakerGroup? _keys;

  /// Everyone who can see the share, from the group itself and not from the server.
  List<WatchDevice> get viewers => List.unmodifiable(_viewers);
  List<WatchDevice> _viewers = const [];

  final _offers = <String, _Offer>{};

  /// The newer formats that each device said it can play, when it asked last.
  final _formats = <String, Set<ShareFormat>>{};

  /// The newer formats that everyone can play who watches, or may in a moment. It rests on
  /// what the server passed on, so a wrong one costs someone the picture, and nothing else.
  Set<ShareFormat> get formats {
    final watching = {
      for (final one in _viewers) one.identity,
      for (final MapEntry(key: identity, value: offer) in _offers.entries)
        if (offer.isLetIn) identity,
    };
    return {
      for (final format in ShareFormat.newer)
        if (watching.every((one) => _formats[one]?.contains(format) ?? false))
          format,
    };
  }

  /// The devices whose app can point.
  final _canPoint = <String>{};

  /// The only viewer who may point at the picture now.
  WatchDevice? get pointer => _pointer;
  WatchDevice? _pointer;

  /// Who stopped watching while they might point. It doesn't come back by itself.
  WatchDevice? get lostPointer => _lostPointer;
  WatchDevice? _lostPointer;

  /// Where they point.
  final dot = DotOnShare();

  /// Nobody can point while the picture is covered.
  bool _pointingRests = false;

  /// Someone may have to hear that they can't point any more.
  bool _hasPointed = false;

  /// The group is about to change, and nobody can say anything in it until then.
  bool _isChanging = false;
  Timer? _saying;

  /// What the person said about a device and its key.
  final _answers = <(String, String), bool>{};
  final _takenOut = <String>{};

  /// Whether the server knows the group.
  bool get isStarted => _isStarted;
  bool _isStarted = false;

  /// We are back after a lost connection, and don't know yet who was removed.
  bool _isResuming = false;

  /// The epoch in which someone has to go at once.
  int? _urgent;

  /// The newest epoch that the server knows the picture uses.
  int? _told;
  final _tries = _Tries();

  /// Another program may still send with a key of the last group until then. The server may
  /// count on that when it hears of a new group.
  Future<void>? _stopping;

  /// Whether to start once that is over.
  bool _isDue = false;
  Timer? _removal;
  Timer? _again;
  Timer? _resume;
  Timer? _answer;

  /// Whether everyone in the group may see the picture now, and someone does.
  bool get maySend =>
      _isStarted &&
      !_isResuming &&
      _viewers.isNotEmpty &&
      !_viewers.any(_mustGo);

  /// Whether the server has to remove someone who is in the group.
  bool _mustGo(WatchDevice viewer) =>
      _takenOut.contains(viewer.userId) || viewer.trust == WatchTrust.notInCall;

  /// Seals a picture of a terminal for the viewers. Null if nobody may see it now, or if the
  /// group is about to change.
  Uint8List? sealPicture(Uint8List picture) =>
      _seal((keys) => keys.sealPicture(picture: picture));

  /// The same for the news that there is a pause.
  Uint8List? sealPause() => _seal((keys) => keys.sealPause());

  Uint8List? _seal(Uint8List Function(SpeakerGroup keys) seal) {
    if (!maySend) return null;
    try {
      return seal(_keys!);
    } on CallKeyError {
      return null;
    }
  }

  /// Devices with a warning, which wait for the person's answer.
  List<WatchDevice> get questions => [
    for (final MapEntry(key: identity, value: offer) in _offers.entries)
      if (_isQuestion(_all._describe(identity, offer.deviceKey)))
        _all._describe(identity, offer.deviceKey),
  ];

  bool _isQuestion(WatchDevice device) =>
      device.trust == WatchTrust.warned &&
      !_answers.containsKey((device.identity, device.deviceKey));

  /// Whether someone was taken out and can still open what was sent before.
  bool isTakingOut(String userId) =>
      _takenOut.contains(userId) && _viewers.any((one) => one.userId == userId);

  /// Twelve groups of five digits that only this device and a viewer can compare.
  List<int> personCode(String identity) =>
      _keys?.personCode(other: identity) ?? const [];

  /// The person decided about a device in [questions]. This holds for its key, not for its
  /// name, until the share ends.
  void answer(WatchDevice device, {required bool mayWatch}) {
    _answers[(device.identity, device.deviceKey)] = mayWatch;
    _judge();
    _all._onChanged();
  }

  /// Takes someone out of this share for good, with all their devices.
  void takeOut(String userId) {
    if (_end != null || !_takenOut.add(userId)) return;
    for (final identity in _offers.keys.toList()) {
      if (_userOf(identity) != userId) continue;
      _offers.remove(identity);
      _keys?.withdraw(device: identity);
    }
    if (_pointer?.userId == userId) letPoint(null);
    _checkViewers();
    // Sending stops before the server hears of it.
    _all._onChanged();
    _tell('watch_take_out', {'user_id': userId});
  }

  bool canPoint(String identity) => _canPoint.contains(identity);

  /// Lets this viewer point at the picture, and nobody else. Null for nobody at all.
  void letPoint(String? identity) {
    if (_end != null) return;
    _lostPointer = null;
    _pointer = _viewers
        .where(
          (one) =>
              one.identity == identity &&
              canPoint(one.identity) &&
              !_takenOut.contains(one.userId),
        )
        .firstOrNull;
    dot.clear();
    _sayPointer();
    _all._onChanged();
  }

  /// Nobody can point while the picture is covered. Whoever may goes on after that.
  void restPointing({required bool rests}) {
    if (rests == _pointingRests) return;
    _pointingRests = rests;
    dot.clear();
    if (_pointer != null) _sayPointer();
  }

  void _sayPointer() {
    _saying?.cancel();
    final keys = _keys;
    if (keys == null || !_isStarted) return;
    _hasPointed = true;
    final who = _pointer?.identity;
    Uint8List? message;
    try {
      message = keys.letPoint(who: who, rests: _pointingRests);
    } on CallKeyError {
      // The next commit brings it. Until then nobody may, neither here nor for the server.
    }
    _tell('watch_let_point', {
      'device': message == null || _pointingRests ? null : who,
      'message': message == null ? null : base64Encode(message),
    });
    if (who != null) _sayAgainLater();
  }

  void _sayAgainLater() => _saying = Timer(
    _sayPointerEvery,
    () => _isChanging ? _sayAgainLater() : _sayPointer(),
  );

  void _pointed(SpeakerGroup keys, Map<String, Object?> message) {
    final HeardPointing heard;
    try {
      heard = keys.hear(message: message.bytes('message'));
    } on CallKeyError {
      return; // It came too late.
    }
    if (_pointer == null || !heard.isDot) return;
    if (heard.spot case final spot?) {
      dot.show(spot.dot);
    } else {
      letPoint(null);
    }
  }

  /// The media library uses the key of [epoch] for the picture from now on.
  void pictureUses(int epoch) {
    if (epoch != _group?.epoch || epoch == _told) return;
    _told = epoch;
    _tell('watch_sending', {'epoch': epoch});
  }

  /// The person stops sharing.
  void stop() => _finish(OwnShareEnd.stopped, tell: true);

  void _start() {
    _again?.cancel();
    final serverKey = _serverKey;
    // Entering the call starts it.
    if (_end != null || _group != null || serverKey == null) return;
    if (_stopping != null) {
      _isDue = true;
      return;
    }
    final id = _newId();
    final device = _all._host.newDevice();
    final SpeakerGroup keys;
    try {
      keys = _all._create(
        device: device,
        groupId: id,
        serverKey: serverKey,
        channelId: channelId,
      );
    } on CallKeyError {
      return _finish(OwnShareEnd.failed);
    } finally {
      // The group has its own hold on it.
      device.dispose();
    }
    _keys = keys;
    _group = WatchGroup._(id, {
      WatchTrack.picture: keys.mediaKey,
      WatchTrack.sound: keys.soundKey,
      WatchTrack.voice: keys.voiceKey,
    }).._use(keys.epoch());
    if (_all._isForTerminals) {
      _answer = Timer(_answerWithin, () => _finish(OwnShareEnd.noAnswer));
    }
    _tell(_all._isForTerminals ? 'watch_start_terminal' : 'watch_start', {
      'channel_id': channelId,
      'group_info': base64Encode(keys.takeGroupInfo()!),
      if (_takenOut.isNotEmpty) 'without': [..._takenOut],
      'stream_id': ?_streamId,
      // Joining and leaving the call then change nothing.
      if (stream != null) 'outside': true,
    });
  }

  void _drop() {
    _again?.cancel();
    _answer?.cancel();
    _removal?.cancel();
    _removal = null;
    _resume?.cancel();
    _saying?.cancel();
    dot.clear();
    _lostPointer = _pointer ?? _lostPointer;
    _pointer = null;
    _canPoint.clear();
    _isStarted = _isResuming = _isChanging = _hasPointed = false;
    _urgent = _told = null;
    _viewers = const [];
    _offers.clear();
    _isDue = false;
    if (_group?._stop() case final stopping?) {
      _stopping = stopping;
      unawaited(stopping.then((_) => _hasStopped(stopping)));
    }
    _group = null;
    _keys?.stop();
    _keys = null;
  }

  void _hasStopped(Future<void> stopping) {
    if (_stopping != stopping) return;
    _stopping = null;
    if (_isDue) _startNow();
  }

  void _finish(OwnShareEnd end, {bool tell = false}) {
    if (_end != null) return;
    _end = end;
    _ended.complete();
    final id = _group?.groupId;
    _drop();
    _tries.stop();
    if (_all._shared == this) _all._shared = null;
    _all._onChanged();
    if (tell && id != null) _all._tell(id, 'watch_leave');
  }

  /// Goes on with a new group. The server then ends the old one.
  void _startAgain() {
    _drop();
    _tries.run(_startNow);
    _all._onChanged();
  }

  void _startNow() {
    _start();
    _all._onChanged();
  }

  void _startSoon() {
    _drop();
    _again = Timer(_tryAgainAfter, _startNow);
    _all._onChanged();
  }

  void _callChanged() {
    if (_serverKey == null) return;
    if (_group == null) {
      if (!(_again?.isActive ?? false) && _tries._waiting == null) _start();
      return;
    }
    _checkViewers();
    // The server doesn't know that, so it would not remove them.
    if (_viewers.any((one) => one.trust == WatchTrust.impostor)) {
      return _startAgain();
    }
    _judge();
  }

  void _reconnected() {
    final keys = _keys;
    if (keys == null) return;
    if (!_isStarted) {
      // The server may never have heard of it.
      _drop();
      return _start();
    }
    _isResuming = true;
    _resume?.cancel();
    _resume = Timer(_resumeWithin, _startAgain);
    _all._onChanged();
    _tell('watch_resume', {
      'epoch': keys.epoch(),
      'confirmation_tag': base64Encode(keys.confirmationTag()),
    });
  }

  void _networkChanged() {
    if (_keys == null || !_isStarted) return;
    _isResuming = true;
    _all._onChanged();
  }

  void _receive(Map<String, Object?> message) {
    final keys = _keys!;
    switch (message['type']) {
      case 'watch_started':
        _answer?.cancel();
        _isStarted = true;
        _all._onChanged();
      case 'watch_resumed':
        _resume?.cancel();
        if (_hasPointed) _sayPointer();
      case 'watch_pointing':
        _pointed(keys, message);
      case 'watch_offer':
        _offered(keys, message);
      case 'watch_offer_ended':
        final device = message.text('device');
        _offers.remove(device);
        keys.withdraw(device: device);
        _all._onChanged();
      case 'watch_proposals':
        _proposals(keys, message);
      case 'watch_commit':
        _commit(keys, message);
      case 'watch_everyone_ready':
        _group!._everyoneHas(message.number('epoch'));
      case 'watch_ended':
        switch (message['reason']) {
          case 'gone':
            _startAgain();
          case 'not_in_call':
            _finish(OwnShareEnd.notInCall);
          case 'over':
            _finish(OwnShareEnd.over);
          default:
            _finish(OwnShareEnd.removed);
        }
      case 'watch_refused':
        _refused(message['about'], message['code']);
    }
  }

  void _offered(SpeakerGroup keys, Map<String, Object?> message) {
    final identity = message.text('device');
    if (_takenOut.contains(_userOf(identity))) return;
    final WhisperOffer offer;
    try {
      offer = keys.offer(
        device: identity,
        keyPackage: message.bytes('key_package'),
      );
    } on CallKeyError {
      return; // Under another name, or broken. It stays out.
    }
    // Letting one key package in says nothing about another. The server also repeats an
    // offer after a lost connection, and then has to hear the answer again.
    _offers[identity] = _Offer(base64Encode(offer.deviceKey), offer.reference);
    _formats[identity] = ShareFormat.named(message['formats']);
    message['points'] == true
        ? _canPoint.add(identity)
        : _canPoint.remove(identity);
    _judge();
    _all._onChanged();
  }

  /// Lets in every device on offer that passes, once. See "Who the sharer's app lets in"
  /// in `docs/watch-keys.md`.
  void _judge() {
    // Without the group of the call, nobody can tell who claims to be someone in it. A
    // stream has no call to belong to.
    if (_serverKey == null) return;
    final packages = <String>[];
    for (final MapEntry(key: identity, value: offer)
        in _offers.entries.toList()) {
      final device = _all._describe(identity, offer.deviceKey);
      final mayWatch = switch (device.trust) {
        WatchTrust.known || WatchTrust.notCompared => true,
        WatchTrust.warned => _answers[(identity, offer.deviceKey)] ?? false,
        // Their app can be ahead of the group of the call. We look again when that changes.
        WatchTrust.impostor || WatchTrust.notInCall => false,
      };
      if (offer.isLetIn) {
        if (device.trust != WatchTrust.impostor) continue;
        // The server can't be told that, and would go on proposing it.
        return _startAgain();
      }
      if (!mayWatch) continue;
      _keys!.letIn(reference: offer.reference);
      offer.isLetIn = true;
      packages.add(base64Encode(offer.reference));
    }
    if (packages.isNotEmpty) _tell('watch_let_in', {'packages': packages});
  }

  void _proposals(SpeakerGroup keys, Map<String, Object?> message) {
    final epoch = message.number('epoch');
    if (epoch != keys.epoch()) return;
    try {
      keys.setProposals(epoch: epoch, proposals: message.list('proposals'));
    } on CallKeyError catch (error) {
      // An honest server never lists someone whom this app did not let in.
      if (error == CallKeyError.brokenRule) {
        _finish(OwnShareEnd.notPrivate, tell: true);
      }
      // Otherwise someone was just taken back, and a new list follows.
      return;
    }
    _isResuming = false;
    _isChanging = message.list('proposals').isNotEmpty;
    _urgent = message['taken_out'] == true ? epoch : null;
    _all._onChanged();
    if (message['commit_now'] != true) return;
    final made = keys.commit();
    final welcome = made.welcome;
    _tell('watch_commit', {
      'epoch': epoch,
      'commit': base64Encode(made.commit),
      if (welcome != null) 'welcome': base64Encode(welcome),
    });
  }

  void _commit(SpeakerGroup keys, Map<String, Object?> message) {
    final epoch = message.number('epoch');
    final commit = message.bytes('commit');
    // Everything but our own next commit means that the server and we have parted.
    if (keys.receiveCommit(epoch: epoch, commit: commit) !=
        CommitResult.newEpoch) {
      if (epoch >= keys.epoch()) _startAgain();
      return;
    }
    final group = _group!.._use(keys.epoch());
    if (_urgent == epoch) group._everyoneHas(keys.epoch());
    _urgent = null;
    _isChanging = false;
    _checkViewers();
    // It holds for one epoch only.
    if (_hasPointed) _sayPointer();
    _offers.removeWhere(
      (identity, offer) =>
          offer.isLetIn &&
          _viewers.any(
            (one) =>
                one.identity == identity && one.deviceKey == offer.deviceKey,
          ),
    );
    _all._onChanged();
  }

  /// Looks at the group again. Nothing is sent while someone is in it who was taken out.
  void _checkViewers() {
    _viewers = [
      for (final member in _keys?.members().skip(1) ?? const <CallMember>[])
        _all._describe(member.identity, base64Encode(member.deviceKey)),
    ];
    if (_pointer case final pointer?) {
      _pointer = _viewers
          .where(
            (one) =>
                one.identity == pointer.identity &&
                one.deviceKey == pointer.deviceKey,
          )
          .firstOrNull;
      if (_pointer == null) {
        _lostPointer = pointer;
        dot.clear();
      }
    }
    if (_viewers.any(_mustGo)) {
      // So the server can't keep them in.
      _removal ??= Timer(_removeWithin, _startAgain);
    } else {
      _removal?.cancel();
      _removal = null;
    }
  }

  void _refused(Object? about, Object? code) {
    switch (about) {
      case 'watch_start' || 'watch_start_terminal':
        switch (code) {
          // The connection may not speak for our call yet.
          case 'not_in_call' || 'slow_down' || 'unavailable':
            _startSoon();
          case 'forbidden' when stream == null && _streamId != null:
            // The server can have ended the stream while our connection to it was away. The
            // share itself may still go on.
            _streamId = null;
            _startAgain();
          case 'forbidden':
            _finish(OwnShareEnd.removed);
          default:
            _finish(OwnShareEnd.failed);
        }
      case 'watch_let_in' || 'watch_resume' when code != 'stale':
        // Nothing would come of it any more. A new group tells the server everything.
        _startAgain();
      case 'watch_resume':
        _startAgain();
    }
  }

  void _tell(String type, Map<String, Object?> more) {
    final id = _group?.groupId;
    if (id != null) _all._tell(id, type, more);
  }
}

extension on PointerSpot {
  PointedDot get dot => PointedDot(x, y, isPressed: pressed);
}

class _Offer {
  _Offer(this.deviceKey, this.reference);

  final String deviceKey;
  final Uint8List reference;
  bool isLetIn = false;
}

enum WatchPhase {
  /// Waiting to be let in.
  checking,

  /// The device that shares has a warning. Nothing is shown before [Watch.accept].
  asking,
  watching,

  /// The keys were lost, and the app asks again.
  reconnecting,
  ended,
}

/// Why watching ended.
enum WatchEnd {
  /// The person stopped it here.
  stopped,

  /// The share is over.
  over,
  full,

  /// Nobody let us in, or the share is not there.
  notAvailable,
  takenOut,

  /// We may not watch any more.
  removed,

  /// Only for a terminal: we are not in the call.
  notInCall,

  /// This device watches as many shares as it can already.
  tooMany,

  /// What we got is not from the person whom we chose.
  notPrivate,
}

/// A share that this device watches.
class Watch {
  Watch._(this._all, this.channelId, this.userId, this._groupId) {
    _others = {..._all._host.sharesOf(channelId, userId)}..remove(_groupId);
  }

  /// When the app gives up on being let in.
  static const _letInWithin = Duration(seconds: 10);

  /// When it asks for the picture without a word from the sharer.
  static const _receiveAfter = Duration(seconds: 3);

  /// What the server says about who shares can be a moment behind.
  static const _sameAgainAfter = Duration(seconds: 1);

  final WatchAgreement _all;
  final String channelId;

  /// The person who shares.
  final String userId;
  String _groupId;

  /// The group of the share, which stays the same while we are in it.
  String get groupId => _groupId;

  /// Other shares of this person, which are never what was lost.
  late final Set<String> _others;

  WatchPhase get phase {
    if (_end != null) return WatchPhase.ended;
    if (_group == null) {
      return _wasIn ? WatchPhase.reconnecting : WatchPhase.checking;
    }
    if (_sharer?.trust == WatchTrust.notInCall) return WatchPhase.checking;
    return _mustAsk ? WatchPhase.asking : WatchPhase.watching;
  }

  WatchEnd? get end => _end;
  WatchEnd? _end;

  /// Null until we are let in, and while we ask again.
  WatchGroup? get group => _group;
  WatchGroup? _group;
  ListenerGroup? _keys;
  CallDevice? _device;

  /// The device that shares.
  WatchDevice? get sharer => _sharer;
  WatchDevice? _sharer;

  /// Everyone who watches, ourselves too, from the group itself and not from the server.
  List<WatchDevice> get viewers => List.unmodifiable(_viewers);
  List<WatchDevice> _viewers = const [];

  /// Whether to ask the media server for the picture and show it.
  /// The same goes for its sound.
  bool get mayReceive => phase == WatchPhase.watching && _hasPicture;
  bool _hasPicture = false;

  /// How loud its sound is on this device, and the sharer's voice with it. 1 is normal.
  double volume = 1;

  /// Whether its last seconds are kept in memory, for instant clips. Off at first, and
  /// nothing may turn it on for people before the host can say who may.
  bool get isKept => _isKept;
  set isKept(bool isKept) {
    if (isKept == _isKept) return;
    _isKept = isKept;
    _all._onChanged();
  }

  bool _isKept = false;

  /// Whether we hear the sharer in a call, so that their voice must not come in twice.
  bool isHeardInCall = false;

  /// Whether the person wants only the sound, so that the picture must not come in. Nobody
  /// else is told.
  bool isPictureClosed = false;

  /// How large its picture stands on the screen, in its pixels. Null while it is nowhere,
  /// and before it first came.
  Size? shownSize;

  /// How sharp the person wants it, if it comes in two sizes.
  PictureChoice choice = PictureChoice.automatic;

  /// Whether the picture is to make room for a voice or for other pictures.
  bool mustSave = false;

  /// Whether nobody has seen the picture for a while, so that it need not come in. The
  /// sound goes on.
  bool isResting = false;

  /// Keys of a sharer with a warning that the person wants to see anyway.
  final _accepted = <String>{};
  bool get _mustAsk =>
      _sharer?.trust == WatchTrust.warned &&
      !_accepted.contains(_sharer?.deviceKey);

  /// Who may point at the picture now.
  WatchDevice? get pointer =>
      _viewers.where((one) => one.identity == _pointer).firstOrNull;
  String? _pointer;
  bool _pointingRests = false;

  /// What we can do with pointing.
  PointingTurn get turn => switch (_turn) {
    PointingTurn.on when _pointingRests => PointingTurn.resting,
    // There is no picture to start on.
    PointingTurn.offered when _pointingRests => PointingTurn.none,
    _ => _turn,
  };
  PointingTurn _turn = PointingTurn.none;

  /// Where they point, or we do.
  final dot = DotOnShare();

  /// How long the line about the end of our pointing stays.
  static const _saysEndFor = Duration(seconds: 10);

  /// How often we say where our dot is, at most. The server lets no more through.
  static const _pointEvery = Duration(milliseconds: 50);

  /// We gave the pointing back, and the sharer has not said yet that they know.
  bool _isGivenBack = false;
  Timer? _givingBack;
  Timer? _pointerEnds;
  Timer? _turnEnds;
  Timer? _pacing;
  PointedDot? _next;

  bool _wasIn = false;

  /// The group was lost, and we don't know yet where to go on.
  bool _isLooking = false;
  final _tries = _Tries();
  Timer? _patience;
  Timer? _again;
  Timer? _receives;
  Timer? _resume;

  /// Twelve groups of five digits that only this device and [identity] can compare.
  List<int> personCode(String identity) =>
      _keys?.personCode(other: identity) ?? const [];

  /// The person wants to see the share in spite of the warning.
  void accept() {
    if (_sharer case final sharer?) _accepted.add(sharer.deviceKey);
    _all._onChanged();
  }

  /// From now on, [point] sends something.
  void startPointing() {
    if (_turn != PointingTurn.offered) return;
    _turn = PointingTurn.on;
    _all._onChanged();
  }

  /// Gives the pointing back, or puts away the line about its end.
  void stopPointing() {
    final mayPoint = _turn == PointingTurn.on || _turn == PointingTurn.offered;
    _turnEnds?.cancel();
    _turn = PointingTurn.none;
    if (mayPoint) {
      dot.clear();
      _pointer = _next = null;
      _isGivenBack = true;
      _giveBack();
    }
    _all._onChanged();
  }

  /// Our mouse is here. Does nothing unless we may point and have started.
  void point(PointedDot spot) {
    if (turn != PointingTurn.on || _keys == null) return;
    dot.show(spot);
    final isPressed = spot.isPressed || (_next?.isPressed ?? false);
    _next = PointedDot(spot.x, spot.y, isPressed: isPressed);
    if (!(_pacing?.isActive ?? false)) _sendNext();
  }

  void _sendNext() {
    final next = _next;
    if (next == null) return;
    _next = null;
    _pacing = Timer(_pointEvery, _sendNext);
    _sendPoint(PointerSpot(x: next.x, y: next.y, pressed: next.isPressed));
  }

  bool _sendPoint(PointerSpot? spot) {
    final Uint8List message;
    try {
      message = _keys!.point(spot: spot);
    } on CallKeyError {
      return false; // The sharer has not said it again yet for a new epoch.
    }
    _all._tell(_groupId, 'watch_point', {'message': base64Encode(message)});
    return true;
  }

  void _giveBack() {
    if (_keys == null || (_givingBack?.isActive ?? false)) return;
    // The sharer may still say the old thing for a moment.
    if (_sendPoint(null)) _givingBack = Timer(_pointerLasts ~/ 5, () {});
  }

  void _pointed(ListenerGroup keys, Map<String, Object?> message) {
    final HeardPointing heard;
    try {
      heard = keys.hear(message: message.bytes('message'));
    } on CallKeyError {
      return; // It came too late.
    }
    if (!heard.isDot) return _mayPoint(heard.who, rests: heard.rests);
    // The keys still allow it until the next epoch, when the sharer was not heard for long.
    if (_pointer == null || _pointingRests) return;
    if (heard.spot case final spot?) {
      dot.show(spot.dot);
    } else {
      dot.clear();
    }
  }

  void _mayPoint(String? who, {bool rests = false}) {
    _pointerEnds?.cancel();
    if (who != null) _pointerEnds = Timer(_pointerLasts, () => _mayPoint(null));
    final before = (_pointer, _pointingRests, _turn);
    final isMe = who != null && who == _all._host.identity;
    if (isMe && _isGivenBack) return _giveBack();
    _isGivenBack = false;
    if (who != _pointer || rests) {
      dot.clear();
      _next = null;
    }
    _pointer = who;
    _pointingRests = rests;
    final mightPoint =
        _turn == PointingTurn.on || _turn == PointingTurn.offered;
    if (isMe && !mightPoint) {
      _turnEnds?.cancel();
      _turn = PointingTurn.offered;
    } else if (!isMe && mightPoint) {
      _turn = who == null ? PointingTurn.ended : PointingTurn.passedOn;
      _turnEnds = Timer(_saysEndFor, () {
        _turn = PointingTurn.none;
        _all._onChanged();
      });
    }
    if (before != (_pointer, _pointingRests, _turn)) _all._onChanged();
  }

  /// Opens a message of a terminal. Null while nothing of it may be shown. The library checks
  /// that it comes from the [sharer].
  TerminalNews? open(Uint8List message) => switch (phase) {
    WatchPhase.watching => _keys?.open(message: message),
    _ => null,
  };

  /// Joins the group anew, because its messages can't be opened any more.
  void joinAnew() {
    if (_end == null && _group != null) _askAgain();
  }

  /// The person stops watching.
  void stop() => _finish(WatchEnd.stopped, tell: true);

  /// The pictures came as [format], and could not be played. This asks again without it, and
  /// the person who shares then sends H.264. If some of it [hasPlayed], this device can play
  /// it, so the next time it watches a share, it may be [format] again.
  void cannotPlay(ShareFormat format, {bool hasPlayed = false}) {
    if (_end != null || !_askedFor.contains(format)) return;
    _stopped.add(format);
    if (!hasPlayed) _all._host.cannotPlay(format);
    _askAgain();
  }

  /// Without one that we named, the picture would not be allowed any more.
  void _formatsChanged() {
    if (!_all._host.playableFormats.containsAll(_askedFor)) _askAgain();
  }

  /// The newer formats that we said we can play.
  Set<ShareFormat> _askedFor = const {};

  /// The formats that stopped playing in this share.
  final _stopped = <ShareFormat>{};

  void _ask() {
    _drop();
    _patience ??= Timer(
      _letInWithin,
      () => _finish(WatchEnd.notAvailable, tell: true),
    );
    final device = _device = _all._host.newDevice();
    final Uint8List package;
    try {
      package = device.keyPackage();
    } on CallKeyError {
      return _finish(WatchEnd.notAvailable);
    }
    final formats = _askedFor = _all._host.playableFormats.difference(_stopped);
    _all._tell(_groupId, 'watch_ask', {
      'key_package': base64Encode(package),
      if (!_all._isForTerminals) 'points': true,
      if (formats.isNotEmpty)
        'formats': [for (final format in formats) format.name],
    });
  }

  void _drop() {
    for (final timer in [
      _again,
      _receives,
      _resume,
      _givingBack,
      _pointerEnds,
      _turnEnds,
      _pacing,
    ]) {
      timer?.cancel();
    }
    dot.clear();
    _pointer = _next = null;
    _pointingRests = _isGivenBack = false;
    _turn = PointingTurn.none;
    _isLooking = _hasPicture = false;
    _sharer = null;
    _viewers = const [];
    _group?._stop();
    _group = null;
    _keys?.stop();
    _keys = null;
    // Its unused key package goes with it.
    _device?.dispose();
    _device = null;
  }

  void _finish(WatchEnd end, {bool tell = false}) {
    if (_end != null) return;
    _end = end;
    _drop();
    _patience?.cancel();
    _tries.stop();
    _all._watches.remove(this);
    _all._onChanged();
    if (tell) _all._tell(_groupId, 'watch_leave');
  }

  /// Begins again in the same group, or in [groupId].
  void _askAgain([String? groupId]) {
    if (!_tries.isLeft) return _finish(WatchEnd.notAvailable, tell: true);
    _tries.use();
    _groupId = groupId ?? _groupId;
    _ask();
    _all._onChanged();
  }

  /// The group is gone. The person who shares may have a new one.
  void _look() {
    _drop();
    _patience ??= Timer(_letInWithin, () => _finish(WatchEnd.notAvailable));
    _isLooking = true;
    _again = Timer(_sameAgainAfter, () {
      final shares = _all._host.sharesOf(channelId, userId);
      if (shares.contains(_groupId)) _askAgain();
    });
    _sharesChanged();
    if (_isLooking) _all._onChanged();
  }

  void _sharesChanged() {
    if (!_isLooking) return;
    final next = _all._host
        .sharesOf(channelId, userId)
        .where(
          (id) => id != _groupId && !_others.contains(id) && !_all._isTaken(id),
        )
        .firstOrNull;
    if (next != null) _askAgain(next);
  }

  void _callChanged() {
    if (_keys != null) _check();
  }

  void _reconnected() {
    final keys = _keys;
    if (keys == null) {
      // The server has forgotten that we asked.
      if (!_isLooking) _ask();
      return;
    }
    _resume?.cancel();
    _resume = Timer(_resumeWithin, _askAgain);
    _all._tell(_groupId, 'watch_resume', {
      'epoch': keys.epoch(),
      'confirmation_tag': base64Encode(keys.confirmationTag()),
    });
  }

  void _receive(Map<String, Object?> message) {
    switch (message['type']) {
      case 'watch_welcome':
        _welcomed(message);
      case 'watch_commit':
        _commit(message);
      case 'watch_sending' when _keys != null:
        _receives?.cancel();
        _hasPicture = true;
        _all._onChanged();
      case 'watch_resumed':
        _resume?.cancel();
      case 'watch_pointing':
        if (_keys case final keys?) _pointed(keys, message);
      case 'watch_ended':
        switch (message['reason']) {
          case 'gone':
            _look();
          case 'over':
            _finish(WatchEnd.over);
          case 'full':
            _finish(WatchEnd.full);
          case 'taken_out':
            _finish(WatchEnd.takenOut);
          case 'not_in_call':
            _finish(WatchEnd.notInCall);
          default:
            _finish(WatchEnd.removed);
        }
      case 'watch_refused':
        _refused(message['about'], message['code']);
    }
  }

  void _welcomed(Map<String, Object?> message) {
    final device = _device;
    if (_keys != null || device == null) return;
    final sharer = message.text('sharer');
    final serverKey = message.bytes('server_key');
    final epoch = message.number('epoch');
    final own = _all._host.serverKey;
    if (_userOf(sharer) != userId ||
        own != null && !listEquals(own, serverKey)) {
      return _finish(WatchEnd.notPrivate, tell: true);
    }
    final ListenerGroup keys;
    try {
      keys = _all._join(
        device: device,
        groupId: _groupId,
        serverKey: serverKey,
        channelId: channelId,
        sharer: sharer,
        epoch: epoch,
        confirmationTag: message.bytes('confirmation_tag'),
        welcome: message.bytes('welcome'),
      );
    } on CallKeyError catch (error) {
      return error == CallKeyError.brokenRule
          ? _finish(WatchEnd.notPrivate, tell: true)
          : _askAgain();
    }
    _keys = keys;
    if (!_check()) return;
    _wasIn = true;
    _patience?.cancel();
    _patience = null;
    _receives = Timer(_receiveAfter, () {
      _hasPicture = true;
      _all._onChanged();
    });
    _group = WatchGroup._(_groupId, {
      WatchTrack.picture: keys.mediaKey,
      WatchTrack.sound: keys.soundKey,
      WatchTrack.voice: keys.voiceKey,
    });
    _enter(keys);
  }

  void _commit(Map<String, Object?> message) {
    final keys = _keys;
    if (keys == null) return;
    final epoch = message.number('epoch');
    final commit = message.bytes('commit');
    if (epoch == keys.epoch()) {
      try {
        keys.setProposals(epoch: epoch, proposals: message.list('proposals'));
      } on CallKeyError {
        // It then refuses the commit too.
      }
    }
    final CommitResult result;
    try {
      result = keys.receiveCommit(epoch: epoch, commit: commit);
    } on CallKeyError catch (error) {
      return error == CallKeyError.brokenRule
          ? _finish(WatchEnd.notPrivate, tell: true)
          : _askAgain();
    }
    switch (result) {
      case CommitResult.alreadyUsed:
        break;
      case CommitResult.outOfStep || CommitResult.removed:
        // When we were removed on purpose, the server says so too.
        _askAgain();
      case CommitResult.newEpoch:
        if (_check()) _enter(keys);
    }
  }

  /// Uses the group's current epoch.
  void _enter(ListenerGroup keys) {
    _group!._use(keys.epoch());
    _all._onChanged();
    _all._tell(_groupId, 'watch_ready', {'epoch': keys.epoch()});
  }

  /// Looks at the group again. False if the sharer is not who they claim to be.
  bool _check() {
    final [sharer, ...viewers] = [
      for (final member in _keys!.members())
        _all._describe(member.identity, base64Encode(member.deviceKey)),
    ];
    _sharer = sharer;
    _viewers = viewers;
    if (sharer.trust != WatchTrust.impostor) return true;
    _finish(WatchEnd.notPrivate, tell: true);
    return false;
  }

  void _refused(Object? about, Object? code) {
    switch (about) {
      case 'watch_ask':
        switch (code) {
          case 'slow_down' || 'unavailable':
            _again?.cancel();
            _again = Timer(_tryAgainAfter, _ask);
          case 'stale':
            _look();
          case 'full':
            _finish(WatchEnd.tooMany);
          default:
            _finish(WatchEnd.notAvailable);
        }
      case 'watch_resume':
        _askAgain();
    }
  }
}

/// Agrees the keys of shared screens or terminals, both our own and those that we watch,
/// through one Null9 server.
///
/// This follows "Watching a share" in `docs/call-key-messages.md`, and the rules in
/// `docs/watch-keys.md`.
class WatchAgreement {
  WatchAgreement({
    required this._host,
    required this._onChanged,
    this._create = SpeakerGroup.createForShare,
    this._join = ListenerGroup.joinShare,
  }) : _isForTerminals = false;

  /// The same for terminals, which only devices in the call can watch. [WatchHost.sharesOf]
  /// then gives the groups of terminals.
  WatchAgreement.forTerminals({
    required this._host,
    required this._onChanged,
    this._create = SpeakerGroup.createForTerminal,
    this._join = ListenerGroup.joinTerminal,
  }) : _isForTerminals = true;

  final WatchHost _host;
  final bool _isForTerminals;

  /// Runs after every change, and before the server hears of it. When a picture may not be
  /// sent or shown any more, that must stop before this returns.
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
    required String sharer,
    required int epoch,
    required List<int> confirmationTag,
    required List<int> welcome,
  })
  _join;

  /// What this device shares, if anything.
  SharedWatch? get shared => _shared;
  SharedWatch? _shared;

  /// What this device watches.
  List<Watch> get watches => List.unmodifiable(_watches);
  final _watches = <Watch>[];

  /// Starts the keys of a share in the call of [channelId], or of a [stream] there. Null if
  /// there is one already. A share in the call can be the stream [streamId] too.
  SharedWatch? share(
    String channelId, {
    StreamPlace? stream,
    String? streamId,
  }) {
    if (_shared != null) return null;
    final share = _shared = SharedWatch._(this, channelId, stream, streamId);
    share._start();
    _onChanged();
    return share;
  }

  /// Asks to watch the share that has [groupId]. Null if this device has that group
  /// already.
  Watch? watch({
    required String channelId,
    required String userId,
    required String groupId,
  }) {
    // Another share with the same id would take over the keys of this one.
    if (_isTaken(groupId)) return null;
    final watch = Watch._(this, channelId, userId, groupId);
    _watches.add(watch);
    watch._ask();
    _onChanged();
    return watch;
  }

  bool _isTaken(String groupId) =>
      _shared?._group?.groupId == groupId ||
      _watches.any((watch) => watch._groupId == groupId);

  /// Someone's keys in the call have changed, or what is known about a device, or we joined
  /// the group of a call or left it.
  void callChanged() {
    _shared?._callChanged();
    for (final watch in [..._watches]) {
      watch._callChanged();
    }
    _onChanged();
  }

  /// The server named other groups in [WatchHost.sharesOf].
  void sharesChanged() {
    for (final watch in [..._watches]) {
      watch._sharesChanged();
    }
  }

  /// This device went to another network, and the connection to the server is being made
  /// anew. Nothing of our share is sent until the server has said which keys are in use.
  void networkChanged() => _shared?._networkChanged();

  /// [WatchHost.playableFormats] has changed. A share that named one which is gone asks again
  /// without it. One that is new counts from the next time on that a share asks.
  void formatsChanged() {
    for (final watch in [..._watches]) {
      watch._formatsChanged();
    }
  }

  /// There is a new connection to the server. Call this once the call has said so there.
  void reconnected() {
    _shared?._reconnected();
    for (final watch in [..._watches]) {
      watch._reconnected();
    }
  }

  /// Takes any message from the server, and ignores those that are not about watching.
  void receive(Map<String, Object?> message) {
    final id = message['group_id'];
    if (id is! String) return;
    final share = _shared;
    final watch = _watches.where((one) => one._groupId == id).firstOrNull;
    try {
      if (share != null && share._group?.groupId == id) {
        share._receive(message);
      } else {
        watch?._receive(message);
      }
    } on Unreadable {
      // A newer server may have changed it. If it mattered, the next commit shows it.
    } on CallKeyError {
      // The library itself failed.
      watch == null ? share?._startAgain() : watch._askAgain();
    }
  }

  /// Stops everything, for example when the person signs out.
  void close() {
    _shared?.stop();
    for (final watch in [..._watches]) {
      watch.stop();
    }
  }

  WatchDevice _describe(String identity, String deviceKey) {
    final inCall = _host.keyInCall(identity);
    return WatchDevice(
      identity,
      deviceKey,
      inCall == null
          ? _isForTerminals
                ? WatchTrust.notInCall
                : _host.trustOf(_userOf(identity), deviceKey)
          : inCall == deviceKey
          ? WatchTrust.known
          : WatchTrust.impostor,
    );
  }

  void _tell(
    String groupId,
    String type, [
    Map<String, Object?> more = const {},
  ]) => _host.send({'type': type, 'group_id': groupId, ...more});
}

/// A random UUID, version 4.
String _newId() {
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
