import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import '../state/settings.dart';
import 'models.dart';
import 'newcomer_api.dart';

/// The servers that this person is on their way into.
class Joinings extends ChangeNotifier {
  Joinings(
    this._api, {
    required this._isOn,
    required this._enter,
    this._settings,
  });

  final NewcomerApi _api;

  /// Whether the person sees the checks for new members at all.
  final bool Function() _isOn;

  /// Loads a server that the person is a member of now.
  final Future<void> Function(String serverId) _enter;
  final Settings? _settings;

  List<Joining> _all = const [];
  Future<bool>? _loading;
  bool _loadsAgain = false;
  bool _isDisposed = false;

  /// Those whom the person has been told about, until the server knows it.
  final _told = <String>{};
  final _toShow = StreamController<String>.broadcast();

  /// At once, while the page of the joining is still there.
  final _letIn = StreamController<Joining>.broadcast(sync: true);

  /// Servers whose page to show now, because the person just used an invite.
  Stream<String> get toShow => _toShow.stream;

  /// Servers where a moderator let this person in. The same one comes again until [told].
  Stream<Joining> get letIn => _letIn.stream;

  /// In no order that means anything. A refusal that the person closed is not there.
  List<Joining> get all => [
    for (final joining in _all)
      if (!_isClosed(joining)) joining,
  ];

  Joining? of(String? serverId) =>
      all.where((joining) => joining.serverId == serverId).firstOrNull;

  static String _closedAt(String serverId) => 'closed_refusal_$serverId';

  /// Another refusal has another end, and shows again.
  bool _isClosed(Joining joining) =>
      joining.step == JoinStep.refused &&
      _settings?.choice<String>(_closedAt(joining.serverId)) ==
          '${joining.until?.toUtc()}';

  /// Asks the server for all of them again. Keeps what it knows if that fails, and answers
  /// whether it worked.
  Future<bool> load() {
    if (!_isOn() || _isDisposed) return Future.value(false);
    if (_loading case final loading?) {
      _loadsAgain = true;
      return loading;
    }
    return _loading = _load().whenComplete(() => _loading = null);
  }

  Future<bool> _load() async {
    try {
      do {
        _loadsAgain = false;
        final found = await _api.joining();
        if (_isDisposed) return false;
        // Something changed in the meantime.
        if (!_loadsAgain) await _use(found);
      } while (_loadsAgain && !_isDisposed);
      return true;
    } on ApiException {
      // A server from before this has none. The next connection tries again.
      return false;
    }
  }

  Future<void> _use(List<Joining> found) async {
    final areIn = [
      for (final joining in found)
        if (joining.step == JoinStep.isIn) joining,
    ];
    _told.retainAll({for (final joining in areIn) joining.serverId});
    final news = [
      for (final joining in areIn)
        if (!_told.contains(joining.serverId)) joining,
    ];
    // Before the page of the joining goes, so that the server can take its place.
    await Future.wait([for (final joining in news) _enter(joining.serverId)]);
    if (_isDisposed) return;
    news.forEach(_letIn.add);
    _all = [
      for (final joining in found)
        if (joining.step != JoinStep.isIn) joining,
    ];
    _forgetClosed();
    notifyListeners();
  }

  void _forgetClosed() {
    final settings = _settings;
    if (settings == null) return;
    final refused = {
      for (final joining in _all)
        if (joining.step == JoinStep.refused) _closedAt(joining.serverId),
    };
    for (final name in [...settings.choicesWith(_closedAt(''))]) {
      if (!refused.contains(name)) settings.setChoice(name, null);
    }
  }

  /// The person knows that they are in.
  void told(String serverId) {
    if (!_told.add(serverId)) return;
    unawaited(
      _api
          .seen(serverId)
          .catchError((_) {}, test: (error) => error is ApiException),
    );
  }

  /// Loads the server that an invite led to, and shows its page.
  Future<void> show(String serverId) async {
    if (!await load()) throw ApiException.offline;
    if (!_isDisposed) _toShow.add(serverId);
  }

  void _put(Joining joining) {
    if (_isDisposed) return;
    // What is on its way now may be from before this.
    if (_loading != null) _loadsAgain = true;
    _all = [
      for (final other in _all)
        if (other.serverId != joining.serverId) other,
      if (joining.step != JoinStep.isIn) joining,
    ];
    notifyListeners();
  }

  /// Answers whether the person is in now.
  Future<bool> _go(Future<Joining> step) async {
    final joining = await step;
    final isIn = joining.step == JoinStep.isIn;
    if (isIn) await _enter(joining.serverId);
    _put(joining);
    return isIn;
  }

  /// Answers whether the person is in now, like [ask].
  Future<bool> accept(Joining joining) =>
      _go(_api.acceptRules(joining.serverId, joining.rulesId));

  Future<bool> ask(Joining joining, String answer) =>
      _go(_api.ask(joining.serverId, answer: answer));

  Future<void> takeBack(Joining joining) async {
    await _api.takeBack(joining.serverId);
    if (_isDisposed) return;
    if (_loading != null) _loadsAgain = true;
    _all = [
      for (final other in _all)
        if (other.serverId != joining.serverId) other,
    ];
    notifyListeners();
  }

  /// Puts away that the person was refused. Only this device remembers it.
  void close(Joining joining) {
    _settings?.setChoice(
      _closedAt(joining.serverId),
      '${joining.until?.toUtc()}',
    );
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    unawaited(_toShow.close());
    unawaited(_letIn.close());
    super.dispose();
  }
}
