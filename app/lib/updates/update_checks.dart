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

/// Looks for a new version when the app starts, only for people who said yes.
class UpdateChecks extends ChangeNotifier {
  UpdateChecks(
    this._settings, {
    this._source = const GitHubReleases(),
    this._now = DateTime.now,
  });

  static const _isOnName = 'updates.checkAtStart';
  static const _lastName = 'updates.lastCheck';
  static const _pause = Duration(days: 1);

  final Settings _settings;
  final ReleaseSource _source;
  final DateTime Function() _now;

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

  /// Asks GitHub, unless the person did not say yes or it did so within a day.
  Future<void> start() async {
    if (isOn != true) return;
    final now = _now();
    final last = _settings.choice<int>(_lastName);
    if (last != null) {
      final since = now.difference(DateTime.fromMillisecondsSinceEpoch(last));
      // A time in the future means that the clock was wrong.
      if (!since.isNegative && since < _pause) return;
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
  Future<void> look({AppVersion? downTo}) async {
    final releases = await _source.fetch(downTo: downTo);
    found = newerThan((await loadPatchNotes()).first.version, releases);
    latest = releases;
    notifyListeners();
  }

  void dismiss() {
    hasNews = false;
    notifyListeners();
  }
}
