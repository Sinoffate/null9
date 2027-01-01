import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../state/settings.dart';
import 'log_entry.dart';

/// The log of this app. Any part of the app may add to it, at any time.
final debugLog = DebugLog();

/// Keeps what the app writes down about itself in a folder of its own. Nothing in the app
/// sends it anywhere.
///
/// It must never get in the way: whatever goes wrong here, [add] does nothing.
class DebugLog {
  DebugLog({
    this._folder = _ownFolder,
    this.mostBytes = 512 * 1024,
    this.keptFor = const Duration(days: 7),
    this.cleansEvery = const Duration(hours: 1),
    this._now = DateTime.now,
  });

  static Future<Directory> _ownFolder() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/debug-log');

  static const _off = 'debug_log.off';

  /// Whether the person lets this device keep a log.
  static bool isOnIn(Settings settings) =>
      !(settings.choice<bool>(_off) ?? false);
  static void setOnIn(Settings settings, bool isOn) =>
      settings.setChoice(_off, isOn ? null : true);

  /// How much waits for the disk at most. More would mean that the disk can't keep up.
  static const _mostWaiting = 64 * 1024;
  static const _writeEvery = Duration(seconds: 1);

  final Future<Directory> Function() _folder;
  final DateTime Function() _now;

  /// The most that each of the two files may hold.
  final int mostBytes;
  final Duration keptFor;

  /// How often it drops what is older than [keptFor], because the app can stay open for weeks.
  final Duration cleansEvery;

  /// Hears of every entry, whether or not the log is on.
  @visibleForTesting
  void Function(LogEntry entry)? onAdd;

  final _waiting = StringBuffer();
  final Map<String, int> _faults = {};
  Timer? _timer;
  Timer? _cleaning;

  /// Whether [follow] was called.
  bool _isOpen = false;
  bool _isOn = false;

  /// One thing at a time happens to the files.
  Future<void> _work = Future.value();

  /// Starts to keep a log if the person wants one, and follows what they choose later.
  Future<void> follow(Settings settings) async {
    void look() {
      final isOn = isOnIn(settings);
      if (isOn == _isOn) return;
      _isOn = isOn;
      if (!isOn) unawaited(clear());
    }

    _isOpen = true;
    _isOn = isOnIn(settings);
    settings.addListener(look);
    _cleaning ??= Timer.periodic(cleansEvery, (_) => unawaited(_do(_dropOld)));
    await _do(_isOn ? _dropOld : _delete);
  }

  void add(LogEntry entry) {
    onAdd?.call(entry);
    if (!_isOpen || !_isOn) return;
    try {
      final text = entry.write(_now());
      if (_waiting.length + text.length > _mostWaiting) return;
      _waiting.write(text);
      _timer ??= Timer(_writeEvery, () => unawaited(flush()));
    } on Object catch (error) {
      assert(false, 'Could not log: $error');
    }
  }

  /// Adds an error that nothing caught. One that comes back all the time is written down only
  /// the 1st, 10th, 100th time and so on.
  void addFault(Object error, StackTrace? trace) {
    final where = trace == null ? null : SafeText.trace(trace).firstOrNull;
    final times = _faults.update(
      '${error.runtimeType} $where',
      (times) => times + 1,
      ifAbsent: () => 1,
    );
    if (RegExp(r'^10*$').hasMatch('$times')) {
      add(Fault(error, trace, times: times));
    }
  }

  /// Writes down everything that waits.
  Future<void> flush() => _do(() async {
    _timer?.cancel();
    _timer = null;
    if (_waiting.isEmpty) return;
    final text = utf8.encode('$_waiting');
    _waiting.clear();
    final (newer, older) = await _files();
    await newer.parent.create(recursive: true);
    if (await newer.exists() &&
        await newer.length() + text.length > mostBytes) {
      await newer.rename(older.path);
    }
    await newer.writeAsBytes(text, mode: FileMode.append);
  });

  /// Everything in the log, the oldest first.
  Future<String> read() async {
    await flush();
    var text = '';
    await _do(() async {
      // A device that slept may not have cleaned yet.
      await _dropOld();
      final (newer, older) = await _files();
      text = await _textOf(older) + await _textOf(newer);
    });
    return text;
  }

  Future<void> clear() {
    _waiting.clear();
    _faults.clear();
    return _do(_delete);
  }

  Future<void> _do(Future<void> Function() work) => _work = _work.then((
    _,
  ) async {
    if (!_isOpen) return;
    try {
      await work();
    } on Exception {
      // A full disk, or a folder that is gone. The app goes on without a log.
      _waiting.clear();
    }
  });

  Future<(File newer, File older)> _files() async {
    final folder = (await _folder()).path;
    return (File('$folder/newer.txt'), File('$folder/older.txt'));
  }

  static Future<String> _textOf(File file) async => await file.exists()
      // A crash can cut off a line anywhere.
      ? utf8.decode(await file.readAsBytes(), allowMalformed: true)
      : '';

  Future<void> _delete() async {
    final (newer, older) = await _files();
    for (final file in [newer, older]) {
      if (await file.exists()) await file.delete();
    }
  }

  Future<void> _dropOld() async {
    final oldest = _now().subtract(keptFor);
    final (newer, older) = await _files();
    for (final file in [newer, older]) {
      final text = await _textOf(file);
      if (text.isEmpty) continue;
      final kept = _since(oldest, text);
      if (kept.isEmpty) {
        await file.delete();
      } else if (kept.length != text.length) {
        await file.writeAsString(kept);
      }
    }
  }

  /// The part of [text] that starts with the first entry after [oldest].
  static String _since(DateTime oldest, String text) {
    var start = 0;
    while (start < text.length) {
      final end = text.indexOf('\n', start);
      final line = text.substring(start, end < 0 ? text.length : end);
      final at = DateTime.tryParse(line.split(' ').first);
      if (at != null && !at.isBefore(oldest)) return text.substring(start);
      if (end < 0) break;
      start = end + 1;
    }
    return '';
  }
}

/// Has [log] write down errors that nothing caught, besides what Flutter does with them, and
/// when the app goes out of sight or closes.
void logFaultsTo(DebugLog log) {
  final show = FlutterError.onError;
  FlutterError.onError = (details) {
    log.addFault(details.exception, details.stack);
    show?.call(details);
  };
  final system = PlatformDispatcher.instance;
  final handle = system.onError;
  system.onError = (error, trace) {
    log.addFault(error, trace);
    return handle?.call(error, trace) ?? false;
  };
  AppLifecycleListener(
    onStateChange: (state) {
      // Every change of the window in front would only fill the log.
      if (state == AppLifecycleState.inactive) return;
      log.add(AppStateChanged(state));
      if (state == AppLifecycleState.detached) unawaited(log.flush());
    },
  );
}
