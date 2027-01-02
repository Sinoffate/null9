import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import '../theme/look.dart';
import 'session.dart';
import 'settings.dart';
import 'shared_settings.dart';

/// Keeps the [SharedSettings] of this device and of the person's account alike, while they
/// are signed in.
///
/// For each setting, the last change that reaches the server counts. The device remembers what
/// the server had, so whatever is different here was changed here, also while it was offline.
class SettingsSync {
  SettingsSync(this._session, this._settings)
    : _shared = SharedSettings(_settings),
      _account = sha256
          .convert(utf8.encode('${_session.address} ${_session.account.id}'))
          .toString() {
    _settings.addListener(_onSettings);
    _session.addListener(_onSession);
    _changes = _session.settingsChanges.listen((_) => _load());
  }

  /// Not to send every step of someone who is trying out colours.
  static const pause = Duration(seconds: 2);
  static const _retryPause = Duration(seconds: 30);

  /// Less than the server takes at once.
  static const _mostAtOnce = 48 * 1024;

  /// As many as the server keeps.
  static const _most = 1000;

  static const _normal = 'null';

  final Session _session;
  final Settings _settings;
  final SharedSettings _shared;

  /// Says whose settings these are without naming the server, because the file of the
  /// settings is not encrypted.
  final String _account;

  late final StreamSubscription<void> _changes;
  late bool _wasOn = _settings.sharesSettings;
  Set<String> _serverIds = const {};
  Timer? _soon;
  bool _isDisposed = false;
  bool _isWorking = false;
  bool _hasToLoad = false;
  bool _hasToSend = false;

  /// Whether this device has seen the settings of the account since the last connection.
  bool _isLoaded = false;

  /// What the server had when this device last heard of it. Null before the first time.
  Map<String, String>? get _known => switch (_settings.synced) {
    (:final account, :final values) when account == _account => values,
    _ => null,
  };

  void _onSettings() {
    final isOn = _settings.sharesSettings;
    if (isOn && !_wasOn) _load();
    _wasOn = isOn;
    if (!isOn || !_isLoaded || _changed().isEmpty) return;
    _later(pause);
  }

  void _onSession() {
    if (!_session.isLoaded || setEquals(_serverIds, _idsNow)) return;
    // The closed groups on a new server may be known already.
    _load();
  }

  Set<String> get _idsNow => {for (final server in _session.servers) server.id};

  void _later(Duration pause) {
    _soon?.cancel();
    _soon = Timer(pause, () {
      _hasToSend = true;
      unawaited(_work());
    });
  }

  void _load() {
    // Without them, closed groups would seem to be open again.
    if (!_session.isLoaded) return;
    _serverIds = _idsNow;
    _hasToLoad = true;
    unawaited(_work());
  }

  bool get _isStopped => _isDisposed || !_settings.sharesSettings;

  Future<void> _work() async {
    if (_isWorking) return;
    _isWorking = true;
    try {
      while (!_isStopped && (_hasToLoad || _hasToSend && _isLoaded)) {
        if (_hasToLoad) {
          _hasToLoad = false;
          final found = Map.fromEntries(
            (await _session.api.sharedSettings()).entries.take(_most),
          );
          if (_isStopped) return;
          final looks = await _shared.looksIn(found);
          if (_isStopped) return;
          _take(found, looks);
          _isLoaded = true;
          _hasToSend = true;
        } else {
          _hasToSend = false;
          await _send();
        }
      }
    } on ApiException catch (error) {
      switch (error.problem) {
        // A server from before this existed, one that has no more room, or one that does not
        // take these. Asking again would change nothing.
        case ApiProblem.notFound ||
            ApiProblem.conflict ||
            ApiProblem.refused ||
            ApiProblem.signedOut:
          break;
        case _:
          // Otherwise the next connection starts again.
          if (!_isDisposed && _session.liveStatus.value.isConnected) {
            _soon?.cancel();
            _soon = Timer(_retryPause, _load);
          }
      }
    } finally {
      _isWorking = false;
    }
  }

  /// The settings that are not as the server had them.
  Map<String, String> _changed() {
    final known = _known;
    if (known == null) return const {};
    final here = _shared.read(_serverIds);
    return {
      for (final name in {...known.keys, ...here.keys})
        if ((here[name] ?? _normal) != (known[name] ?? _normal))
          name: here[name] ?? _normal,
    };
  }

  Future<void> _send() async {
    final waiting = _changed().entries.toList();
    while (waiting.isNotEmpty) {
      final part = <String, String>{};
      var size = 0;
      while (waiting.isNotEmpty) {
        final MapEntry(key: name, value: text) = waiting.last;
        // No character takes more than three bytes for each of its units.
        size += name.length + 3 * text.length + 10;
        if (part.isNotEmpty && size > _mostAtOnce) break;
        part[name] = text;
        waiting.removeLast();
      }
      await _session.api.changeSharedSettings({
        for (final MapEntry(:key, :value) in part.entries)
          key: jsonDecode(value),
      });
      final known = _known;
      // Turned off meanwhile, and perhaps on again.
      if (_isStopped || known == null) return;
      _keep({...known, ...part});
    }
  }

  void _keep(Map<String, String> values) {
    if (mapEquals(values, _known)) return;
    _settings.synced = (account: _account, values: values);
  }

  /// Takes over what the server has, apart from what was changed here meanwhile.
  void _take(Map<String, Object?> found, Map<String, Look> looks) {
    final before = _known;
    final here = _shared.read(_serverIds);
    final known = {...?before};
    final copies = <void Function()>[];
    // What another account has safely on its own server makes way for this one.
    final others = before == null ? _settings.synced?.values : null;
    if (before == null && found.isNotEmpty) {
      for (final MapEntry(key: name, value: text) in here.entries) {
        if (!found.containsKey(name) && others?[name] == text) {
          _shared.take(name, null, looks, _serverIds);
        }
      }
    }
    final (gone, there) = (
      found.entries.where((one) => one.value == null),
      found.entries.where((one) => one.value != null),
    );
    // What is gone first, because it makes room for short commands.
    for (final MapEntry(key: name, :value) in [...gone, ...there]) {
      final text = SharedSettings.textOf(value);
      final own = here[name] ?? _normal;
      if (before == null) {
        final isOwn = own != _normal && own != text && others?[name] != own;
        // Someone may have a theme or short command here that they deleted elsewhere, or
        // another with the same name.
        if (isOwn && value == null && SharedSettings.isMade(name)) continue;
        if (isOwn) copies.addAll([?_shared.copyBefore(name, value, looks)]);
      } else if (own != (known[name] ?? _normal) && own != text) {
        continue;
      }
      if (own != text) _shared.take(name, value, looks, _serverIds);
      // Not always what the server has: this version may not know that value.
      known[name] = _shared.readOne(name, _serverIds) ?? _normal;
    }
    _keep(known);
    for (final copy in copies) {
      copy();
    }
  }

  void dispose() {
    _isDisposed = true;
    _soon?.cancel();
    unawaited(_changes.cancel());
    _settings.removeListener(_onSettings);
    _session.removeListener(_onSession);
  }
}
