import 'dart:async';

import '../call/call_service.dart';
import '../soundboard/soundboard.dart';
import '../state/session.dart';
import '../state/settings.dart';

/// What the person can let something other than their own hands do. Each has a switch.
enum Permit {
  close('Mute, deafen and leave'),
  join('Join a channel, muted'),

  /// Others hear them, so this starts off.
  sounds('Play and stop sounds', startsOn: false),
  unmute(
    'Unmute me',
    warning: 'Others hear you without a press from you',
    startsOn: false,
  ),
  joinOpen(
    'Join with an open microphone',
    warning: 'Others hear you as soon as it joins',
    startsOn: false,
  ),
  cover('Cover what you share with the pause card'),
  uncover(
    'Take the pause card away',
    warning: 'Viewers see your screen again',
    startsOn: false,
  );

  const Permit(this.title, {this.warning, this.startsOn = true});

  final String title;
  final String? warning;
  final bool startsOn;
}

/// Everything that another program can ask of Null9. The list is short on purpose: nothing
/// that starts a share or a camera, and nothing about messages, settings or other people.
enum Command {
  mute('mute', 'Mute', Permit.close),
  unmute('unmute', 'Unmute', Permit.unmute),
  deafen('deafen', 'Deafen', Permit.close),
  undeafen('undeafen', 'Undeafen', Permit.close),
  leave('leave', 'Leave the call', Permit.close),
  join('join', 'Join, muted', Permit.join),
  joinOpen('join-open', 'Join, not muted', Permit.joinOpen),

  /// With the name `stop`, it stops the sound that plays.
  sound('sound', 'Play a sound', Permit.sounds),

  /// Both for a share in a call and for a stream.
  cover('cover', 'Put up the pause card', Permit.cover),
  uncover('uncover', 'Take the pause card away', Permit.uncover),

  /// Whether the person is in a call, muted and covered, and nothing else.
  state('state', 'Whether you are in a call, muted and covered', null);

  const Command(this.word, this.title, this.permit);

  /// As it is typed.
  final String word;
  final String title;

  /// Null for what every program may ask that the person let in.
  final Permit? permit;

  /// Whether it is about one channel or sound, which has to be named.
  bool get hasName => switch (this) {
    join || joinOpen || sound => true,
    _ => false,
  };

  static Command? fromWord(String word) =>
      values.where((command) => command.word == word).firstOrNull;
}

/// What came of a [Command].
sealed class CommandResult {
  const CommandResult();
}

class CommandDone extends CommandResult {
  const CommandDone(this.deed, {this.isNews = true});

  /// What was done, to go after a name, such as "muted you".
  final String deed;

  /// Whether anything changed.
  final bool isNews;
}

/// An answer to [Command.state].
class CommandAnswer extends CommandResult {
  const CommandAnswer(this.text);

  final String text;
}

class CommandRefused extends CommandResult {
  const CommandRefused(this.why);

  /// Only for the person. Whoever asked may not learn it: the names of channels could be
  /// found out by trying them.
  final String why;
}

/// Does what a [Command] asks, with the limits that the buttons have too. Whether whoever
/// asks may do it is checked before.
class CommandRunner {
  CommandRunner(this._session, this._board, this._settings);

  final Session _session;

  /// Null where Null9 can't play sounds into a call.
  final Soundboard? _board;
  final Settings _settings;
  bool _isJoining = false;

  /// A refusal to join always takes as long as this, or longer if the server is slow. A
  /// channel that the server was asked about would stand out otherwise.
  static const refusalTime = Duration(seconds: 1);

  /// How long viewers can take to get the pause card before the answer is that they may
  /// still see the screen.
  static const coverTime = Duration(seconds: 2);

  static const _noCall = CommandRefused('you are in no call');

  CallService get _calls => _session.calls;

  /// Nothing while this person is a guest in a call on another server.
  CallState get _state => _session.callState.value;
  bool get _maySpeak =>
      _state.maySpeak && !(_session.callChannel?.isMutedHere ?? false);

  /// Nothing opens the microphone unless the person allowed that with [mayUnmute].
  Future<CommandResult> run(
    Command command, {
    String name = '',
    required bool mayUnmute,
  }) async {
    try {
      return await switch (command) {
        Command.mute => _mute(),
        Command.unmute => _unmute(),
        Command.deafen => _deafen(),
        Command.undeafen => _undeafen(staysMuted: !mayUnmute),
        Command.leave => _leave(),
        Command.join => _join(name, isMuted: true),
        Command.joinOpen => _join(name, isMuted: false),
        Command.sound => _sound(name),
        Command.cover => _cover(),
        Command.uncover => _uncover(),
        Command.state => CommandAnswer(_words),
      };
    } on CallException catch (error) {
      return CommandRefused(error.message);
    }
  }

  String get _words => [
    ...switch (_state.phase) {
      CallPhase.idle || CallPhase.joining => const ['no-call'],
      _ => ['in-call', if (_state.isMuted || !_maySpeak) 'muted'],
    },
    if (_session.pauseCard.covering.isDone) 'covered',
  ].join(' ');

  bool get _hasCall => _state.phase != CallPhase.idle;

  Future<CommandResult> _mute() async {
    if (!_hasCall) return _noCall;
    // A check of the sound mutes too, and would open the microphone again after it.
    final isNews = !_state.isMuted || _state.opensAfterCheck;
    if (isNews) await _calls.setMuted(true);
    return CommandDone('muted you', isNews: isNews);
  }

  Future<CommandResult> _unmute() async {
    if (!_hasCall) return _noCall;
    if (!_maySpeak) return const CommandRefused('you may not speak there');
    final isNews = _state.isMuted;
    // Nobody means to talk to people they can't hear.
    if (_state.isDeafened) await _calls.setDeafened(false, staysMuted: true);
    if (isNews) await _calls.setMuted(false);
    return CommandDone('unmuted you', isNews: isNews);
  }

  Future<CommandResult> _deafen() async {
    if (!_hasCall) return _noCall;
    final isNews = !_state.isDeafened;
    if (isNews) await _calls.setDeafened(true);
    return CommandDone('deafened you', isNews: isNews);
  }

  Future<CommandResult> _undeafen({required bool staysMuted}) async {
    if (!_hasCall) return _noCall;
    final isNews = _state.isDeafened;
    if (isNews) await _calls.setDeafened(false, staysMuted: staysMuted);
    return CommandDone('undeafened you', isNews: isNews);
  }

  Future<CommandResult> _leave() async {
    if (_session.callChannel == null && !_hasCall) return _noCall;
    await _session.leaveCall();
    return const CommandDone('took you out of the call');
  }

  Future<CommandResult> _join(String name, {required bool isMuted}) async {
    final slowest = Completer<void>();
    final timer = Timer(refusalTime, slowest.complete);
    final result = await _tryJoin(name, isMuted: isMuted);
    if (result is CommandRefused) await slowest.future;
    timer.cancel();
    return result;
  }

  Future<CommandResult> _tryJoin(String name, {required bool isMuted}) async {
    if (_isJoining) return const CommandRefused('it was still joining');
    final found = _session.joinableNamed(name);
    if (found.length > 1) {
      return CommandRefused('several channels are called $name');
    }
    final channel = found.singleOrNull;
    if (channel == null) {
      return CommandRefused('there is no $name that you can join');
    }
    final done = CommandDone('joined ${channel.name}');
    if (_session.callChannel?.id == channel.id || _session.isJoining(channel)) {
      return CommandDone(done.deed, isNews: false);
    }
    // A press would ask first.
    if (_state.shares.any((share) => share.isMine)) {
      return const CommandRefused('you share your screen');
    }
    _isJoining = true;
    try {
      await _session.joinCall(channel, isMuted: isMuted);
    } finally {
      _isJoining = false;
    }
    return _session.callChannel?.id == channel.id && _hasCall
        ? done
        : CommandRefused(
            _session.callNotice ?? 'joining ${channel.name} did not work',
          );
  }

  Future<CommandResult> _cover() async {
    final card = _session.pauseCard;
    if (!card.canCover) {
      return const CommandRefused('you share nothing that it can cover');
    }
    final isNews = !card.covering.isDone;
    if (!card.covering.isOn) unawaited(card.cover(_settings));
    if (!await card.whenDone(coverTime)) {
      return const CommandRefused('viewers may still see your screen');
    }
    return CommandDone('put up your pause card', isNews: isNews);
  }

  CommandResult _uncover() {
    final card = _session.pauseCard;
    final isNews = card.covering.isOn;
    if (isNews && !card.canUncover) {
      return const CommandRefused(
        'you have to look at the frame around your part of the screen first',
      );
    }
    card.uncover();
    return CommandDone('took your pause card away', isNews: isNews);
  }

  Future<CommandResult> _sound(String name) async {
    final board = _board;
    final wanted = name.trim().toLowerCase();
    if (wanted == 'stop') {
      final isNews = board?.playing != null;
      if (isNews) await board!.stop();
      return CommandDone('stopped your sound', isNews: isNews);
    }
    final sound = board?.sounds
        .where((sound) => sound.name.trim().toLowerCase() == wanted)
        .firstOrNull;
    if (board == null || sound == null) {
      return CommandRefused('you have no sound called $name');
    }
    if (_state.phase != CallPhase.inCall) return _noCall;
    if (!_maySpeak) return const CommandRefused('you may not speak there');
    // A press on the one that plays would only stop it.
    if (board.playing?.id == sound.id) await board.stop();
    await board.press(sound);
    return CommandDone('played ${sound.name}');
  }
}
