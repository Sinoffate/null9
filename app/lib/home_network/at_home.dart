import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/server_address.dart';
import '../state/settings.dart';
import 'home_place.dart';
import 'home_ways.dart';

/// Where the person stands with the server in their home network.
enum HomeStep {
  /// Nothing to say, or nobody looked yet.
  none,
  looking,

  /// The app reaches the server at home, because its name doesn't answer.
  home,
  nobody,
  other,

  /// The server's certificate has ended, so nobody can prove to be the server.
  ended,

  /// The name answers again.
  back,
}

/// The address of the server in the home network, which this device keeps for one account, and
/// what came of the last look there.
class AtHome extends ChangeNotifier {
  AtHome({
    required ServerAddress address,
    required this._accountId,
    required this._settings,
    required this._onFound,
    HomeWays? ways,
    this._now = DateTime.now,
  }) : _url = address.api('/'),
       _ways = ways ?? homeWays {
    _ways.addListener(_onWays);
  }

  final Uri _url;
  final String _accountId;
  final Settings _settings;

  /// Connects again at once.
  final VoidCallback _onFound;
  final HomeWays _ways;
  final DateTime Function() _now;

  HomeStep _step = HomeStep.none;
  HomeStep get step => _step;

  /// Whether the person has read what [step] says.
  bool get isSeen => _isSeen;
  bool _isSeen = false;
  HomePlace? _typed;
  bool _isDisposed = false;

  /// Phones send everything over mobile data then, so they can't go there yet.
  static bool get isPossible =>
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux;

  /// What the server said while it had internet. Null if it doesn't work at home.
  HomePlace? get known => _settings.homePlaceOf(_accountId)?.place;

  /// When the certificate ends that the server showed last.
  DateTime? get certificateEnds =>
      _ways.certificateEndsOf(_url) ??
      _settings.homePlaceOf(_accountId)?.certificateEnds;

  /// The server says where it stands at home, or that it no longer works there.
  void learn(HomePlace? place) {
    _settings.setHomePlace(
      _accountId,
      place == null ? null : (place: place, certificateEnds: certificateEnds),
    );
    if (!_isDisposed) notifyListeners();
  }

  /// Looks for the server in this network, at [typed] or else at the address that it gave. Only
  /// for when the person asks.
  Future<void> look([HomePlace? typed]) async {
    final place = typed ?? _typed ?? known;
    if (place == null || _step == HomeStep.looking) return;
    _typed = typed ?? _typed;
    _go(HomeStep.looking);
    final answer = await _ways.look(_url, place, onEnd: _onEnd);
    if (_isDisposed) {
      if (answer == HomeAnswer.found) _ways.close(_url);
      return;
    }
    _go(switch (answer) {
      HomeAnswer.found => HomeStep.home,
      HomeAnswer.nobody => HomeStep.nobody,
      HomeAnswer.other => _notProven,
    });
    if (answer == HomeAnswer.found) _onFound();
  }

  /// What the device itself knows decides this, and not who answered.
  HomeStep get _notProven => switch (certificateEnds) {
    final ends? when _now().isAfter(ends) => HomeStep.ended,
    _ => HomeStep.other,
  };

  void _onEnd(HomeEnd why) {
    if (_isDisposed) return;
    switch (why) {
      case HomeEnd.nameAnswers:
        _typed = null;
        _go(HomeStep.back);
      case HomeEnd.other:
        _go(_notProven);
      case HomeEnd.closed:
        _go(HomeStep.none);
    }
  }

  /// The person has read it.
  void dismiss() {
    _isSeen = true;
    if (_step != HomeStep.home) _step = HomeStep.none;
    notifyListeners();
  }

  /// The server answers, so that nobody has to look for it. This leaves what is said about the
  /// way at home.
  void connected() {
    if (_step case HomeStep.nobody || HomeStep.other || HomeStep.ended) {
      _typed = null;
      _go(HomeStep.none);
    }
  }

  void _go(HomeStep step) {
    _step = step;
    _isSeen = false;
    notifyListeners();
  }

  void _onWays() {
    final kept = _settings.homePlaceOf(_accountId);
    final ends = _ways.certificateEndsOf(_url);
    if (kept != null && ends != null && kept.certificateEnds != ends) {
      _settings.setHomePlace(_accountId, (
        place: kept.place,
        certificateEnds: ends,
      ));
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _ways
      ..removeListener(_onWays)
      ..close(_url);
    super.dispose();
  }
}

/// Where the servers of each account stand at home. It never leaves this device.
extension HomePlaces on Settings {
  static const _place = 'home_network.';

  KeptPlace? homePlaceOf(String accountId) =>
      readKeptPlace(choice<String>('$_place$accountId'));

  void setHomePlace(String accountId, KeptPlace? kept) {
    final text = kept == null ? null : writeKeptPlace(kept);
    final name = '$_place$accountId';
    if (choice<String>(name) != text) setChoice(name, text);
  }
}
