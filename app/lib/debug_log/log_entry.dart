import 'dart:ui' show AppLifecycleState;

import '../updates/release.dart';

/// One thing that the app writes down about itself, as `docs/debug-logs.md` describes.
///
/// Entries hold no text that comes from anywhere but our own code. So [values] may only have
/// numbers, yes or no, lengths of time, enums and [SafeText], and [write] refuses the rest.
abstract class LogEntry {
  const LogEntry();

  /// What happened, in our own fixed words.
  String get kind;

  /// Null values are left out.
  Map<String, Object?> get values => const {};

  /// Lines that go below the entry.
  Iterable<SafeText> get details => const [];

  /// The entry as it is kept, with the end of the line.
  String write(DateTime at) {
    final text = StringBuffer('${at.toUtc().toIso8601String()} $kind');
    for (final MapEntry(:key, :value) in values.entries) {
      if (value != null) text.write(' $key=${_show(value)}');
    }
    for (final line in details) {
      text.write('\n    $line');
    }
    return '$text\n';
  }

  static String _show(Object value) => switch (value) {
    final num number => '$number',
    final bool isSo => isSo ? 'yes' : 'no',
    final Duration time => '${time.inMilliseconds}ms',
    final Enum one => one.name,
    final SafeText text => '$text',
    _ => throw ArgumentError('A log entry cannot hold a ${value.runtimeType}'),
  };
}

/// Text that is made only of parts known to hold nothing private. Every way to make one is
/// in this file, so that a review of it covers them all.
final class SafeText {
  const SafeText._(this._text);

  /// Only the numbers of a version.
  SafeText.version(AppVersion version) : _text = '$version';

  /// The numbers of the system's version. The rest can name who built the system.
  factory SafeText.systemVersion(String text) => SafeText._(
    RegExp(r'\d{1,6}(?:\.\d{1,6}){1,3}|(?<=\(Build )\d{1,6}')
        .allMatches(text)
        .take(2)
        .map((match) => match[0]!)
        .join(' '),
  );

  /// The name of the class of [thing], which stands in some code.
  SafeText.typeOf(Object thing) : _text = '${thing.runtimeType}';

  /// A path of the server's interface, with a star for everything that is not one of its
  /// known words, such as an id. What follows a question mark is dropped.
  factory SafeText.path(String path) => SafeText._(
    path
        .split('?')
        .first
        .split('/')
        .map((part) => part.isEmpty || _words.contains(part) ? part : '*')
        .join('/'),
  );

  /// Words in the paths of `docs/server-api.md`. Add those of a new path here, or the log
  /// shows a star in their place.
  static const _words = {
    'about',
    'accept',
    'access',
    'accounts',
    'activity',
    'again',
    'answer',
    'api',
    'app',
    'approve',
    'ask',
    'attempts',
    'back',
    'backup',
    'badges',
    'banner',
    'banners',
    'bans',
    'bingo',
    'blocked',
    'blocks',
    'break',
    'buzzer-quiz',
    'call',
    'camera-stop',
    'card',
    'certificates',
    'channels',
    'choice',
    'chosen',
    'close',
    'commits',
    'confirm',
    'content',
    'conversations',
    'copy',
    'count',
    'counter',
    'counters',
    'deal',
    'decider',
    'decision',
    'decisions',
    'decline',
    'delete',
    'devices',
    'direct',
    'do-not-disturb',
    'done',
    'emoji',
    'end',
    'entries',
    'event-reminders',
    'events',
    'files',
    'follow',
    'forms',
    'four-in-a-row',
    'free-times',
    'game-vote',
    'friends',
    'game-master',
    'give-up',
    'group',
    'groups',
    'guess',
    'guest',
    'guest-passes',
    'hand',
    'hand-over',
    'has',
    'have',
    'health',
    'healthz',
    'hidden',
    'history',
    'in',
    'invites',
    'join',
    'join-sound',
    'join-sounds',
    'joined-lately',
    'judge',
    'key-packages',
    'knock',
    'knocks',
    'last-takeover',
    'leave',
    'let-in',
    'limits',
    'line',
    'live',
    'lockdown',
    'log',
    'logout',
    'look',
    'machines',
    'matches',
    'me',
    'members',
    'message',
    'messages',
    'move',
    'move-in',
    'mute',
    'next',
    'night',
    'notifications',
    'off',
    'open',
    'out',
    'overrides',
    'own-login',
    'owner',
    'parts',
    'pass',
    'pass-on',
    'password',
    'people',
    'pick',
    'pick-and-ban',
    'picks',
    'picture',
    'pictures',
    'pieces',
    'pin',
    'pins',
    'place',
    'place-roles',
    'player',
    'players',
    'points',
    'poke',
    'pokes',
    'poll',
    'post',
    'predictions',
    'press',
    'preview',
    'priority',
    'put-back',
    'question',
    'quiz',
    'reactions',
    'read',
    'readers',
    'ready',
    'ready-check',
    'ready-made-roles',
    'record',
    'recovery-codes',
    'register',
    'reminder',
    'removal',
    'remove',
    'reopen',
    'replace',
    'replies',
    'reports',
    'result',
    'roles',
    'rolls',
    'round',
    'round-over',
    'rounds',
    'search',
    'secret-roles',
    'security-keys',
    'seen',
    'sent',
    'servers',
    'sessions',
    'setup',
    'share',
    'share-voice',
    'sign-in',
    'sign-out',
    'signal',
    'sit-out',
    'sound-check',
    'sound-packs',
    'spacers',
    'spin',
    'start',
    'status',
    'stream-follows',
    'streams',
    'table',
    'take-back',
    'taken',
    'takeover',
    'tasks',
    'temporary',
    'themes',
    'threads',
    'tie',
    'timeouts',
    'tournaments',
    'turns',
    'two-factor',
    'update',
    'upload-test',
    'users',
    'v1',
    'verdict',
    'version',
    'vote',
    'votes',
    'waiting-list',
    'watch',
    'welcome',
    'wheel',
    'whisper',
    'whispers',
    'words',
  };

  /// The method of a request.
  factory SafeText.method(String method) => SafeText._(
    const {'GET', 'POST', 'PUT', 'PATCH', 'DELETE'}.contains(method)
        ? method
        : '*',
  );

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  /// The number that the server gave to a request, or null if it does not look like one.
  static SafeText? uuid(String? text) =>
      text != null && _uuid.hasMatch(text) ? SafeText._(text) : null;

  static const _mostLines = 30;

  static final _place = RegExp(
    r'^#\d+ +([\w$<>.\[\], ]+) '
    r'\(((?:package|dart):[\w./-]+(?::\d+){0,2})\)$',
  );

  /// The lines of [trace] that only name a place in our code or a library's.
  static List<SafeText> trace(StackTrace trace) => [
    for (final line in '$trace'.split('\n').take(200))
      if (_place.firstMatch(line.trimRight()) case final match?)
        SafeText._('${match[1]} (${match[2]})'),
  ].take(_mostLines).toList();

  final String _text;

  @override
  String toString() => _text;
}

enum LogSystem { windows, linux, android, other }

/// The first entry of each run.
class AppStarted extends LogEntry {
  const AppStarted({
    required this.version,
    required this.system,
    required this.systemVersion,
  });

  final AppVersion version;
  final LogSystem system;
  final String systemVersion;

  @override
  String get kind => 'app started';

  @override
  Map<String, Object?> get values => {
    'version': SafeText.version(version),
    'system': system,
    'system_version': SafeText.systemVersion(systemVersion),
  };
}

/// The app went out of sight, came back or closed. When a run has no [AppLifecycleState.detached]
/// at its end, something else ended it.
class AppStateChanged extends LogEntry {
  const AppStateChanged(this.state);
  final AppLifecycleState state;

  @override
  String get kind => 'app state';

  @override
  Map<String, Object?> get values => {'state': state};
}

/// An error that nothing caught. Its message is left out, because it can hold anything.
class Fault extends LogEntry {
  const Fault(this.error, this.trace, {this.times = 1});

  final Object error;
  final StackTrace? trace;

  /// How often it has happened in this run.
  final int times;

  @override
  String get kind => 'fault';

  @override
  Map<String, Object?> get values => {
    'type': SafeText.typeOf(error),
    'times': times == 1 ? null : times,
  };

  /// The first time says where it comes from.
  @override
  Iterable<SafeText> get details =>
      times == 1 && trace != null ? SafeText.trace(trace!) : const [];
}
