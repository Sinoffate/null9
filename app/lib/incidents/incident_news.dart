import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../notifications/notification_settings.dart';
import '../state/session.dart';
import '../tasks/task_news.dart' show ToldOnce;
import 'incident.dart';

/// Tells the person once about each thing that broke and that they should know of.
class IncidentNews extends ChangeNotifier {
  IncidentNews(
    this._session, {
    required this._told,
    required this._settings,
    required this._isReady,
    required this._isHeldBack,
    required this._isInFront,
    required this._notify,
    required this._clear,
  }) {
    // The news that it broke can come before its channel does, so the channel counts.
    _session.addListener(look);
    look();
  }

  final Session _session;
  final ToldOnce _told;
  final ValueListenable<NotificationSettings> _settings;

  /// Completes once [_settings] are known.
  final Future<void> Function() _isReady;

  /// Whether nothing that others wrote may show now.
  final bool Function() _isHeldBack;
  final bool Function() _isInFront;
  final void Function(ToldIncident incident) _notify;
  final void Function(String id) _clear;

  final List<ToldIncident> _cards = [];

  /// Those that the app asks the server about.
  final Set<String> _asking = {};

  /// Those that the server tells this person nothing about.
  final Set<String> _refused = {};
  bool _isDisposed = false;

  /// What to show in the app, the newest last.
  List<ToldIncident> get cards => _isHeldBack() ? const [] : [..._cards];

  /// The person wants none of [cards] now. They stay under "Broken now".
  void later() => _dropWhere((_) => true);

  void opened(String id) => _dropWhere((one) => one.id == id);

  /// Looks for what broke and was not told yet, and drops what is over or was seen.
  void look() {
    final news = _session.newIncidents;
    final ids = {for (final (_, channel) in news) channel.incident!.id};
    _dropWhere((one) => !ids.contains(one.id));
    _refused.retainAll(ids);
    for (final (server, channel) in news) {
      final id = channel.incident!.id;
      if ({..._asking, ..._refused}.contains(id) || _told.contains(id)) {
        continue;
      }
      if (_isWanted(server, channel)) unawaited(_tell(server, channel, id));
    }
  }

  Future<void> _tell(ServerDetails server, Channel channel, String id) async {
    _asking.add(id);
    String? by;
    try {
      await _isReady();
      final (incident: _, :entries) = await _session.api.incidents.show(id);
      by = entries
          .where((entry) => entry.kind == EntryKind.opened)
          .firstOrNull
          ?.addedByName;
    } on ApiException catch (error) {
      // It is too important to leave out for a name.
      if (!error.isPassing) {
        _refused.add(id);
        return;
      }
    } finally {
      _asking.remove(id);
    }
    if (_isDisposed || _told.contains(id)) return;
    final isStillNew = _session.newIncidents.any(
      (one) => one.$2.incident!.id == id,
    );
    // What is not wanted now stays untold, for the next time that the app looks.
    if (!isStillNew || !_isWanted(server, channel)) return;
    final news = ToldIncident(
      id: id,
      serverId: server.id,
      serverName: server.name,
      channelId: channel.id,
      line: channel.topic,
      byName: by ?? 'Someone',
    );
    _told.add(id);
    _cards.add(news);
    _notify(news);
    notifyListeners();
  }

  bool _isWanted(ServerDetails server, Channel channel) =>
      !_isHeldBack() &&
      // Whoever looks at the channel sees it there.
      !(_isInFront() && _session.channel?.id == channel.id) &&
      !_settings.value.doNotDisturb &&
      _settings.value.levelFor(serverId: server.id, channelId: channel.id) !=
          NotifyLevel.nothing;

  /// To call when streamer mode or the settings may have changed.
  void refresh() {
    look();
    notifyListeners();
  }

  void _dropWhere(bool Function(ToldIncident one) test) {
    final gone = _cards.where(test).toList();
    if (gone.isEmpty) return;
    _cards.removeWhere(gone.contains);
    for (final one in gone) {
      _clear(one.id);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _session.removeListener(look);
    super.dispose();
  }
}
