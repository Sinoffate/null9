import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../state/session.dart';
import 'celebration.dart';

/// A day of this person, with the server that celebrates it.
typedef DayOnServer = ({ServerSummary server, OwnDay day});

/// What this person wants celebrated, on every server that can.
class OwnDaysBook extends ChangeNotifier {
  OwnDaysBook(this.session) {
    session.addListener(_follow);
    _news = session.serverChanges
        .where((id) => _known.contains(id))
        .listen((_) => unawaited(load()));
    _follow();
  }

  final Session session;
  late final StreamSubscription<String> _news;
  Set<String> _known = {};
  Map<String, OwnCelebrations>? _own;
  int _loads = 0;
  bool _isDisposed = false;

  /// What did not work out the last time.
  String? get problem => _problem;
  String? _problem;

  bool get isBusy => _isBusy;
  bool _isBusy = false;

  bool get isLoaded => _own != null;

  List<ServerSummary> get servers => session.celebratingServers;

  /// The servers that have room for another day.
  List<ServerSummary> get withRoom => [
    for (final server in servers)
      if (of(server.id).days.length < OwnCelebrations.mostDays) server,
  ];

  OwnCelebrations of(String serverId) =>
      _own?[serverId] ?? const OwnCelebrations();

  /// In the order of the year.
  List<DayOnServer> get days => [
    for (final server in servers)
      for (final day in of(server.id).days) (server: server, day: day),
  ]..sort((a, b) => _place(a.day) - _place(b.day));

  static int _place(OwnDay day) => day.month * 100 + day.day;

  void _follow() {
    final ids = {for (final server in servers) server.id};
    if (setEquals(ids, _known)) return;
    _known = ids;
    unawaited(load());
  }

  Future<void> load() async {
    final load = ++_loads;
    final ids = [..._known];
    Map<String, OwnCelebrations>? own;
    String? problem;
    try {
      final found = await Future.wait(ids.map(session.api.celebrations.of));
      own = Map.fromIterables(ids, found);
    } on ApiException catch (error) {
      problem = error.message;
    }
    // A later one may have answered first.
    if (_isDisposed || load != _loads) return;
    _own = own ?? _own;
    _problem = problem;
    notifyListeners();
  }

  Future<void> remove(DayOnServer one) => _change(
    () => session.api.celebrations.removeDay(one.server.id, one.day.id),
  );

  Future<void> celebrateYears(String serverId, {required bool isOn}) => _change(
    () => session.api.celebrations.celebrateYears(serverId, isOn: isOn),
  );

  Future<void> _change(Future<void> Function() change) async {
    if (_isBusy) return;
    _isBusy = true;
    notifyListeners();
    String? problem;
    try {
      await change();
    } on ApiException catch (error) {
      problem = error.message;
    }
    _isBusy = false;
    if (_isDisposed) return;
    if (problem == null) return load();
    _problem = problem;
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    session.removeListener(_follow);
    unawaited(_news.cancel());
    super.dispose();
  }
}
