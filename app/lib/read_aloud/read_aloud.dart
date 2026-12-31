import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:speech/speech.dart';

import '../call/call_service.dart';
import '../sounds/join_sounds.dart' show louder;
import '../sounds/sound_player.dart';
import '../state/app_model.dart';
import '../state/session.dart';
import 'read_aloud_choices.dart';
import 'spoken_text.dart';

/// Reads new messages in the channels that a person picked to them, one after the other.
///
/// The voice is made on this device and goes to the speaker, as [SoundPlayer] does it. It is
/// never handed to a call, a share, a stream or a recording.
class ReadAloud extends ChangeNotifier {
  ReadAloud({
    required this._app,
    required this.maker,
    required this._player,
    this._now = DateTime.now,
  }) : choices = ReadAloudChoices(_app.settings) {
    _app.addListener(_onApp);
    _app.settings.addListener(_onSettings);
    _calls.state.addListener(_onCall);
    _onApp();
  }

  final AppModel _app;
  final SpeechMaker maker;
  final SoundPlayer _player;
  final DateTime Function() _now;
  final ReadAloudChoices choices;

  /// Older messages are no news any more. The server also sends what was missed after a lost
  /// connection.
  static const fresh = Duration(minutes: 2);

  /// How long nobody in the call may have talked before the voice begins.
  static const quiet = Duration(milliseconds: 700);

  /// After an interruption, the voice repeats this much.
  static const _repeated = Duration(milliseconds: 500);

  /// With more than this many waiting, it only says how many there are.
  static const mostWaiting = 3;

  /// A name is not said again for this long, if the same person goes on.
  static const _sameTalk = Duration(seconds: 30);

  /// Making the sound of one message takes about a second at most.
  static const _longestWork = Duration(seconds: 15);

  Session? _session;
  List<StreamSubscription<void>> _listening = const [];
  final _waiting = <ArrivedMessage>[];
  _Reading? _reading;
  bool _isRunning = false;
  bool _isDisposed = false;

  /// Who was read last, and when that ended.
  ({String channelId, String authorId, DateTime at})? _last;

  /// Since when nobody else has talked. Null while someone does.
  DateTime? _quietSince = DateTime(0);

  /// Completes when there is something new to look at.
  var _change = Completer<void>();

  /// Why the last message could not be read. Null if it was.
  SpeechProblem? get problem => _problem;
  SpeechProblem? _problem;

  bool get isReading => _reading != null;

  CallService get _calls => _app.voice.calls;

  void _onApp() {
    final session = _app.session;
    if (session == _session) return;
    for (final subscription in _listening) {
      unawaited(subscription.cancel());
    }
    _session = session;
    _last = null;
    stop();
    _listening = [
      if (session != null) ...[
        session.arrivals.listen(_onArrival),
        session.deletions.listen(
          (id) => _drop((arrival) => arrival.message.id == id),
        ),
        session.lostChannels.listen(
          (id) => _drop((arrival) => arrival.channel.id == id),
        ),
      ],
    ];
  }

  void _onSettings() {
    if (!choices.isOn) return stop();
    _drop((arrival) => !choices.reads(arrival.channel.id));
  }

  void _onCall() {
    final state = _calls.state.value;
    if (state.isDeafened) return stop();
    // While the voice speaks, the person's own microphone may pick it up.
    final isTalking = state.people.any(
      (person) =>
          person.isTalking &&
          (person.isMe ? _reading?.playback == null : person.volume > 0),
    );
    if (isTalking) {
      _quietSince = null;
      _reading?.interrupt();
    } else if (_quietSince == null) {
      _quietSince = _now();
      _tell();
    }
  }

  void _onArrival(ArrivedMessage arrival) {
    if (!choices.isOn ||
        !choices.reads(arrival.channel.id) ||
        // A thread's replies are not in the channel's own list.
        arrival.message.threadRootId != null ||
        // They asked for silence.
        _calls.state.value.isDeafened ||
        _isOld(arrival) ||
        // The server repeats messages after a new connection.
        _waiting.any((other) => other.message.id == arrival.message.id) ||
        !_isNews(arrival)) {
      return;
    }
    _waiting.add(arrival);
    if (!_isRunning) unawaited(_run());
  }

  /// The newest message that was taken, by channel.
  final _newest = <String, int>{};

  bool _isNews(ArrivedMessage arrival) {
    final seq = arrival.message.seq;
    if (seq <= (_newest[arrival.channel.id] ?? 0)) return false;
    _newest[arrival.channel.id] = seq;
    return true;
  }

  bool _isOld(ArrivedMessage arrival) =>
      _now().difference(arrival.message.createdAt) > fresh;

  void _drop(bool Function(ArrivedMessage arrival) test) {
    _waiting.removeWhere(test);
    if (_reading case final reading? when reading.arrivals.any(test)) {
      reading.end();
      _tell();
    }
  }

  /// Ends the message that is being read, and goes on with the next one.
  void skip() {
    _reading?.end();
    _tell();
  }

  /// Ends the message that is being read, and forgets the others.
  void stop() {
    _waiting.clear();
    skip();
  }

  /// Turns the reading on or off, for a key.
  void toggle() {
    if (choices.isOffered) choices.isOn = !choices.isOn;
  }

  /// Reads a sentence to try the voice, also while it is off or someone talks.
  Future<void> tryVoice() async {
    stop();
    final reading = _begin(const []);
    try {
      await _speak(reading, 'This is how Null9 reads your messages.');
    } finally {
      _finish(reading);
      if (_waiting.isNotEmpty && !_isRunning) unawaited(_run());
    }
  }

  void _tell() {
    if (!_change.isCompleted) _change.complete();
    _change = Completer();
  }

  /// Waits until nobody in the call talks. Ends early when [isOver] says so.
  Future<void> _untilQuiet(bool Function() isOver) async {
    while (!isOver()) {
      final since = _quietSince;
      final left = since == null ? null : quiet - _now().difference(since);
      if (left != null && left <= Duration.zero) return;
      final change = _change.future;
      if (left == null) {
        await change;
      } else {
        await Future.any([change, Future<void>.delayed(left)]);
      }
    }
  }

  Future<void> _run() async {
    _isRunning = true;
    try {
      while (_waiting.isNotEmpty) {
        await _untilQuiet(() => _waiting.isEmpty);
        // The sentence for trying the voice.
        while (_reading != null) {
          await _change.future;
        }
        if (_waiting.isEmpty) break;
        final (arrivals, text) = _next();
        if (text == null) continue;
        final reading = _begin(arrivals);
        try {
          await _speak(reading, text);
        } finally {
          _finish(reading);
        }
        if (_problem == SpeechProblem.noVoice) _waiting.clear();
        final last = arrivals.last;
        _last = arrivals.length > 1
            ? null
            : (
                channelId: last.channel.id,
                authorId: last.message.authorId,
                at: _now(),
              );
      }
    } finally {
      _isRunning = false;
    }
  }

  _Reading _begin(List<ArrivedMessage> arrivals) {
    final reading = _reading = _Reading(arrivals);
    if (!_isDisposed) notifyListeners();
    return reading;
  }

  void _finish(_Reading reading) {
    if (!identical(_reading, reading)) return;
    _reading = null;
    _tell();
    if (!_isDisposed) notifyListeners();
  }

  /// Takes what comes next, and says what to read for it. Null if that is nothing.
  (List<ArrivedMessage>, String?) _next() {
    final old = _waiting.where(_isOld).length;
    if (_waiting.length > mostWaiting || old > 0) {
      final all = [..._waiting];
      _waiting.clear();
      final channels = {for (final one in all) one.channel.id};
      final place = channels.length == 1
          ? spokenName(all.first.channel.name)
          : '${channels.length} channels';
      return (
        all,
        all.length == 1
            ? 'A new message in $place'
            : '${all.length} new messages in $place',
      );
    }
    final arrival = _waiting.removeAt(0);
    return ([arrival], _textOf(arrival));
  }

  String? _textOf(ArrivedMessage arrival) {
    final message = arrival.message;
    final body = spokenText(
      message.words,
      (id) => _session?.nameOf(id, serverId: arrival.serverId),
    );
    final files = message.files.length;
    final sent = switch (files) {
      0 => null,
      1 => 'sent a file',
      _ => 'sent $files files',
    };
    if (body.isEmpty && sent == null) return null;
    final author = spokenName(message.authorName);
    final last = _last;
    final goesOn =
        last != null &&
        last.channelId == arrival.channel.id &&
        last.authorId == message.authorId &&
        _now().difference(last.at) < _sameTalk;
    if (goesOn) return body.isEmpty ? 'Also $sent' : body;
    final who = '$author in ${spokenName(arrival.channel.name)}';
    if (body.isEmpty) return '$who $sent';
    return sent == null ? '$who: $body' : '$who $sent: $body';
  }

  Future<void> _speak(_Reading reading, String text) async {
    final Int16List sound;
    try {
      sound = await maker
          .speak(text, voiceId: choices.voiceId, speed: choices.speed)
          .timeout(_longestWork);
      _setProblem(null);
    } on Object catch (error) {
      // The error could quote the text, so it goes nowhere.
      _setProblem(error is SpeechProblem ? error : SpeechProblem.failed);
      return;
    }
    // Trying the voice is asked for, so it doesn't wait.
    final waits = reading.arrivals.isNotEmpty;
    var at = 0;
    while (at < sound.length && !reading.isOver) {
      if (waits) await _untilQuiet(() => reading.isOver);
      if (reading.isOver) return;
      final start = _now();
      reading.isInterrupted = false;
      final playback = reading.playback = _player.start(
        louder(Int16List.sublistView(sound, at), choices.volume),
        name: 'Messages',
        speakerId: _app.voice.settings.speakerId,
      );
      await playback.done;
      reading.playback = null;
      if (!reading.isInterrupted) return;
      final heard = _now().difference(start) - _repeated;
      at += max(0, heard.inMilliseconds) * speechRate ~/ 1000;
    }
  }

  void _setProblem(SpeechProblem? problem) {
    if (problem == _problem || _isDisposed) return;
    _problem = problem;
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _app.removeListener(_onApp);
    _app.settings.removeListener(_onSettings);
    _calls.state.removeListener(_onCall);
    for (final subscription in _listening) {
      unawaited(subscription.cancel());
    }
    stop();
    super.dispose();
  }
}

/// What the voice says now.
class _Reading {
  _Reading(this.arrivals);

  /// Empty for the sentence that tries the voice.
  final List<ArrivedMessage> arrivals;
  SoundPlayback? playback;
  bool isOver = false;
  bool isInterrupted = false;

  /// Goes on later.
  void interrupt() {
    if (arrivals.isEmpty) return;
    isInterrupted = true;
    playback?.stop();
  }

  void end() {
    isOver = true;
    playback?.stop();
  }
}
