import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import 'planned_event.dart';

/// The events of the servers that the person is on.
class PlannedEvents extends ChangeNotifier {
  PlannedEvents(this._api, {required this.areShownOn});

  final Null9Api _api;

  /// Whether the app shows the events of a server. It asks for none otherwise.
  final bool Function(String serverId) areShownOn;

  /// Tests set their own.
  DateTime Function() now = DateTime.now;

  final _lists = <String, List<PlannedEvent>>{};
  final _problems = <String, String>{};
  final _stale = <String>{};
  bool _isDisposed = false;

  /// Null before they have loaded.
  List<PlannedEvent>? of(String? serverId) => _lists[serverId];

  /// Those in a channel, on whichever server it is.
  Iterable<PlannedEvent> inChannel(String? channelId) => [
    for (final MapEntry(key: serverId, value: events) in _lists.entries)
      if (areShownOn(serverId))
        ...events.where((event) => event.channelId == channelId),
  ];

  /// Why they could not be loaded the last time, or null.
  String? problemOf(String? serverId) => _problems[serverId];

  PlannedEvent? find(String? serverId, String? eventId) =>
      of(serverId)?.where((event) => event.id == eventId).firstOrNull;

  /// Those that stand between the messages of a text channel, in that order.
  List<PlannedEvent> postsIn(String serverId, String channelId) {
    final time = now();
    return [
      for (final event in of(serverId) ?? const <PlannedEvent>[])
        if (event.post?.channelId == channelId && !event.isOver(time)) event,
    ]..sort((a, b) => a.post!.seq.compareTo(b.post!.seq));
  }

  /// The one that this person said yes to and that starts next, or runs.
  PlannedEvent? nextOn(String? serverId, DateTime now) => of(serverId)
      ?.where(
        (event) => event.isComing && !event.isCalledOff && !event.isOver(now),
      )
      .firstOrNull;

  /// From now on, what is here about a server may be out of date.
  void miss(String serverId) => _stale.add(serverId);

  /// Drops what is known about a server that the person left.
  void forget(String serverId) {
    _stale.remove(serverId);
    _loads.remove(serverId);
    _problems.remove(serverId);
    if (_lists.remove(serverId) != null) notifyListeners();
  }

  /// Loads the events of a server, unless they are here already.
  Future<void> look(String serverId) async {
    if (!areShownOn(serverId)) return;
    if (_lists.containsKey(serverId) && !_stale.contains(serverId)) return;
    await load(serverId);
  }

  /// The number of the last load of each server, so that an old answer can tell that it was
  /// replaced.
  final _loads = <String, int>{};
  int _count = 0;

  Future<void> load(String serverId) async {
    if (!areShownOn(serverId)) return;
    final load = _loads[serverId] = ++_count;
    bool isOld() => _isDisposed || _loads[serverId] != load;
    try {
      final events = await _api.plannedEvents(serverId);
      if (isOld()) return;
      _stale.remove(serverId);
      _problems.remove(serverId);
      _lists[serverId] = _inOrder(events);
    } on ApiException catch (error) {
      if (isOld()) return;
      _stale.add(serverId);
      _problems[serverId] = error.message;
    }
    notifyListeners();
  }

  /// Whether this person wants a reminder changed on another device. It does not say on which
  /// server the event is.
  void reminderChanged(String eventId) {
    for (final MapEntry(key: serverId, value: events) in [..._lists.entries]) {
      if (events.any((event) => event.id == eventId)) {
        unawaited(load(serverId));
      }
    }
  }

  Future<PlannedEvent> plan(
    String serverId,
    EventPlan plan, {
    required String nonce,
  }) async =>
      _keep(serverId, await _api.planEvent(serverId, plan, nonce: nonce));

  Future<PlannedEvent> change(
    String serverId,
    String eventId,
    EventPlan plan,
  ) async => _keep(serverId, await _api.changeEvent(eventId, plan));

  Future<void> callOff(String serverId, String eventId) async {
    await _api.callOffEvent(eventId);
    await load(serverId);
  }

  Future<void> removePost(String serverId, String eventId) async {
    await _api.removeEventPost(eventId);
    await load(serverId);
  }

  Future<void> answer(
    String serverId,
    String eventId, {
    required bool isComing,
    (String?,)? spot,
  }) async => _keep(
    serverId,
    await _api.answerEvent(eventId, isComing: isComing, spot: spot),
  );

  /// Asks to be told when a spot opens, or when any does if [spotId] is null.
  Future<void> standBy(
    String serverId,
    String eventId, {
    required bool isOn,
    String? spotId,
  }) async => _keep(
    serverId,
    await _api.standByAtEvent(eventId, isOn: isOn, spotId: spotId),
  );

  Future<void> setReminder(
    String serverId,
    String eventId, {
    required bool on,
  }) async => _keep(serverId, await _api.setEventReminder(eventId, on: on));

  PlannedEvent _keep(String serverId, PlannedEvent changed) {
    if (_isDisposed) return changed;
    final events = _lists[serverId];
    if (events == null) return changed;
    _lists[serverId] = _inOrder([
      for (final event in events)
        if (event.id != changed.id) event,
      changed,
    ]);
    notifyListeners();
    return changed;
  }

  static List<PlannedEvent> _inOrder(List<PlannedEvent> events) =>
      [...events]..sort((a, b) {
        final byStart = a.startsAt.compareTo(b.startsAt);
        return byStart != 0 ? byStart : a.id.compareTo(b.id);
      });

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
