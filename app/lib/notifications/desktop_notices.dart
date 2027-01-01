import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications_linux/flutter_local_notifications_linux.dart';
import 'package:flutter_local_notifications_windows/flutter_local_notifications_windows.dart';

import '../ui/raise_window.dart';
import 'system_notices.dart';

/// The system's notifications on this computer, or null where the app has none yet.
SystemNotices? desktopNotices() => switch (defaultTargetPlatform) {
  TargetPlatform.linux => LinuxNotices(),
  TargetPlatform.windows => WindowsNotices(),
  _ => null,
};

class LinuxNotices implements SystemNotices {
  final _plugin = LinuxFlutterLocalNotificationsPlugin();
  bool _readsMarkup = true;

  @override
  Future<void> start({
    required void Function(int id) onOpened,
    required void Function(int id, String action) onAction,
  }) async {
    await _plugin.initialize(
      settings: const LinuxInitializationSettings(defaultActionName: 'Open'),
      onDidReceiveNotificationResponse: (response) =>
          pressNotice(response.id, response.actionId, onOpened, onAction),
    );
    await _plugin.cancelAll();
    _readsMarkup = (await _plugin.getCapabilities()).bodyMarkup;
  }

  // The plugin keeps ids in a file, so it must not get any text as a payload.
  @override
  Future<void> show(Notice notice) => _plugin.show(
    id: notice.id,
    title: notice.title,
    body: _readsMarkup ? escapeMarkup(notice.body) : notice.body,
    notificationDetails: LinuxNotificationDetails(
      suppressSound: notice.isSilent || !notice.alerts,
      urgency: notice.isSilent ? LinuxNotificationUrgency.low : null,
      actions: [
        for (final NoticeAction(:id, :label) in notice.actions)
          LinuxNotificationAction(key: id, label: label),
      ],
    ),
  );

  @override
  Future<void> clear(int id) => _plugin.cancel(id: id);

  @override
  Future<void> clearAll() => _plugin.cancelAll();
}

class WindowsNotices implements SystemNotices {
  final _plugin = FlutterLocalNotificationsWindows();

  @override
  Future<void> start({
    required void Function(int id) onOpened,
    required void Function(int id, String action) onAction,
  }) async {
    final ready = await _plugin.initialize(
      settings: const WindowsInitializationSettings(
        appName: 'Null9',
        appUserModelId: 'io.github.sinoffate.null9',
        guid: '51c0b4fb-7331-4ba5-b4b4-31d030f0d559',
        // Without this, an app that is not an MSIX package can't clear its notices.
        groupName: 'messages',
      ),
      // Windows gives back the payload, but not the id.
      onDidReceiveNotificationResponse: (response) => answerNotice(
        response.payload ?? '',
        onOpened: onOpened,
        onAction: onAction,
      ),
    );
    if (!ready) throw StateError('Windows refused to start notifications.');
    await _plugin.cancelAll();
  }

  @override
  Future<void> show(Notice notice) => _plugin.show(
    id: notice.id,
    title: notice.title,
    body: notice.body,
    payload: '${notice.id}',
    notificationDetails: WindowsNotificationDetails(
      audio: notice.isSilent || !notice.alerts
          ? WindowsNotificationAudio.silent()
          : null,
      actions: [
        for (final NoticeAction(:id, :label) in notice.actions)
          WindowsAction(content: label, arguments: '${notice.id} $id'),
      ],
    ),
  );

  @override
  Future<void> clear(int id) => _plugin.cancel(id: id);

  @override
  Future<void> clearAll() => _plugin.cancelAll();
}

/// What Windows gives back: the id of a notice, and that of its button if one was pressed.
@visibleForTesting
void answerNotice(
  String payload, {
  required void Function(int id) onOpened,
  required void Function(int id, String action) onAction,
}) {
  final parts = payload.split(' ');
  pressNotice(
    int.tryParse(parts.first),
    parts.length == 2 ? parts.last : null,
    onOpened,
    onAction,
  );
}

/// [action] is null for a click on the notice itself.
@visibleForTesting
void pressNotice(
  int? id,
  String? action,
  void Function(int id) onOpened,
  void Function(int id, String action) onAction,
) {
  if (id == null) return;
  if (action != null && action != NoticeAction.open.id) {
    return onAction(id, action);
  }
  // The system does not bring the app to the front by itself.
  unawaited(raiseWindow());
  onOpened(id);
}

/// Linux desktops may read the body as markup, which other people must not control.
@visibleForTesting
String escapeMarkup(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');
