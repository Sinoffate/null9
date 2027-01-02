import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../call/call_service.dart';
import '../call_signs/call_signs.dart' show SignNews;
import '../state/session.dart';

/// How stepping aside ended, for a person who did not go back themselves.
enum AsideNote {
  nobodyCame('Nobody came along'),
  alone('The others went back, and so did you'),
  removed("You can't stay aside any more"),
  broke('Something broke, so you are back');

  const AsideNote(this.words);

  final String words;

  /// Whether their microphone was closed for it. It stays so until they open it.
  bool get leavesMuted => this != nobodyCame;
}

/// Talking with a few others, while the rest of the call doesn't hear this person.
///
/// The server says who is there. What counts for who hears this person is whom they picked or
/// said yes to, which only this app knows. Nothing in here opens the microphone.
class StepAside extends ChangeNotifier {
  StepAside(this._session) {
    _session.addListener(_update);
    _session.calls.state.addListener(_onCall);
  }

  final Session _session;
  CallService get _calls => _session.calls;
  Null9Api get _api => _session.api;
  String get _me => _session.account.id;

  static const mostPeople = 3;

  /// How long it goes on while nobody can hear this person.
  static const patience = Duration(seconds: 20);
  static const _noteTime = Duration(seconds: 10);

  final _news = StreamController<SignNews>.broadcast();
  Stream<SignNews> get news => _news.stream;

  String? _channelId;
  ({String id, Set<String> inside, Set<String> waiting})? _mine;

  /// Whom this person agreed to talk with, by the id of the corner.
  final _agreed = <String, Set<String>>{};

  /// Whom they have just picked, until the server has given that an id.
  Set<String>? _asking;

  /// Corners that the server has been told to take this person out of.
  final _leaving = <String>{};
  AsideEnd? _end;
  Timer? _patience;

  bool get _isInCall =>
      _session.callChannel != null &&
      switch (_calls.state.value.phase) {
        CallPhase.inCall || CallPhase.reconnecting => true,
        CallPhase.idle || CallPhase.joining => false,
      };

  /// Whether this app can do it at all. One that can't show who whispers plays nobody.
  bool get _isKnown =>
      _session.triesLater &&
      !_session.isGuest &&
      _session.callHasAside &&
      _session.showsWhispers;

  /// Whether this person can ask others now, or has done so.
  bool get isOffered {
    final channel = _session.callChannel;
    return _isKnown &&
        _isInCall &&
        channel != null &&
        channel.may('whisper') &&
        _calls.state.value.maySpeak;
  }

  /// Those in the call who can be asked.
  Set<String> get candidates {
    final channelId = _channelId;
    if (channelId == null) return const {};
    return {
      for (final MapEntry(key: id, value: caller)
          in _session.callersIn(channelId).entries)
        if (id != _me && !caller.isAside && _session.guestSignOf(id) == null)
          id,
    };
  }

  /// Whether this person talks only with [people] now.
  bool get isAside => _calls.state.value.aside != null && _channelId != null;

  /// Those who are aside with this person.
  Set<String> get people =>
      _channelId == null ? const {} : _calls.state.value.aside?.people ?? {};

  /// Whether nobody has come yet.
  bool get isWaiting => _mine != null && !isAside;

  /// Those who have not answered yet.
  Set<String> get waiting => _mine?.waiting ?? const {};

  /// Those of the last question who can't be asked now. The server never says why.
  Set<String> get notAsked => _notAsked;
  Set<String> _notAsked = const {};

  /// Whether a question is on its way.
  bool get isSending => _asking != null;

  /// Why the last thing did not work.
  String? get problem => _problem;
  String? _problem;

  AsideNote? get note => _note;
  AsideNote? _note;
  Timer? _noteEnds;

  /// Whom someone asks this person about, the oldest first.
  List<AsideAsk> get asks => List.unmodifiable(_asks);
  List<AsideAsk> _asks = const [];
  final _askEnds = <String, Timer>{};

  /// Those that this person has answered.
  final _answered = <String>{};

  /// Who else may come, besides the one who asks.
  Set<String> othersIn(AsideAsk ask) => ask.people.difference({_me, ask.by});

  /// Whether someone in a channel does not hear it, as its server says.
  bool isAsideIn(String channelId, String userId) =>
      _session.triesLater &&
      (channelId == _channelId && userId == _me
          ? isAside
          : _session.callersIn(channelId)[userId]?.isAside ?? false);

  String nameOf(String userId) =>
      _session.nameOf(userId, serverId: _session.callServerId);

  /// Asks [people] to come. Says whether the question got through.
  Future<bool> ask(Set<String> people) async {
    final channelId = _channelId;
    if (channelId == null || !isOffered || _asking != null || _mine != null) {
      return false;
    }
    final asking = _asking = Set.unmodifiable(people);
    _problem = null;
    _notAsked = const {};
    _setNote(null);
    try {
      final (:id, :notAsked) = await _api.askAside(channelId, people);
      if (channelId != _channelId) return false;
      _agreed[id] = asking.difference(notAsked);
      _notAsked = notAsked;
      return true;
    } on ApiException catch (error) {
      if (channelId == _channelId) _problem = error.message;
      return false;
    } finally {
      if (_asking == asking) _asking = null;
      notifyListeners();
    }
  }

  Future<void> answer(AsideAsk ask, {required bool yes}) async {
    final channelId = _channelId;
    if (channelId == null || !_answered.add(ask.id)) return;
    _problem = null;
    if (yes) {
      // Now, because the news that they are in can come before the answer.
      _agreed[ask.id] = ask.people.difference({_me});
      _setNote(null);
    }
    _showAsks(_asks);
    notifyListeners();
    try {
      await _api.answerAside(channelId, ask.id, yes: yes);
    } on ApiException catch (error) {
      if (!yes || channelId != _channelId) return;
      _agreed.remove(ask.id);
      _problem = error.message;
      notifyListeners();
    }
  }

  /// This person goes back to the call, or takes their question back.
  void comeBack() {
    final mine = _mine;
    if (mine == null) return;
    if (isAside) _goBack(wentBack: true);
    _leave(mine.id);
    _mine = null;
    notifyListeners();
  }

  void _goBack({required bool wentBack}) {
    _patience?.cancel();
    _patience = null;
    unawaited(_calls.comeBack(wentBack: wentBack));
  }

  void _leave(String id) {
    final channelId = _channelId;
    _agreed.remove(id);
    if (channelId == null || !_leaving.add(id)) return;
    unawaited(() async {
      try {
        await _api.comeBack(channelId);
      } on ApiException {
        // The next news says that they are still there, and then it is tried again.
      }
      _leaving.remove(id);
    }());
  }

  /// Closes what [note] or [problem] says.
  void closeNote() {
    _problem = null;
    _notAsked = const {};
    _setNote(null);
    notifyListeners();
  }

  void _setNote(AsideNote? note) {
    _noteEnds?.cancel();
    _noteEnds = null;
    _note = note;
    if (note == null || note.leavesMuted) return;
    _noteEnds = Timer(_noteTime, closeNote);
  }

  // What the server says

  void onEnded(String channelId, String id, AsideEnd why) {
    // How things stand now comes right after it.
    if (channelId == _channelId && id == _mine?.id) _end = why;
  }

  void onView(String channelId, AsideView view) {
    if (channelId != _channelId) return;
    final before = _mine;
    final end = _end;
    _end = null;
    _showAsks(view.asks);
    final mine = view.mine;
    if (mine != null && _asking != null) {
      // This came before the answer to the question.
      _agreed[mine.id] ??= _asking!;
    }
    final agreed = mine == null ? null : _agreed[mine.id];
    if (mine == null || agreed == null) {
      // They never said yes to that, or are on their way out.
      if (mine != null) _leave(mine.id);
      _mine = null;
      if (isAside) {
        _stop(switch (end) {
          AsideEnd.alone => AsideNote.alone,
          AsideEnd.removed => AsideNote.removed,
          AsideEnd.nobodyCame || null => AsideNote.broke,
        });
      } else if (before != null && end != null) {
        _setNote(
          end == AsideEnd.removed ? AsideNote.removed : AsideNote.nobodyCame,
        );
        _news.add((words: _note!.words, hasSound: false));
      }
      return notifyListeners();
    }
    _mine = mine;
    final now = mine.inside.intersection(agreed);
    if (now.isEmpty) {
      if (isAside) {
        _leave(mine.id);
        _mine = null;
        _stop(AsideNote.broke);
      }
      return notifyListeners();
    }
    final old = isAside ? people : null;
    if (old == null || !setEquals(old, now)) {
      unawaited(_calls.stepAside(now));
      _tell(old, now);
    }
    notifyListeners();
  }

  void _tell(Set<String>? old, Set<String> now) {
    if (old == null) {
      final names = namesOf(now);
      _news.add((
        words: 'You stepped aside with $names. The call does not hear you',
        hasSound: true,
      ));
      return;
    }
    for (final id in now.difference(old)) {
      _news.add((words: '${nameOf(id)} came along', hasSound: false));
    }
    for (final id in old.difference(now)) {
      _news.add((
        words: '${nameOf(id)} went back to the call',
        hasSound: false,
      ));
    }
  }

  /// Such as "Bo, Cy and Dee".
  String namesOf(Set<String> ids) {
    final names = [for (final id in ids) nameOf(id)]..sort();
    if (names.length < 2) return names.join();
    return '${names.take(names.length - 1).join(', ')} and ${names.last}';
  }

  /// Ends it without the person having said so, which leaves them muted.
  void _stop(AsideNote why) {
    _goBack(wentBack: false);
    _setNote(why);
    _news.add((words: '${why.words}. You are muted', hasSound: true));
  }

  void _break() {
    final mine = _mine;
    _mine = null;
    if (mine != null) _leave(mine.id);
    _stop(AsideNote.broke);
    notifyListeners();
  }

  void _showAsks(List<AsideAsk> asks) {
    final known = {for (final ask in _asks) ask.id};
    final open = [
      for (final ask in asks)
        if (!_answered.contains(ask.id)) ask,
    ];
    if (!_isKnown) {
      // Or the other one would wait in vain.
      for (final ask in open) {
        unawaited(answer(ask, yes: false));
      }
      return;
    }
    _asks = open;
    for (final ask in open) {
      _askEnds[ask.id] ??= Timer(Duration(seconds: ask.secondsLeft), () {
        _askEnds.remove(ask.id);
        _asks = [
          for (final one in _asks)
            if (one.id != ask.id) one,
        ];
        notifyListeners();
      });
      if (known.contains(ask.id)) continue;
      _news.add((
        words: '${nameOf(ask.by)} asks you to step aside',
        hasSound: true,
      ));
    }
    final ids = {for (final ask in open) ask.id};
    _askEnds.removeWhere((id, timer) {
      if (ids.contains(id)) return false;
      timer.cancel();
      return true;
    });
  }

  /// To call when there is a new connection to the server, which sends nothing again.
  void reconnected() => unawaited(_load());

  Future<void> _load() async {
    final channelId = _channelId;
    if (channelId == null || !_session.callHasAside) return;
    try {
      final view = await _api.aside(channelId);
      if (channelId == _channelId) onView(channelId, view);
    } on ApiException {
      // If nobody hears them, it ends by itself.
    }
  }

  // What happens to the call

  void _onCall() {
    final state = _calls.state.value;
    final aside = state.aside;
    if (!state.isMuted && (_note?.leavesMuted ?? false)) _setNote(null);
    if (aside == null || _channelId == null || aside.isReady) {
      _patience?.cancel();
      _patience = null;
    } else {
      _patience ??= Timer(patience, _break);
    }
    if (aside?.problem != null && _mine != null) return _break();
    _update();
  }

  void _update() {
    final channelId = _isInCall ? _session.callChannel?.id : null;
    if (channelId != _channelId) {
      _forgetAll();
      _channelId = channelId;
    }
    notifyListeners();
  }

  void _forgetAll() {
    _patience?.cancel();
    _noteEnds?.cancel();
    for (final timer in _askEnds.values) {
      timer.cancel();
    }
    _patience = _noteEnds = null;
    _askEnds.clear();
    _asks = const [];
    _answered.clear();
    _agreed.clear();
    _leaving.clear();
    _mine = null;
    _asking = null;
    _end = null;
    _note = null;
    _problem = null;
    _notAsked = const {};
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
    unawaited(_news.close());
    super.dispose();
  }
}
