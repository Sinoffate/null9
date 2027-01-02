import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import '../call/call_service.dart';
import '../debug_log/call_entries.dart';
import '../debug_log/debug_log.dart';
import '../start/call_return.dart';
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
    this._callReturn,
    this._source = const GitHubReleases(),
  }) {
    _calls.addListener(_onCall);
  }

  final AppVersion installed;
  final UpdateDownload _download;
  final UpdateInstaller _installer;
  final ValueListenable<CallState> _calls;
  final Future<void> Function() _quit;

  /// Hears which version Null9 starts again as, without the person starting it.
  final void Function(AppVersion version)? _beforeRestart;

  /// Null if Null9 can't come back to a call. Then an update waits until it ends.
  final CallReturn? _callReturn;
  final ReleaseSource _source;

  /// Whether Android may end the call at any moment.
  var _isCallAtRisk = false;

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

  bool get isInCall => _calls.value.phase != CallPhase.idle;

  /// An update must not cut off a call that Null9 can't come back to.
  bool get canRestart => !isInCall || (_callReturn?.isPossible ?? false);

  /// Whether the person shares or records something that an update ends for good.
  bool get endsMore => _callReturn?.endsMore ?? false;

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

  /// Installs what was downloaded and starts it in place of this version. That one joins the
  /// call again that this one was in.
  Future<void> restart() async {
    final update = _update;
    if (phase != UpdatePhase.ready || update == null || !canRestart) return;
    _enter(UpdatePhase.installing);
    // On Android the person starts it again.
    if (!isAndroid) _beforeRestart?.call(update.version);
    var hasLeft = false;
    try {
      await _installer.install(update);
      // Another call may have started meanwhile.
      if (!canRestart) {
        _enter(UpdatePhase.ready);
        return;
      }
      await _callReturn?.keep();
      if (isAndroid) {
        // The call goes on while Android asks.
        _isCallAtRisk = true;
      } else if (isInCall) {
        // First, so that the new version never meets this one in the call.
        hasLeft = true;
        await _callReturn?.leave();
      }
      if (await _installer.start(update)) {
        await _quit();
      } else {
        _enter(UpdatePhase.ready);
        _goOn(hasLeft: hasLeft);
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
      _goOn(hasLeft: hasLeft);
    }
  }

  /// This version stays after all.
  void _goOn({required bool hasLeft}) {
    _isCallAtRisk = false;
    _callReturn?.forget();
    if (hasLeft) unawaited(_comeBack());
  }

  Future<void> _comeBack() async {
    try {
      await _callReturn?.comeBack();
    } on ApiException catch (error) {
      problem = [
        ?problem,
        'Null9 left your call for the update, and could not join it again.',
        error.message,
      ].join(' ');
      notifyListeners();
    }
  }

  void _onCall() {
    // They may have muted or left since.
    if (_isCallAtRisk) unawaited(_callReturn?.keep());
    notifyListeners();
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
    _calls.removeListener(_onCall);
    super.dispose();
  }
}
