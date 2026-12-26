import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications_linux/flutter_local_notifications_linux.dart';
import 'package:flutter_local_notifications_windows/flutter_local_notifications_windows.dart';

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
  Future<void> start({required void Function(int id) onOpened}) async {
    await _plugin.initialize(
      settings: const LinuxInitializationSettings(defaultActionName: 'Open'),
      onDidReceiveNotificationResponse: (response) =>
          openNotice(response.id, onOpened),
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
  );

  @override
  Future<void> clear(int id) => _plugin.cancel(id: id);

  @override
  Future<void> clearAll() => _plugin.cancelAll();
}

class WindowsNotices implements SystemNotices {
  final _plugin = FlutterLocalNotificationsWindows();

  @override
  Future<void> start({required void Function(int id) onOpened}) async {
    final ready = await _plugin.initialize(
      settings: const WindowsInitializationSettings(
        appName: 'Null9',
        appUserModelId: 'io.github.sinoffate.null9',
        guid: '51c0b4fb-7331-4ba5-b4b4-31d030f0d559',
        // Without this, an app that is not an MSIX package can't clear its notices.
        groupName: 'messages',
      ),
      // Windows gives back the payload, but not the id.
      onDidReceiveNotificationResponse: (response) =>
          openNotice(int.tryParse(response.payload ?? ''), onOpened),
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
  );

  @override
  Future<void> clear(int id) => _plugin.cancel(id: id);

  @override
  Future<void> clearAll() => _plugin.cancelAll();
}

@visibleForTesting
void openNotice(int? id, void Function(int id) onOpened) {
  if (id == null) return;
  unawaited(_raiseWindow());
  onOpened(id);
}

/// The system does not bring the app to the front by itself. The other half is in
/// `linux/runner` and `windows/runner`.
Future<void> _raiseWindow() async {
  try {
    await const MethodChannel('null9/window').invokeMethod<void>('raise');
  } on PlatformException {
    // The message opens all the same.
  } on MissingPluginException {
    // So it does in a runner without the other half.
  }
}

/// Linux desktops may read the body as markup, which other people must not control.
@visibleForTesting
String escapeMarkup(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');
