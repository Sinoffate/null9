import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import 'models.dart';
import 'stand_in_api.dart';

/// Who stands in on this person's servers, kept up to date live.
class StandIns extends ChangeNotifier {
  StandIns(this._api);

  final StandInApi _api;

  StandInList _all = const StandInList();
  bool _isKnown = false;
  bool _hasFailed = false;
  int _look = 0;
  bool _isDisposed = false;

  /// Empty until the server has said it. See [isKnown].
  StandInList get all => _all;

  bool get isKnown => _isKnown;

  /// Whether the last look did not work out.
  bool get hasFailed => _hasFailed;

  StandIn? on(String serverId) =>
      _all.standIns.where((one) => one.serverId == serverId).firstOrNull;

  WayBack? wayBackOn(String serverId) =>
      _all.waysBack.where((one) => one.serverId == serverId).firstOrNull;

  /// To call after every new connection, and when the server says that something changed.
  Future<void> load() async {
    final look = ++_look;
    try {
      final all = await _api.mine();
      if (_isDisposed || look != _look) return;
      _all = all;
      _isKnown = true;
      _hasFailed = false;
    } on ApiException catch (error) {
      if (_isDisposed || look != _look) return;
      // An older server has none.
      _isKnown = _isKnown || error.problem == ApiProblem.notFound;
      _hasFailed = error.problem != ApiProblem.notFound;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
