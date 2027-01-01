import '../api/models.dart';
import 'release.dart';

/// The version that a server runs. Only the people who run it can ask for it.
class ServerVersion {
  const ServerVersion(this.number, {required this.isReleased, this.update});

  factory ServerVersion.fromJson(Json json) {
    final number = AppVersion.tryParse(json['version'] as String);
    if (number == null) throw const FormatException('Not a version');
    return ServerVersion(
      number,
      isReleased: json['released'] as bool,
      update: switch (json['update']) {
        final Json update => ServerUpdate.fromJson(update),
        _ => null,
      },
    );
  }

  final AppVersion number;

  /// False for a build from before the release of [number], such as a test build.
  final bool isReleased;

  /// How updating it from the app stands. Null where that is off.
  final ServerUpdate? update;

  /// Whether it runs test versions, or gets them from the app. A build from before a
  /// release was made by hand from the newest code, as test versions are.
  bool get getsTests => update?.getsTests ?? (number.isTest || !isReleased);

  /// What came out after it, newest first and each version once.
  List<Release> newerIn(Iterable<Release> releases) {
    final newer = {
      for (final release in releases)
        if (isOlderThan(release.version)) release.version: release,
    };
    return newer.values.toList()
      ..sort((a, b) => b.version.compareTo(a.version));
  }

  bool isOlderThan(AppVersion release) {
    if (number.compareTo(release) < 0) return true;
    // Built by hand on the way to that version. It may have what a test version has, but
    // nobody can tell.
    return !isReleased &&
        number.major == release.major &&
        number.minor == release.minor &&
        number.patch == release.patch;
  }
}

enum ServerUpdateState { idle, working, done, failed }

/// What the helper beside the server last said about an update.
class ServerUpdate {
  const ServerUpdate({
    required this.getsTests,
    required this.state,
    this.detail = '',
    this.version,
    this.at = 0,
    this.changeSeconds = 0,
  });

  factory ServerUpdate.fromJson(Json json) => ServerUpdate(
    getsTests: json['channel'] == 'test',
    state: ServerUpdateState.values.byName(json['state'] as String),
    detail: json['detail'] as String,
    version: AppVersion.tryParse(json['version'] as String),
    at: json['at'] as int,
    changeSeconds: json['change_seconds'] as int? ?? 0,
  );

  /// Whether the host chose test versions. Nobody can change that in the app.
  final bool getsTests;
  final ServerUpdateState state;

  /// One word for the step or the reason. Only [says] may turn it into text.
  final String detail;
  final AppVersion? version;

  /// In seconds since 1970, by the server's clock.
  final int at;

  /// How long the change of the database took, when the version was tried on a copy.
  final int changeSeconds;

  bool isSameAs(ServerUpdate other) =>
      state == other.state && detail == other.detail && at == other.at;

  String get says => switch (state) {
    ServerUpdateState.idle => '',
    ServerUpdateState.working => switch (detail) {
      'looking' => 'Looking for the newest version…',
      'downloading' => 'Downloading $_name…',
      'checking' =>
        'Trying $_name on a copy of the database. The server goes on '
            'meanwhile…',
      'stopping' => 'Stopping the server…$_howLong',
      'backing-up' => 'Backing up the database…$_howLong',
      'installing' => 'Installing $_name…$_howLong',
      'starting' => 'Starting $_name…$_howLong',
      'going-back' => 'That did not work. Going back to the old version…',
      _ => 'Updating…',
    },
    ServerUpdateState.done => 'The server was updated to $_name.',
    ServerUpdateState.failed => switch (detail) {
      'nothing-newer' => 'The server already has the newest version.',
      'too-soon' =>
        'An update was tried a moment ago. Wait 10 minutes, then try again.',
      'download' =>
        'The server could not download the update. Nothing was changed. Try '
            'again later.',
      'not-trusted' =>
        'The update was not signed by Null9 or was damaged on the way, so it '
            'was not installed. Nothing was changed.',
      'database' =>
        'The server could not read its database, so it did not begin. Nothing '
            'was changed.',
      'space' =>
        'The server has too little free disk space for the update. Nothing was '
            'changed.',
      'check-failed' =>
        '$_name does not start with the data of this server, so it was not '
            'installed. The server never went away.',
      'check-space' =>
        'There is too little free disk space to try $_name on a copy of the '
            'database first. Nothing was changed. Make space, or press Update '
            'server again to go on without trying it.',
      'machine' =>
        'There is no ready-made update for the processor of this server. '
            'Update it by hand.',
      'database-version' =>
        'This update needs a newer database program, so it has to be done by '
            'hand. Nothing was changed.',
      'did-not-start' =>
        '$_name did not start on this server. The old version is back, with '
            'everything in it.',
      'interrupted' =>
        'The update was cut short. The old version is back, with everything '
            'in it.',
      'proxy' =>
        'The server was updated, but its web part did not start. Look at it '
            'on its machine.',
      'stuck' =>
        'The update failed, and so did going back. Look at the server on its '
            'machine. The backup is in deploy/backups.',
      _ =>
        'The update did not work, and the old version is still there. The '
            'helper’s log on the machine says more.',
    },
  };

  /// Said only where someone would wonder why it takes a while.
  String get _howLong => switch (changeSeconds) {
    < 10 => '',
    < 120 =>
      ' The change of the database took $changeSeconds seconds on a copy.',
    _ =>
      ' The change of the database took about ${(changeSeconds / 60).round()} '
          'minutes on a copy.',
  };

  String get _name => version == null ? 'the new version' : 'Null9 $version';
}
