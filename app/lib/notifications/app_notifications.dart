import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../screens/mentions.dart';
import '../state/app_model.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'notification_settings.dart';
import 'notifier.dart';
import 'server_settings.dart';
import 'system_notices.dart';

/// Notifications for whoever is signed in to the app.
class AppNotifications {
  /// [system] is null where the app can't show notifications yet. The settings
  /// still work there, because they count on the person's other devices.
  AppNotifications({
    required this._app,
    required Settings device,
    SystemNotices? system,
  }) : _store = ServerNotificationSettings(device) {
    if (system != null) {
      _notifier = Notifier(
        system: system,
        settings: _store.settings,
        isOnScreen: (arrival) => _session?.isOnScreen(arrival.message) ?? false,
        open: (arrival) => _opened.add(arrival.message),
        textOf: (arrival) => readMentions(
          arrival.message.body,
          (id) => _session?.nameOf(id, serverId: arrival.serverId),
        ),
      );
      unawaited(_notifier!.start());
    }
    _app.addListener(_onApp);
    _onApp();
  }

  final AppModel _app;
  final ServerNotificationSettings _store;
  Notifier? _notifier;
  Session? _session;
  List<StreamSubscription<void>> _listening = const [];

  /// Messages that arrived before the settings were known.
  final Set<ArrivedMessage> _waiting = {};
  final _opened = StreamController<Message>.broadcast();

  NotificationSettingsStore get store => _store;

  /// Whether the system shows notifications. Null where the app has none yet.
  ValueListenable<bool>? get working => _notifier?.working;

  /// Messages whose notification was clicked.
  Stream<Message> get opened => _opened.stream;

  void _onApp() {
    final session = _app.session;
    if (session == _session) return;
    for (final subscription in _listening) {
      unawaited(subscription.cancel());
    }
    _listening = const [];
    _waiting.clear();
    if (_session != null) unawaited(_notifier?.clearAll());
    _session = session;
    _store.use(session?.api);
    if (session == null) return;
    final notifier = _notifier;
    _listening = [
      session.notificationChanges.listen((_) => _store.load()),
      if (notifier != null) ...[
        session.arrivals.listen(_onArrival),
        session.reads.listen((mark) => notifier.read(mark.id, mark.seq)),
        session.deletions.listen((id) {
          _waiting.removeWhere((arrival) => arrival.message.id == id);
          notifier.deleted(id);
        }),
        session.lostChannels.listen((id) {
          _waiting.removeWhere((arrival) => arrival.channel.id == id);
          notifier.lostChannel(id);
        }),
      ],
    ];
  }

  Future<void> _onArrival(ArrivedMessage arrival) async {
    _waiting.add(arrival);
    await _store.current;
    if (_waiting.remove(arrival)) await _notifier!.arrived(arrival);
  }

  void dispose() {
    _app.removeListener(_onApp);
    for (final subscription in _listening) {
      unawaited(subscription.cancel());
    }
    _store.use(null);
    unawaited(_opened.close());
  }
}
