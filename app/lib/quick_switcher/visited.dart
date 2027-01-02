import 'dart:async';

import '../state/session.dart';
import '../state/settings.dart';
import 'places.dart';

/// Where this person was last, on this device only, and where something new came last.
class VisitedPlaces {
  VisitedPlaces(this._session, this._settings) {
    _session.addListener(_onSession);
    _arrivals = _session.arrivals.listen((arrived) {
      if (arrived.message.threadRootId != null) return;
      _news.remove(arrived.channel.id);
      _news.add(arrived.channel.id);
    });
    // Not while the screen that makes this is built, because it listens to the settings.
    scheduleMicrotask(() {
      if (!_isDisposed) _onSession();
    });
  }

  final Session _session;
  final Settings _settings;
  late final StreamSubscription<ArrivedMessage> _arrivals;

  bool _isDisposed = false;

  /// The ids of channels with new messages since the app started, the newest last.
  final _news = <String>{};

  /// More than the switcher lists, because some may be gone, and these also come first when
  /// someone searches.
  static const _most = 20;

  static String _nameFor(String accountId) => 'switcher.visited.$accountId';

  String get _name => _nameFor(_session.account.id);

  /// Removes what was kept for an account that is gone.
  static void forget(Settings settings, String accountId) =>
      settings.setChoice(_nameFor(accountId), null);

  /// The [Place.key] of each place, the last one first.
  List<String> get keys =>
      _settings.choice<String>(_name)?.split('\n') ?? const [];

  /// Ids of channels, those with the newest messages first. Without those from before the
  /// app started, because the server does not say when their messages came.
  List<String> get withNews => _news.toList().reversed.toList();

  void add(String key) {
    // Nobody should find a list that was kept before they had any use of it.
    if (!_settings.triesLater) return;
    final before = keys;
    if (before.firstOrNull == key) return;
    _settings.setChoice(
      _name,
      [key, ...before.where((one) => one != key)].take(_most).join('\n'),
    );
  }

  void _onSession() {
    if ((_session.serverId, _session.channel) case (
      final serverId?,
      final channel?,
    )) {
      add(ChannelPlace.keyOf(serverId, channel.id));
    }
  }

  void dispose() {
    _isDisposed = true;
    _session.removeListener(_onSession);
    unawaited(_arrivals.cancel());
  }
}
