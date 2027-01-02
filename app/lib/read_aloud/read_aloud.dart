import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:speech/speech.dart';

import '../api/models.dart' show SharedFile, stickerNameOf;
import '../call/call_service.dart';
import '../direct/direct_messages.dart';
import '../sounds/join_sounds.dart' show louder;
import '../sounds/sound_player.dart';
import '../state/app_model.dart';
import '../state/session.dart';
import 'read_aloud_choices.dart';
import 'spoken_text.dart';

/// Reads new messages in the channels that a person picked to them, one after the other.
/// Private messages only if they chose that too, and never in streamer mode.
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
    _app.streamerMode.addListener(_onSettings);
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

  /// Making the sound of one message takes about a second at most, but the first one after a
  /// start can take longer. What is late is left out, and the next one finds the voice ready.
  static const _longestWork = Duration(seconds: 15);

  Session? _session;
  List<StreamSubscription<void>> _listening = const [];

  /// Private conversations, while they are read.
  DirectMessages? _direct;
  StreamSubscription<void>? _listeningDirect;
  final _waiting = <_News>[];
  _Reading? _reading;
  bool _isRunning = false;
  bool _isDisposed = false;

  /// Who was read last, and when that ended.
  ({String placeId, String authorId, DateTime at})? _last;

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
        session.deletions.listen((id) => _drop((news) => news.messageId == id)),
        session.lostChannels.listen(
          (id) => _drop((news) => news.placeId == id),
        ),
      ],
    ];
    _useDirect();
  }

  /// Follows private conversations only while they may be read.
  void _useDirect() {
    final reads =
        choices.isOn && choices.readsPrivate && !_app.streamerMode.isOn;
    final direct = reads ? _session?.direct : null;
    if (direct == _direct) return;
    unawaited(_listeningDirect?.cancel());
    _direct?.removeListener(_onChats);
    _direct = direct;
    _listeningDirect = direct?.arrivals.listen(_onDirectArrival);
    direct?.addListener(_onChats);
    _drop((news) => news.chat != null);
  }

  /// Forgets what came from conversations that are gone or may not be read any more.
  void _onChats() {
    final chats = _direct?.chats ?? const [];
    _drop(
      (news) =>
          news.chat != null &&
          !(chats.contains(news.chat) && _mayRead(news.chat!)),
    );
  }

  /// Someone new could write anything, so a request is not read before it is accepted.
  static bool _mayRead(DirectChat chat) =>
      chat.state == DirectState.open && chat.notifies;

  void _onSettings() {
    _useDirect();
    if (!choices.isOn) return stop();
    _drop((news) => news.chat == null && !choices.reads(news.placeId));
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
    final ArrivedMessage(:channel, :message) = arrival;
    if (!choices.isOn ||
        !choices.reads(channel.id) ||
        // A thread's replies are not in the channel's own list.
        message.threadRootId != null) {
      return;
    }
    _add(
      _News(
        placeId: channel.id,
        place: spokenName(channel.name),
        messageId: message.id,
        number: message.seq,
        authorId: message.authorId,
        author: spokenName(message.authorName),
        body: spokenText(
          message.words,
          (id) => _session?.nameOf(id, serverId: arrival.serverId),
        ),
        files: message.files.length,
        sticker: _stickerIn(message.files),
        at: message.createdAt,
      ),
    );
  }

  void _onDirectArrival(DirectArrival arrival) {
    final DirectArrival(:chat, :message) = arrival;
    final session = _session!;
    if (!_mayRead(chat) ||
        (session.whisperChoices?.blocked.contains(message.authorId) ?? false)) {
      return;
    }
    String? nameOf(String id) =>
        chat.others.where((one) => one.id == id).firstOrNull?.name ??
        session.currentNameOf(id);
    final name = spokenName(chat.name);
    _add(
      _News(
        placeId: 'private ${chat.key}',
        place: !chat.isGroup
            ? 'private'
            : name.isEmpty
            ? 'a private group'
            : 'the private group $name',
        chat: chat,
        messageId: message.id,
        number: message.number,
        authorId: message.authorId,
        author: spokenName(nameOf(message.authorId) ?? 'Someone'),
        body: spokenText(message.body, nameOf),
        files: message.files.length,
        sticker: _stickerIn(message.files),
        at: message.at,
      ),
    );
  }

  static String? _stickerIn(List<SharedFile> files) => switch (files) {
    [final file] when file.sticker != null => spokenName(
      stickerNameOf(file.name),
    ),
    _ => null,
  };

  void _add(_News news) {
    // They asked for silence.
    if (_calls.state.value.isDeafened ||
        _isOld(news) ||
        // The server repeats messages after a new connection.
        news.number <= (_newest[news.placeId] ?? 0)) {
      return;
    }
    _newest[news.placeId] = news.number;
    _waiting.add(news);
    if (!_isRunning) unawaited(_run());
  }

  /// The newest message that was taken, by channel or conversation.
  final _newest = <String, int>{};

  bool _isOld(_News news) => _now().difference(news.at) > fresh;

  void _drop(bool Function(_News news) test) {
    _waiting.removeWhere(test);
    if (_reading case final reading? when reading.news.any(test)) {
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
        final (all, text) = _next();
        if (text == null) continue;
        final reading = _begin(all);
        try {
          await _speak(reading, text);
        } finally {
          _finish(reading);
        }
        if (_problem == SpeechProblem.noVoice) _waiting.clear();
        final last = all.last;
        _last = all.length > 1
            ? null
            : (placeId: last.placeId, authorId: last.authorId, at: _now());
      }
    } finally {
      _isRunning = false;
    }
  }

  _Reading _begin(List<_News> news) {
    final reading = _reading = _Reading(news);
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
  (List<_News>, String?) _next() {
    final old = _waiting.where(_isOld).length;
    if (_waiting.length > mostWaiting || old > 0) {
      final all = [..._waiting];
      _waiting.clear();
      final places = {for (final news in all) news.placeId};
      final many = all.length == 1
          ? 'A new message'
          : '${all.length} new messages';
      final first = all.first;
      if (places.length == 1) return (all, '$many in ${first.place}');
      return (
        all,
        all.every((news) => news.chat == null)
            ? '$many in ${places.length} channels'
            : '$many in ${places.length} places',
      );
    }
    final news = _waiting.removeAt(0);
    return ([news], _textOf(news));
  }

  String? _textOf(_News news) {
    final body = news.body;
    final sent = switch (news.files) {
      1 when news.sticker != null => 'sent the sticker ${news.sticker}',
      0 => null,
      1 => 'sent a file',
      final files => 'sent $files files',
    };
    if (body.isEmpty && sent == null) return null;
    final last = _last;
    final goesOn =
        last != null &&
        last.placeId == news.placeId &&
        last.authorId == news.authorId &&
        _now().difference(last.at) < _sameTalk;
    if (goesOn) return body.isEmpty ? 'Also $sent' : body;
    final who = '${news.author} in ${news.place}';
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
      _setProblem(switch (error) {
        SpeechProblem() => error,
        TimeoutException() => SpeechProblem.tooSlow,
        _ => SpeechProblem.failed,
      });
      return;
    }
    // Trying the voice is asked for, so it doesn't wait.
    final waits = reading.news.isNotEmpty;
    var at = 0;
    while (at < sound.length && !reading.isOver) {
      if (waits) await _untilQuiet(() => reading.isOver);
      if (reading.isOver) return;
      final start = _now();
      reading.isInterrupted = false;
      final playback = reading.playback = _player.start(
        louder(Int16List.sublistView(sound, at), choices.volume),
        name: 'Messages',
        speakerId: _app.voice.speakerForSounds,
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
    _app.streamerMode.removeListener(_onSettings);
    _calls.state.removeListener(_onCall);
    for (final subscription in _listening) {
      unawaited(subscription.cancel());
    }
    unawaited(_listeningDirect?.cancel());
    _direct?.removeListener(_onChats);
    stop();
    super.dispose();
  }
}

/// A message that arrived, in the words that a voice says.
class _News {
  const _News({
    required this.placeId,
    required this.place,
    required this.messageId,
    required this.number,
    required this.authorId,
    required this.author,
    required this.body,
    required this.files,
    required this.sticker,
    required this.at,
    this.chat,
  });

  /// The channel or conversation.
  final String placeId;
  final String place;

  /// Null in a channel.
  final DirectChat? chat;
  final String messageId;
  final int number;
  final String authorId;
  final String author;
  final String body;
  final int files;

  /// The name of a sticker that came alone.
  final String? sticker;
  final DateTime at;
}

/// What the voice says now.
class _Reading {
  _Reading(this.news);

  /// Empty for the sentence that tries the voice.
  final List<_News> news;
  SoundPlayback? playback;
  bool isOver = false;
  bool isInterrupted = false;

  /// Goes on later.
  void interrupt() {
    if (news.isEmpty) return;
    isInterrupted = true;
    playback?.stop();
  }

  void end() {
    isOver = true;
    playback?.stop();
  }
}
