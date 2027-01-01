import 'dart:io';

import 'package:flutter/foundation.dart';

import '../call/call_service.dart';
import '../debug_log/call_entries.dart';
import '../debug_log/debug_log.dart';
import 'release.dart';
import 'release_source.dart';
import 'update_download.dart';
import 'update_file.dart';
import 'update_installer.dart';

enum UpdatePhase { idle, downloading, ready, installing }

/// Downloads and installs an update, one press at a time.
class Updater extends ChangeNotifier {
  Updater({
    required this.installed,
    required this._download,
    required this._installer,
    required this._calls,
    required this._quit,
    this._beforeRestart,
    this._source = const GitHubReleases(),
  }) {
    _calls.addListener(notifyListeners);
  }

  final AppVersion installed;
  final UpdateDownload _download;
  final UpdateInstaller _installer;
  final ValueListenable<CallState> _calls;
  final Future<void> Function() _quit;

  /// Hears which version Null9 starts again as, without the person starting it.
  final void Function(AppVersion version)? _beforeRestart;
  final ReleaseSource _source;

  UpdatePhase phase = UpdatePhase.idle;

  /// How much of the file is here, from 0 to 1.
  double progress = 0;

  /// Why the last press did not work.
  String? problem;

  CheckedUpdate? _update;

  /// The version that is ready to install.
  AppVersion? get version => _update?.version;

  /// Android asks the person, closes the app and does not start it again.
  bool get isAndroid => _installer.system == UpdateSystem.android;

  /// An update must not cut off a call.
  bool get isInCall => _calls.value.phase != CallPhase.idle;

  /// With [backTo], a stable version from that one on may replace a newer test version.
  Future<void> download({bool withTests = false, AppVersion? backTo}) async {
    if (phase != UpdatePhase.idle) return;
    _enter(UpdatePhase.downloading);
    progress = 0;
    try {
      final releases = await _source.fetch(
        downTo: backTo ?? installed,
        withTests: withTests,
      );
      _update = await _download.fetch(
        [for (final release in releases) release.version],
        installed: installed,
        backTo: backTo,
        onProgress: _onProgress,
      );
      _enter(UpdatePhase.ready);
    } on UpdateCheckException catch (error) {
      _enter(UpdatePhase.idle, error.message);
    } on UpdateException catch (error) {
      _enter(UpdatePhase.idle, error.message);
    }
  }

  /// Installs what was downloaded and starts it in place of this version.
  Future<void> restart() async {
    final update = _update;
    if (phase != UpdatePhase.ready || update == null || isInCall) return;
    _enter(UpdatePhase.installing);
    // On Android the person starts it again.
    if (!isAndroid) _beforeRestart?.call(update.version);
    try {
      await _installer.install(update);
      // A call may have started meanwhile.
      if (isInCall) {
        _enter(UpdatePhase.ready);
        return;
      }
      if (await _installer.start(update)) {
        await _quit();
      } else {
        _enter(UpdatePhase.ready);
      }
    } on Exception catch (error) {
      debugPrint('Update install: ${error.runtimeType}');
      _update = null;
      try {
        await update.delete();
      } on FileSystemException {
        // The next start deletes it.
      }
      _enter(
        UpdatePhase.idle,
        error is UpdateException
            ? error.message
            : 'The update could not be installed.',
      );
    }
  }

  void _onProgress(double part) {
    // Hundreds of small steps would only keep the screen busy.
    if (part < 1 && part - progress < 0.01) return;
    progress = part;
    notifyListeners();
  }

  void _enter(UpdatePhase phase, [String? problem]) {
    debugLog.add(UpdateEntry(phase, hasFailed: problem != null));
    this.phase = phase;
    this.problem = problem;
    notifyListeners();
  }

  @override
  void dispose() {
    _calls.removeListener(notifyListeners);
    super.dispose();
  }
}
