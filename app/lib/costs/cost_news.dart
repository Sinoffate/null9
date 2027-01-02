import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/live_updates.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../notifications/notification_settings.dart';
import '../state/session.dart';
import '../tasks/task_news.dart' show ToldTasks;
import 'cost.dart';

/// A list of shared costs that someone asked this person to join, with what a notification
/// says about it. There is no amount in it, and nothing that was paid.
@immutable
class AskedList {
  const AskedList({
    required this.id,
    required this.channelId,
    required this.channelName,
    required this.serverName,
    required this.byName,
    required this.name,
  });

  /// From the quiet connection of a phone.
  AskedList.fromJson(Json json)
    : id = json['list_id'] as String,
      channelId = json['channel_id'] as String,
      channelName = json['channel_name'] as String,
      serverName = json['server_name'] as String,
      byName = json['asked_by_name'] as String,
      name = json['name'] as String;

  final String id;
  final String channelId;
  final String channelName;
  final String serverName;
  final String byName;

  /// Empty if the account of whoever wrote it is deleted.
  final String name;
}

/// Tells the person once about each list of shared costs that they were asked to join. What
/// happens on a list later is never told.
class CostNews extends ChangeNotifier {
  CostNews(
    this._session, {
    required this._told,
    required this._settings,
    required this._isReady,
    required this._isHeldBack,
    required this._isInFront,
    required this._notify,
    required this._clear,
  }) {
    _listening = [
      _session.costNews.listen(_onNews),
      _session.lostChannels.listen((channelId) {
        _untold.removeWhere((_, ask) => ask.channelId == channelId);
        _dropWhere((ask) => ask.channelId == channelId);
      }),
    ];
  }

  final Session _session;
  final ToldTasks _told;
  final ValueListenable<NotificationSettings> _settings;

  /// Completes once [_settings] are known.
  final Future<void> Function() _isReady;

  /// Whether nothing that others wrote may show now.
  final bool Function() _isHeldBack;
  final bool Function() _isInFront;
  final void Function(AskedList ask) _notify;
  final void Function(String listId) _clear;

  late final List<StreamSubscription<void>> _listening;
  final List<AskedList> _cards = [];

  /// The asks that nothing could be said about yet, by the id of their list.
  final Map<String, LiveCosts> _untold = {};
  bool _isDisposed = false;

  /// What to show in the app, the newest last.
  List<AskedList> get cards => _isHeldBack() ? const [] : [..._cards];

  /// The person wants none of [cards] now. They still find the lists in their channels.
  void later() => _dropWhere((_) => true);

  void opened(String listId) => _dropWhere((ask) => ask.id == listId);

  void _onNews(LiveCosts news) {
    // The server says so once for each ask, so it is a new one.
    if (news.isAsk) {
      _told.remove(news.listId);
      _untold[news.listId] = news;
    } else if (!_told.contains(news.listId)) {
      return;
    }
    unawaited(_look(news));
  }

  /// Tells of the list if the person still has to answer, and takes the news away if not.
  Future<void> _look(LiveCosts news) async {
    final LiveCosts(:serverId, :channelId, :listId) = news;
    final List<CostTitle> lists;
    try {
      lists = await _session.api.costs.lists(channelId);
      await _isReady();
    } on ApiException {
      // It stands in its channel.
      return;
    }
    if (_isDisposed) return;
    final list = lists.where((one) => one.id == listId).firstOrNull;
    if (list == null || list.has(_session.account.id)) {
      _told.remove(listId);
      _untold.remove(listId);
      _dropWhere((ask) => ask.id == listId);
      _clear(listId);
      return;
    }
    final channel = _session.loadedChannel(channelId);
    final server = _session.servers
        .where((one) => one.id == serverId)
        .firstOrNull;
    if (!_untold.containsKey(listId) || channel == null || server == null) {
      return;
    }
    if (!_isWanted(news)) return;
    _untold.remove(listId);
    _told.add(listId);
    final ask = AskedList(
      id: listId,
      channelId: channelId,
      channelName: channel.name,
      serverName: server.name,
      byName: list.askedByName ?? 'Someone',
      name: list.name,
    );
    _cards
      ..removeWhere((card) => card.id == listId)
      ..add(ask);
    _notify(ask);
    notifyListeners();
  }

  bool _isWanted(LiveCosts news) =>
      !_isHeldBack() &&
      !(_isInFront() && _session.costs.listed == news.channelId) &&
      !_settings.value.doNotDisturb &&
      _settings.value.levelFor(
            serverId: news.serverId,
            channelId: news.channelId,
          ) !=
          NotifyLevel.nothing;

  /// To call when streamer mode or do not disturb may have changed.
  void refresh() {
    notifyListeners();
    if (_isHeldBack() || _settings.value.doNotDisturb) return;
    _untold.values.toList().forEach(_look);
  }

  void _dropWhere(bool Function(AskedList ask) test) {
    final gone = _cards.where(test).toList();
    if (gone.isEmpty) return;
    _cards.removeWhere(gone.contains);
    for (final ask in gone) {
      _clear(ask.id);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    for (final subscription in _listening) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }
}
