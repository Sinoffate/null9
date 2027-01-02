import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../api/models.dart';
import '../state/counters.dart';
import '../state/settings.dart';
import '../streamer_mode/streamer_mode.dart';

/// What a text file says about a counter.
enum CounterFileText {
  nameAndNumber('Name and number'),
  number('Only the number');

  const CounterFileText(this.title);
  final String title;

  /// What is in the file of a counter that is called [name] there.
  String of(String name, int number) => switch (this) {
    // A name on two lines would push the number out of sight.
    nameAndNumber =>
      '${name.replaceAll(RegExp(r'[\s\p{C}]+', unicode: true), ' ')}: $number',
    CounterFileText.number => '$number',
  };
}

/// A file for a program such as OBS, which shows the counter on a stream.
@immutable
class CounterFile {
  const CounterFile(this.name, this.text);

  final String name;
  final CounterFileText text;

  /// Where it is, as people say it.
  String get path => ['Documents', _folder, name].join(Platform.pathSeparator);

  static const _folder = 'Null9';
}

/// A counter that has a hotkey or a file on this device.
@immutable
class _Kept {
  const _Kept({
    required this.id,
    required this.channelId,
    required this.name,
    this.hasHotkey = false,
    this.file,
  });

  /// Null for anything that this app did not write.
  static _Kept? fromJson(Object? json) => switch (json) {
    {
      'id': final String id,
      'channel': final String channelId,
      'name': final String name,
      'hotkey': final bool hasHotkey,
    } =>
      _Kept(
        id: id,
        channelId: channelId,
        name: name,
        hasHotkey: hasHotkey,
        file: switch (json) {
          {'file': final String file, 'text': final String text}
              // Someone could have changed the settings by hand.
              when _safeFile.hasMatch(file) =>
            CounterFile(
              file,
              CounterFileText.values.asNameMap()[text] ??
                  CounterFileText.nameAndNumber,
            ),
          _ => null,
        },
      ),
    _ => null,
  };

  static final _safeFile = RegExp(r'^[\p{L}\p{N}]+\.txt$', unicode: true);

  final String id;
  final String channelId;
  final String name;
  final bool hasHotkey;
  final CounterFile? file;

  Map<String, Object?> toJson() => {
    'id': id,
    'channel': channelId,
    'name': name,
    'hotkey': hasHotkey,
    if (file case final file?) ...{'file': file.name, 'text': file.text.name},
  };
}

const _prefix = 'counters.';

/// The counters of each account that have a hotkey or a file, on this device.
extension SavedCounters on Settings {
  List<_Kept> _countersOf(String accountId) {
    final Object? saved;
    try {
      saved = jsonDecode(choice<String>('$_prefix$accountId') ?? '[]');
    } on FormatException {
      return const [];
    }
    return saved is List
        ? [for (final one in saved) ?_Kept.fromJson(one)]
        : const [];
  }

  void _saveCounters(String accountId, Iterable<_Kept> counters) => setChoice(
    '$_prefix$accountId',
    counters.isEmpty ? null : jsonEncode(counters.toList()),
  );

  /// The ids of all that the account has a hotkey for.
  Iterable<String> countersWithKeys(String accountId) => [
    for (final one in _countersOf(accountId))
      if (one.hasHotkey) one.id,
  ];

  /// Null for one that nothing is kept about.
  String? nameOfCounter(String id) => [
    for (final key in choicesWith(_prefix))
      ..._countersOf(key.substring(_prefix.length)),
  ].where((one) => one.id == id).firstOrNull?.name;

  /// When the account was deleted.
  void forgetCounters(String accountId) => _saveCounters(accountId, const []);
}

/// The name of the file for a counter called [name], unlike all [taken] ones. Others in the
/// channel choose the name of a counter, so only its letters and numbers are used.
String counterFileName(String name, Set<String> taken) {
  var plain = name.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
  // Windows keeps these for devices, whatever comes after the dot.
  final isDevice = RegExp(
    r'^(con|prn|aux|nul|(com|lpt)[0-9¹²³])$',
    caseSensitive: false,
  ).hasMatch(plain);
  if (plain.isEmpty || isDevice) plain = 'Counter$plain';
  // Windows does not tell capitals apart.
  final used = {for (final one in taken) one.toLowerCase()};
  var file = '$plain.txt';
  for (var i = 2; used.contains(file.toLowerCase()); i++) {
    file = '$plain$i.txt';
  }
  return file;
}

/// Keeps the text files of counters up to date while the person is signed in, and the names
/// of counters that have a hotkey.
class KeptCounters extends ChangeNotifier {
  KeptCounters(
    this._settings, {
    required this._accountId,
    required this._counters,
    this._documents = getApplicationDocumentsDirectory,
    this._onGone,
    this._streamerMode,
  }) {
    for (final one in _settings._countersOf(_accountId)) {
      _kept[one.id] = one;
      if (one.file != null) _counters.show(one.channelId);
    }
    _counters.addListener(_onCounters);
    _streamerMode?.addListener(_onCounters);
    _onCounters();
  }

  final Settings _settings;
  final String _accountId;
  final Counters _counters;
  final Future<Directory> Function() _documents;

  /// Called with the id of a counter that was removed.
  final void Function(String counterId)? _onGone;

  /// Others may see the files, and someone else can change what a counter is called.
  final StreamerMode? _streamerMode;

  final _kept = <String, _Kept>{};

  /// What each file should say, and what is in it.
  final _wanted = <String, String>{};
  final _done = <String, String>{};
  final _problems = <String, String>{};
  bool _isDisposed = false;

  /// Completes when all that was to write by now is written, or failed.
  Future<void> get written => _writing;
  Future<void> _writing = Future.value();

  String? nameOf(String counterId) => _kept[counterId]?.name;

  /// Null if there is none.
  CounterFile? fileOf(String counterId) => _kept[counterId]?.file;

  /// Why the file could not be written the last time.
  String? problemOf(String counterId) => _problems[counterId];

  /// To call for a counter that gets a hotkey, so that the settings can say which it is.
  void keepName(String channelId, Counter counter) =>
      _put(counter, channelId, hasHotkey: true, file: fileOf(counter.id));

  /// Forgets the names of counters without a hotkey, such as after all were reset.
  void dropNamesWithout(bool Function(String counterId) hasKey) {
    for (final one in _kept.values.toList()) {
      if (one.hasHotkey && !hasKey(one.id)) dropName(one.id);
    }
  }

  /// To call when a counter has no hotkey any more.
  void dropName(String counterId) {
    if (_kept[counterId] case final one?) {
      _change(one, hasHotkey: false, file: one.file);
    }
  }

  /// [counter] as it is now, which may be later than when a window opened. Null if someone
  /// removed it.
  Counter? _nowOf(String channelId, Counter counter) {
    final all = _counters.of(channelId);
    return all == null
        ? counter
        : all.where((one) => one.id == counter.id).firstOrNull;
  }

  String _safe(String name) => _streamerMode?.safeText(name) ?? name;

  /// The file of [counter], or the one that it would get.
  CounterFile fileFor(Counter counter) =>
      fileOf(counter.id) ??
      CounterFile(
        // It stays on the disk, where streamer mode can't hide it later.
        counterFileName(
          _streamerMode?.withoutInvites(counter.name) ?? counter.name,
          {for (final one in _kept.values) ?one.file?.name},
        ),
        CounterFileText.nameAndNumber,
      );

  /// Where that is, as other programs need it. Null if there is no folder for documents.
  Future<String?> wholePathFor(Counter counter) async {
    try {
      return _pathIn(await _documents(), fileFor(counter));
    } on MissingPlatformDirectoryException {
      return null;
    }
  }

  static String _pathIn(Directory documents, CounterFile file) => [
    documents.path,
    CounterFile._folder,
    file.name,
  ].join(Platform.pathSeparator);

  /// Answers why there is no file then, or null.
  Future<String?> startFile(
    String channelId,
    Counter opened,
    CounterFileText text,
  ) async {
    final counter = _nowOf(channelId, opened);
    if (counter == null) return 'Someone removed this counter.';
    final name = fileFor(counter).name;
    if (fileOf(counter.id) == null) _counters.show(channelId);
    _put(
      counter,
      channelId,
      hasHotkey: _kept[counter.id]?.hasHotkey ?? false,
      file: CounterFile(name, text),
    );
    // It may have been changed or deleted meanwhile.
    _done.remove(counter.id);
    _write(counter);
    await written;
    return problemOf(counter.id);
  }

  /// Stops writing. The file stays as it is, because the person may still show it.
  void stopFile(String counterId) {
    final one = _kept[counterId];
    if (one?.file == null) return;
    _letGo(one!);
    _change(one, hasHotkey: one.hasHotkey, file: null);
  }

  void _put(
    Counter counter,
    String channelId, {
    required bool hasHotkey,
    CounterFile? file,
  }) {
    _kept[counter.id] = _Kept(
      id: counter.id,
      channelId: channelId,
      name: counter.name,
      hasHotkey: hasHotkey,
      file: file,
    );
    _save();
  }

  void _change(
    _Kept one, {
    required bool hasHotkey,
    required CounterFile? file,
  }) {
    if (!hasHotkey && file == null) {
      _kept.remove(one.id);
    } else {
      _kept[one.id] = _Kept(
        id: one.id,
        channelId: one.channelId,
        name: one.name,
        hasHotkey: hasHotkey,
        file: file,
      );
    }
    _save();
  }

  void _letGo(_Kept one) {
    _wanted.remove(one.id);
    _done.remove(one.id);
    _problems.remove(one.id);
    if (one.file != null) _counters.hide(one.channelId);
  }

  void _save() {
    _settings._saveCounters(_accountId, _kept.values);
    notifyListeners();
  }

  void _onCounters() {
    for (final one in _kept.values.toList()) {
      final all = _counters.of(one.channelId);
      // Not loaded, or a channel that the person may see again later.
      if (all == null) continue;
      final counter = all.where((counter) => counter.id == one.id).firstOrNull;
      if (counter == null) {
        _letGo(one);
        _kept.remove(one.id);
        _save();
        _onGone?.call(one.id);
        continue;
      }
      if (counter.name != one.name) {
        _put(counter, one.channelId, hasHotkey: one.hasHotkey, file: one.file);
      }
      if (one.file != null) _write(counter);
    }
  }

  void _write(Counter counter) {
    final text = _kept[counter.id]!.file!.text.of(
      _safe(counter.name),
      counter.number,
    );
    if (_wanted[counter.id] == text && _done[counter.id] == text) return;
    _wanted[counter.id] = text;
    _writing = _writing.then((_) => _writeNow(counter.id));
  }

  /// Writes what the file should say by now, so that a run of changes is written once.
  Future<void> _writeNow(String id) async {
    final text = _wanted[id];
    final file = fileOf(id);
    if (_isDisposed || text == null || file == null || _done[id] == text) {
      return;
    }
    String? problem;
    try {
      final path = File(_pathIn(await _documents(), file));
      await path.parent.create();
      // In place, because OBS holds on to the file it opened.
      await path.writeAsString(text, flush: true);
      _done[id] = text;
    } on FileSystemException catch (error) {
      problem = error.osError?.message ?? error.message;
    } on MissingPlatformDirectoryException {
      problem = 'This computer has no folder for documents.';
    }
    if (_isDisposed || !_wanted.containsKey(id)) return;
    if (problem == _problems[id]) return;
    if (problem == null) {
      _problems.remove(id);
    } else {
      _problems[id] = problem;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _counters.removeListener(_onCounters);
    _streamerMode?.removeListener(_onCounters);
    for (final one in _kept.values) {
      if (one.file != null) _counters.hide(one.channelId);
    }
    super.dispose();
  }
}
