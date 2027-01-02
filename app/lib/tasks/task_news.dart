import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../api/live_updates.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../direct/direct_parts.dart';
import '../notifications/notification_settings.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'task.dart';

/// A task that someone gave this person, with what a notification says about it.
@immutable
class GivenTask {
  const GivenTask({
    required this.id,
    required this.channelId,
    required this.channelName,
    required this.serverName,
    required this.byName,
    required this.title,
    this.due,
  });

  /// From the quiet connection of a phone.
  GivenTask.fromJson(Json json)
    : id = json['task_id'] as String,
      channelId = json['channel_id'] as String,
      channelName = json['channel_name'] as String,
      serverName = json['server_name'] as String,
      byName = json['given_by_name'] as String,
      title = json['title'] as String,
      due = null;

  final String id;
  final String channelId;
  final String channelName;
  final String serverName;
  final String byName;

  /// Empty if its words went with their message or account.
  final String title;
  final DateTime? due;
}

/// The tasks that this device told about, so that it tells once, also after a restart.
class ToldTasks {
  ToldTasks(this._device) : _name = 'tasks.told';

  /// The same for stickers that someone made from a picture of this person.
  ToldTasks.stickers(this._device) : _name = 'stickers.told';

  final String _name;
  static const _most = 200;

  final Settings _device;

  /// The oldest first.
  List<String> get _all => [...?_device.choice<String>(_name)?.split(' ')];

  bool contains(String taskId) => _all.contains(taskId);

  void add(String taskId) {
    final all = _all..remove(taskId);
    _keep([...all.skip(max(0, all.length - _most + 1)), taskId]);
  }

  /// The person saw the task, so they can be told again once someone gives it to them anew.
  void remove(String taskId) {
    final all = _all;
    if (all.remove(taskId)) _keep(all);
  }

  void _keep(List<String> ids) =>
      _device.setChoice(_name, ids.isEmpty ? null : ids.join(' '));
}

/// Tells the person once about each task that someone gave them.
class TaskNews extends ChangeNotifier {
  TaskNews(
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
      _session.taskNews.listen(_onNews),
      _session.lostChannels.listen(
        (id) => _dropWhere((task) => task.channelId == id),
      ),
      // It may have missed some.
      _session.tasks.changes.where((one) => one == null).listen((_) => look()),
    ];
    _session.liveStatus.addListener(_onStatus);
    _session.addListener(_tellWaiting);
    _onStatus();
  }

  final Session _session;
  final ToldTasks _told;
  final ValueListenable<NotificationSettings> _settings;

  /// Completes once [_settings] are known.
  final Future<void> Function() _isReady;

  /// Whether nothing that others wrote may show now.
  final bool Function() _isHeldBack;
  final bool Function() _isInFront;
  final void Function(GivenTask task) _notify;
  final void Function(String taskId) _clear;

  late final List<StreamSubscription<void>> _listening;
  final List<GivenTask> _cards = [];

  /// Those whose channel has not loaded yet.
  final Map<String, TaskHistory> _waiting = {};
  bool _isConnected = false;
  bool _isDisposed = false;

  /// What to show in the app, the newest last.
  List<GivenTask> get cards => _isHeldBack() ? const [] : [..._cards];

  /// The person wants none of [cards] now. The tasks stay new in their lists.
  void later() => _dropWhere((_) => true);

  void opened(String taskId) => _dropWhere((task) => task.id == taskId);

  void _onStatus() {
    final was = _isConnected;
    _isConnected = _session.liveStatus.value.isConnected;
    if (_isConnected && !was) unawaited(look());
  }

  /// Looks for tasks that came while nothing could tell the app.
  Future<void> look() async {
    if (!_session.triesLater) return;
    try {
      for (final task in await _session.api.tasks.mine()) {
        if (_isDisposed) return;
        if (task.isNew && !_told.contains(task.id)) await _find(task.id);
      }
    } on ApiException {
      // An older server has none, and the next connection looks again.
    }
  }

  void _onNews(LiveUpdate update) {
    switch (update) {
      case LiveTaskGiven(:final taskId):
        unawaited(_find(taskId));
      case LiveTaskSeen(:final taskId):
        _told.remove(taskId);
        _waiting.remove(taskId);
        _dropWhere((task) => task.id == taskId);
        _clear(taskId);
      default:
    }
  }

  Future<void> _find(String taskId) async {
    try {
      final found = await _session.api.tasks.show(taskId);
      await _isReady();
      if (_isDisposed) return;
      _waiting[taskId] = found;
      _tellWaiting();
    } on ApiException {
      // It stands as new in its list.
    }
  }

  void _tellWaiting() {
    if (_waiting.isEmpty) return;
    for (final MapEntry(key: id, value: found) in _waiting.entries.toList()) {
      final task = found.task;
      final channel = _session.loadedChannel(task.channelId);
      final server = _session.servers
          .where((one) => one.id == task.serverId)
          .firstOrNull;
      if (channel == null || server == null) continue;
      _waiting.remove(id);
      final given = found.history
          .where((change) => change.step == TaskStep.given)
          .lastOrNull;
      final by = given?.by;
      final isBlocked = by != null && _session.hasBlocked(by);
      if (isBlocked || !_isWanted(task)) continue;
      final news = GivenTask(
        id: id,
        channelId: channel.id,
        channelName: channel.name,
        serverName: server.name,
        byName: given?.byName ?? 'Someone',
        title: task.title,
        due: task.due,
      );
      _told.add(id);
      _cards
        ..removeWhere((card) => card.id == id)
        ..add(news);
      _notify(news);
      notifyListeners();
    }
  }

  /// What is not wanted now stays untold, for the next time that the app looks.
  bool _isWanted(Task task) =>
      task.isNew &&
      !task.isDone &&
      !_isHeldBack() &&
      !(_isInFront() && _session.tasks.listed == task.channelId) &&
      !_settings.value.doNotDisturb &&
      _settings.value.levelFor(
            serverId: task.serverId,
            channelId: task.channelId,
          ) !=
          NotifyLevel.nothing;

  /// To call when streamer mode or do not disturb may have changed.
  void refresh() {
    notifyListeners();
    if (!_isHeldBack() && !_settings.value.doNotDisturb) unawaited(look());
  }

  void _dropWhere(bool Function(GivenTask task) test) {
    final gone = _cards.where(test).toList();
    if (gone.isEmpty) return;
    _cards.removeWhere(gone.contains);
    for (final task in gone) {
      _clear(task.id);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    for (final subscription in _listening) {
      unawaited(subscription.cancel());
    }
    _session.liveStatus.removeListener(_onStatus);
    _session.removeListener(_tellWaiting);
    super.dispose();
  }
}
