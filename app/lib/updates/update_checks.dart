import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../state/settings.dart';
import 'release.dart';
import 'release_source.dart';
import 'updater.dart';

/// The notes that come with the app, newest first, so they need no network. The
/// first entry is the installed version: a test keeps it equal to pubspec.yaml.
Future<List<Release>> loadPatchNotes() async =>
    parseChangelog(await rootBundle.loadString('CHANGELOG.md', cache: false));

List<Release> newerThan(AppVersion installed, List<Release> releases) => [
  for (final release in releases)
    if (release.version.compareTo(installed) > 0) release,
];

/// The stable version that someone who leaves the test versions can go back to, or null.
///
/// Never older than the newest one that came out before the [installed] test version was
/// built, which is in the notes that came with it. Otherwise someone who controls the
/// releases could lead people back to an old version with known holes.
AppVersion? oldestToGoBackTo(List<Release> installed) {
  if (!installed.first.version.isTest) return null;
  for (final release in installed) {
    if (!release.version.isTest && release.isReleased) return release.version;
  }
  return null;
}

/// Looks for a new version when the app starts, only for people who said yes.
class UpdateChecks extends ChangeNotifier {
  UpdateChecks(
    this._settings, {
    this._source = const GitHubReleases(),
    this._now = DateTime.now,
    this.packageManager,
  });

  static const _isOnName = 'updates.checkAtStart';
  static const _lastName = 'updates.lastCheck';
  static const _testsName = 'updates.testVersions';
  static const _pause = Duration(days: 1);
  static const _testPause = Duration(hours: 1);

  final Settings _settings;
  final ReleaseSource _source;
  final DateTime Function() _now;

  /// What updates this copy of Null9 in place of the app, such as "F-Droid". Then the app
  /// neither asks nor looks by itself.
  final String? packageManager;

  Updater? _updater;

  /// Installs updates. Null where the app can't update itself.
  Updater? get updater => _updater;
  set updater(Updater? updater) {
    _updater = updater;
    notifyListeners();
  }

  /// Whether to look when the app starts. Null until the person has answered.
  bool? get isOn => _settings.choice<bool>(_isOnName);
  set isOn(bool? isOn) {
    _settings.setChoice(_isOnName, isOn);
    notifyListeners();
  }

  /// Whether to offer test versions too. Until the person chooses, only a test version
  /// does, so nobody with a stable one gets them unasked.
  /// A package manager has a list of its own for each kind.
  bool getsTests(AppVersion installed) => packageManager == null
      ? _settings.choice<bool>(_testsName) ?? installed.isTest
      : installed.isTest;

  void chooseTests(bool getsTests) {
    _settings.setChoice(_testsName, getsTests);
    // They may be of the other kind.
    found = const [];
    latest = null;
    hasNews = false;
    notifyListeners();
  }

  /// The versions newer than this one that a check at start found, newest first.
  List<Release> found = const [];

  /// What the last check in this run of the app answered, also with versions that are not
  /// newer than the app. Null before one.
  List<Release>? latest;

  /// Whether to tell about [found] on every screen.
  bool hasNews = false;

  /// Keeps the answer, and looks at once after a yes.
  Future<void> answer(bool isOn) async {
    this.isOn = isOn;
    await start();
  }

  /// Asks GitHub, unless the person did not say yes or it did so a short
  /// while ago: a day, or an hour for test versions, which come out more often.
  Future<void> start() async {
    if (isOn != true || packageManager != null) return;
    final installed = (await loadPatchNotes()).first.version;
    final pause = getsTests(installed) ? _testPause : _pause;
    final now = _now();
    final last = _settings.choice<int>(_lastName);
    if (last != null) {
      final since = now.difference(DateTime.fromMillisecondsSinceEpoch(last));
      // A time in the future means that the clock was wrong.
      if (!since.isNegative && since < pause) return;
    }
    // Before the request, so that failures count towards the limit too.
    _settings.setChoice(_lastName, now.millisecondsSinceEpoch);
    try {
      await look();
    } on UpdateCheckException {
      // Nobody asked for this check just now. The Updates page can say why.
      return;
    }
    hasNews = found.isNotEmpty;
    notifyListeners();
  }

  /// Asks GitHub now, because the person wants to know. Throws an
  /// [UpdateCheckException] with the reason if that does not work out.
  ///
  /// [forTestServer] also puts test versions in [latest], for a server that gets them. It
  /// offers none for the app.
  Future<void> look({AppVersion? downTo, bool forTestServer = false}) async {
    final installed = (await loadPatchNotes()).first.version;
    final withTests = getsTests(installed);
    final releases = await _source.fetch(
      downTo: downTo,
      withTests: withTests || forTestServer,
    );
    // The person may have changed their mind meanwhile.
    if (withTests != getsTests(installed)) return;
    found = [
      for (final release in newerThan(installed, releases))
        if (withTests || !release.version.isTest) release,
    ];
    latest = releases;
    notifyListeners();
  }

  void dismiss() {
    hasNews = false;
    notifyListeners();
  }
}
