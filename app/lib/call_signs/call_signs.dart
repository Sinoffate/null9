import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../call/call_service.dart';
import '../state/session.dart';

/// Something about hands and breaks to say aloud.
typedef SignNews = ({String words, bool hasSound});

/// What the call panel asks this person. There is only one at a time.
enum SignQuestion { lowerHand, camera, share }

/// The raised hands and breaks in the call that this device is in. The server says who has
/// which, and in what order. It counts the minutes too.
///
/// A break closes the microphone before anything else. Nothing in here opens it, except the
/// person's own talk key, and that only if the break was what closed it.
class CallSigns extends ChangeNotifier {
  CallSigns(this._session) {
    _session.addListener(_update);
    _session.calls.state.addListener(_onCall);
    _session.calls.cameras.addListener(_update);
    _session.calls.streaming.state.addListener(_update);
  }

  final Session _session;
  CallService get _calls => _session.calls;
  String get _me => _session.account.id;

  /// How long the server has to show what this person asked for. It takes about a second.
  static const _patience = Duration(seconds: 5);
  static const _soundPause = Duration(seconds: 2);
  static const _noteTime = Duration(seconds: 10);
  static const _questionTime = Duration(seconds: 30);
  static const _tick = Duration(milliseconds: 500);

  /// Of having talked, and then of having been quiet, before a hand may have had its turn.
  static const _turnTime = Duration(seconds: 3);

  final _news = StreamController<SignNews>.broadcast();
  Stream<SignNews> get news => _news.stream;

  String? _channelId;

  /// Whether the server of this call has shown who is in it since this device joined.
  bool _hasLooked = false;
  Set<String> _hands = const {};

  /// What this person asked for, until the server shows it.
  bool? _askedHand;
  bool? _askedBreak;
  Timer? _handPatience;
  Timer? _breakPatience;

  /// Whether the microphone is being closed for a break.
  bool _isClosing = false;

  /// Whether the break that goes on now closed the microphone of this device, and nothing
  /// touched it since. A break can also begin on another device, and then whoever muted this
  /// one meant it.
  bool _closedByBreak = false;

  /// The whisper key that a break was ended for.
  String? _endedForWhisper;

  Timer? _lowered;
  Timer? _quietSounds;

  /// Whether this person may raise a hand or take a break now.
  bool get isOffered =>
      _session.triesLater && _session.callHasSigns && _isInCall;

  bool get _isInCall => switch (_calls.state.value.phase) {
    CallPhase.inCall || CallPhase.reconnecting => _session.callChannel != null,
    CallPhase.idle || CallPhase.joining => false,
  };

  Map<String, Caller> get _callers =>
      _session.triesLater ? _session.callersInCall : const {};

  /// Everyone whose hand is up, the first one first.
  List<({String userId, int place})> get hands => [
    for (final MapEntry(key: userId, value: caller) in _callers.entries)
      if (caller.raisedHand case final place?)
        // This person's own goes down as soon as they say so.
        if (userId != _me || isHandUp) (userId: userId, place: place),
  ]..sort((a, b) => a.place.compareTo(b.place));

  bool get isHandUp => _askedHand ?? _callers[_me]?.raisedHand != null;

  /// Which place this person's hand has. Null until the server says so.
  int? get place => isHandUp ? _callers[_me]?.raisedHand : null;

  bool get isAway => _askedBreak ?? _callers[_me]?.breakMinutes != null;

  /// The place of someone's raised hand, in this person's own call or on the server on screen.
  /// Null without.
  int? handOf(String channelId, String userId) => !_session.triesLater
      ? null
      : channelId == _channelId && userId == _me
      ? place
      : _session.callersIn(channelId)[userId]?.raisedHand;

  /// For how many minutes someone has been on a break. Null without one.
  int? breakOf(String channelId, String userId) => !_session.triesLater
      ? null
      : channelId == _channelId && userId == _me
      ? (isAway ? breakMinutes : null)
      : _session.callersIn(channelId)[userId]?.breakMinutes;

  int get breakMinutes => _callers[_me]?.breakMinutes ?? 0;

  /// Whether the person said that they are back, and is muted since then.
  bool get isStillMuted => _isStillMuted;
  bool _isStillMuted = false;

  /// Who lowered this person's hand just now.
  String? get loweredBy => _loweredBy;
  String? _loweredBy;

  /// What did not work, until the person tries again or it does not matter any more.
  String? get problem => _problem;
  String? _problem;

  /// Does again what [problem] is about.
  VoidCallback? get tryAgain => _tryAgain;
  VoidCallback? _tryAgain;

  // The questions.
  Timer? _turn;
  Duration _talked = Duration.zero;
  Duration _quiet = Duration.zero;
  Timer? _asksToLower;
  bool _keepsHandUp = false;
  bool _asksCamera = false;
  bool _asksShare = false;

  bool get _isSharing =>
      _calls.state.value.shares.any((share) => share.isMine) ||
      _calls.streaming.state.value.isOn;

  SignQuestion? get question => _asksToLower != null
      ? SignQuestion.lowerHand
      : _asksCamera
      ? SignQuestion.camera
      : _asksShare
      ? SignQuestion.share
      : null;

  /// Closes [question] and changes nothing.
  void leaveAsIs() {
    switch (question) {
      case SignQuestion.lowerHand:
        _keepsHandUp = true;
        _stopAskingToLower();
      case SignQuestion.camera:
        _asksCamera = false;
      case SignQuestion.share:
        _asksShare = false;
      case null:
        return;
    }
    notifyListeners();
  }

  void _stopAskingToLower() {
    _asksToLower?.cancel();
    _asksToLower = null;
  }

  Future<void> toggleHand() async {
    final channelId = _channelId;
    if (channelId == null || !isOffered) return;
    final isUp = !isHandUp;
    _askHand(isUp);
    _forgetProblem();
    if (!isUp) _stopAskingToLower();
    notifyListeners();
    try {
      await _session.api.setHand(channelId, isUp: isUp);
    } on ApiException {
      if (_askedHand != isUp || channelId != _channelId) return;
      _askHand(null);
      _fail(
        isUp ? 'Your hand did not go up' : 'Your hand is still up',
        toggleHand,
      );
    }
  }

  void _askHand(bool? isUp) {
    _handPatience?.cancel();
    _askedHand = isUp;
    _handPatience = isUp == null
        ? null
        : Timer(_patience, () {
            _askedHand = null;
            notifyListeners();
          });
  }

  void _askBreak(bool? isOn) {
    _breakPatience?.cancel();
    _askedBreak = isOn;
    _breakPatience = isOn == null
        ? null
        : Timer(_patience, () {
            _askedBreak = null;
            if (!isAway) _closedByBreak = false;
            notifyListeners();
          });
    if (!isAway) _closedByBreak = false;
  }

  void _forgetProblem() {
    _problem = null;
    _tryAgain = null;
  }

  void _fail(String problem, VoidCallback? tryAgain) {
    _problem = problem;
    _tryAgain = tryAgain;
    notifyListeners();
  }

  /// Starts a break, or ends it and leaves the person muted.
  Future<void> toggleBreak() async {
    if (!isOffered || _isClosing) return;
    if (!isAway) return _startBreak();
    _isStillMuted = _calls.state.value.isMuted;
    await _endBreak();
  }

  Future<void> _startBreak() async {
    final channelId = _channelId;
    if (channelId == null) return;
    _forgetProblem();
    final wasOpen = !_calls.state.value.isMuted;
    _isClosing = true;
    try {
      await _calls.setMuted(true);
    } on CallException catch (error) {
      if (channelId == _channelId) _fail(error.message, null);
      return;
    } finally {
      _isClosing = false;
    }
    // The call may have ended, or the person may have changed their mind.
    if (channelId != _channelId || !_calls.state.value.isMuted) return;
    _isStillMuted = false;
    _askBreak(true);
    _closedByBreak = wasOpen;
    _asksCamera = _session.isCameraOn;
    _asksShare = _isSharing;
    _news.add((
      words: 'You are muted. Others see that you are back soon',
      hasSound: false,
    ));
    notifyListeners();
    try {
      await _session.api.setBreak(channelId, isOn: true);
    } on ApiException {
      if (_askedBreak != true || channelId != _channelId) return;
      _askBreak(null);
      _asksCamera = _asksShare = false;
      _fail('Others can\'t see that you are away', toggleBreak);
    }
  }

  /// Leaves the microphone as it is.
  Future<void> _endBreak() async {
    final channelId = _channelId;
    if (channelId == null) return;
    _askBreak(false);
    _asksCamera = _asksShare = false;
    _forgetProblem();
    notifyListeners();
    try {
      await _session.api.setBreak(channelId, isOn: false);
    } on ApiException {
      if (_askedBreak != false || channelId != _channelId) return;
      _askBreak(null);
      _fail('Others still see that you are away', toggleBreak);
    }
  }

  /// To call when the person presses the key or button to talk. That ends a break, and opens
  /// the microphone if nothing but the break closed it.
  void onTalkKey() {
    if (!isAway || !_closedByBreak || !_calls.state.value.maySpeak) return;
    unawaited(_unmute());
  }

  Future<void> _unmute() async {
    try {
      await _calls.setMuted(false);
    } on CallException {
      // The microphone has a note of its own about what is wrong.
    }
  }

  /// Lowers the hand of [userId]. Throws an [ApiException] if that does not work.
  Future<void> lower(String userId) async {
    if (userId == _me) return toggleHand();
    if (_channelId case final channelId?) {
      await _session.api.lowerHand(channelId, userId);
    }
  }

  /// To call when the server says that someone else lowered this person's hand.
  void wasLowered(String channelId, {required String by}) {
    if (channelId != _channelId || !_session.triesLater || by == _me) return;
    _askHand(false);
    _stopAskingToLower();
    _loweredBy = _session.nameOf(by, serverId: _session.callServerId);
    _news.add((words: '$_loweredBy lowered your hand', hasSound: false));
    _lowered?.cancel();
    _lowered = Timer(_noteTime, () {
      _loweredBy = null;
      notifyListeners();
    });
    notifyListeners();
  }

  void _onCall() {
    final state = _calls.state.value;
    final whisper = state.whispers.heldKey;
    if (whisper == null) _endedForWhisper = null;
    if (!state.isMuted || state.isDeafened) _closedByBreak = false;
    if (!state.isMuted) {
      _isStillMuted = false;
      // The server hears that from the call, and ends the break by itself.
      if (isAway && !_isClosing) _askBreak(false);
    } else if (isAway && whisper != null && whisper != _endedForWhisper) {
      // Someone hears them, so they are back.
      _endedForWhisper = whisper;
      unawaited(_endBreak());
    }
    _update();
  }

  void _update() {
    final channelId = _isInCall ? _session.callChannel?.id : null;
    if (channelId != _channelId) {
      _forgetAll();
      _channelId = channelId;
    }
    final callers = _callers;
    final mine = callers[_me];
    if (_askedHand != null && _askedHand == (mine?.raisedHand != null)) {
      _askHand(null);
    }
    if (_askedBreak != null && _askedBreak == (mine?.breakMinutes != null)) {
      _askBreak(null);
    }
    if (!isAway) _asksCamera = _asksShare = _closedByBreak = false;
    _asksCamera = _asksCamera && _session.isCameraOn;
    _asksShare = _asksShare && _isSharing;
    _hear(callers);
    _followTurn();
    notifyListeners();
  }

  /// Says which hands went up since the last look.
  void _hear(Map<String, Caller> callers) {
    final now = hands;
    final before = _hands;
    // Nobody is known for a moment after the connection was lost.
    if (_channelId == null || callers.isEmpty) return;
    _hands = {for (final hand in now) hand.userId};
    final isFirst = !_hasLooked;
    _hasLooked = true;
    if (!_hands.contains(_me)) _keepsHandUp = false;
    for (final (:userId, :place) in now) {
      if (before.contains(userId)) continue;
      if (userId == _me) {
        _loweredBy = null;
        _news.add((
          words: 'Your hand is up, ${inOrder(place)}',
          hasSound: false,
        ));
      } else if (!isFirst) {
        final name = _session.nameOf(userId, serverId: _session.callServerId);
        final hasSound = _quietSounds == null;
        _quietSounds ??= Timer(_soundPause, () => _quietSounds = null);
        _news.add((words: '$name raised a hand', hasSound: hasSound));
      }
    }
  }

  /// Counts how long the person talks with their hand up.
  void _followTurn() {
    if (!isHandUp || _keepsHandUp || _channelId == null) {
      _turn?.cancel();
      _turn = null;
      _talked = _quiet = Duration.zero;
      _stopAskingToLower();
      return;
    }
    _turn ??= Timer.periodic(_tick, (_) {
      final isTalking = _calls.state.value.people.any(
        (person) => person.isMe && person.isTalking && !person.isMuted,
      );
      if (isTalking) {
        _talked += _tick;
        _quiet = Duration.zero;
        return;
      }
      _quiet += _tick;
      if (_quiet < _turnTime) return;
      final hadTheirTurn = _talked >= _turnTime;
      _talked = Duration.zero;
      if (!hadTheirTurn) return;
      _asksToLower?.cancel();
      _asksToLower = Timer(_questionTime, () {
        _asksToLower = null;
        notifyListeners();
      });
      notifyListeners();
    });
  }

  void _forgetAll() {
    for (final timer in [_lowered, _quietSounds, _turn]) {
      timer?.cancel();
    }
    _lowered = _quietSounds = _turn = null;
    _askHand(null);
    _askBreak(null);
    _stopAskingToLower();
    _forgetProblem();
    _talked = _quiet = Duration.zero;
    _hands = const {};
    _loweredBy = null;
    _hasLooked = _isStillMuted = _keepsHandUp = false;
    _asksCamera = _asksShare = _closedByBreak = false;
    _endedForWhisper = null;
  }

  bool _isDisposed = false;

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _forgetAll();
    _session.removeListener(_update);
    _calls.state.removeListener(_onCall);
    _calls.cameras.removeListener(_update);
    _calls.streaming.state.removeListener(_update);
    unawaited(_news.close());
    super.dispose();
  }
}

/// A place in a row, such as "3rd".
String inOrder(int place) {
  final isTeen = place % 100 >= 11 && place % 100 <= 13;
  return switch (place % 10) {
    1 when !isTeen => '${place}st',
    2 when !isTeen => '${place}nd',
    3 when !isTeen => '${place}rd',
    _ => '${place}th',
  };
}

/// How long someone has been away, such as "1 h 5 min". Null in the first minute.
String? awayTime(int minutes) => minutes < 1
    ? null
    : minutes < 60
    ? '$minutes min'
    : '${minutes ~/ 60} h${minutes % 60 == 0 ? '' : ' ${minutes % 60} min'}';

/// What a break is called, such as "Back soon, gone 4 min".
String breakWords(int minutes) => switch (awayTime(minutes)) {
  final time? => 'Back soon, gone $time',
  null => 'Back soon',
};
