import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import '../state/settings.dart';
import 'notification_settings.dart';

/// Keeps the settings on the server that the person is signed in to, apart from
/// whether to hide the text, which stays on this device.
class ServerNotificationSettings implements NotificationSettingsStore {
  ServerNotificationSettings(this._device);

  static const _hideText = 'hide_notification_text';
  static const _pause = Duration(seconds: 10);

  final Settings _device;
  Null9Api? _api;

  late final _settings = ValueNotifier(_unknown);
  final _isLoaded = ValueNotifier(false);
  var _current = Completer<void>();
  Timer? _retry;

  /// Changes with every load, so that an old answer can tell it was replaced.
  int _attempt = 0;

  NotificationSettings get _unknown =>
      NotificationSettings(hideText: _device.choice<bool>(_hideText) ?? false);

  @override
  ValueListenable<NotificationSettings> get settings => _settings;

  @override
  ValueListenable<bool> get isLoaded => _isLoaded;

  /// Completes once [settings] are as on the server. Until then, someone's do not
  /// disturb may not be known.
  Future<void> get current => _current.future;

  /// Whose settings these are, or null once they are signed out.
  void use(Null9Api? api) {
    _attempt++;
    _retry?.cancel();
    _api = api;
    if (_current.isCompleted) _current = Completer();
    _settings.value = _unknown;
    _isLoaded.value = false;
  }

  /// Gets the settings from the server, and tries again until that works.
  Future<void> load() async {
    final api = _api;
    if (api == null) return;
    final attempt = ++_attempt;
    _retry?.cancel();
    if (_current.isCompleted) _current = Completer();
    final NotificationSettings found;
    try {
      found = await api.notificationSettings();
    } on ApiException {
      if (attempt == _attempt) _retry = Timer(_pause, load);
      return;
    }
    if (attempt != _attempt) return;
    _settings.value = found.copyWith(hideText: _settings.value.hideText);
    _isLoaded.value = true;
    _current.complete();
  }

  Future<void> _save(
    Future<void> Function(Null9Api api) send,
    NotificationSettings Function(NotificationSettings old) change,
  ) async {
    final api = _api!;
    await send(api);
    if (api != _api) return;
    _settings.value = change(_settings.value);
    // An answer that is on its way may be from before this change.
    if (!_current.isCompleted) unawaited(load());
  }

  @override
  Future<void> setDoNotDisturb(bool on) => _save(
    (api) => api.setDoNotDisturb(on),
    (old) => old.copyWith(doNotDisturb: on),
  );

  @override
  Future<void> setAcceptsPokes(bool on) => _save(
    (api) => api.setAcceptsPokes(on),
    (old) => old.copyWith(acceptsPokes: on),
  );

  @override
  Future<void> setEventReminders(bool on) => _save(
    (api) => api.setEventReminders(on),
    (old) => old.copyWith(eventReminders: on),
  );

  @override
  Future<void> setHideText(bool on) async {
    _device.setChoice(_hideText, on);
    _settings.value = _settings.value.copyWith(hideText: on);
  }

  @override
  Future<void> setServer(String serverId, NotifyLevel level) => _save(
    (api) => api.setServerNotifications(serverId, level),
    (old) => old.withServer(serverId, level),
  );

  @override
  Future<void> setChannel(String channelId, NotifyLevel? level) => _save(
    (api) => api.setChannelNotifications(channelId, level),
    (old) => old.withChannel(channelId, level),
  );

  @override
  Future<void> muteServer(String serverId, bool on) => _save(
    (api) => api.muteServer(serverId, on),
    (old) => old.withServerMuted(serverId, on),
  );

  @override
  Future<void> muteChannel(String channelId, bool on) => _save(
    (api) => api.muteChannel(channelId, on),
    (old) => old.withChannelMuted(channelId, on),
  );

  @override
  Future<void> followStreams(String userId, bool on) => _save(
    (api) => api.followStreams(userId, on),
    (old) => old.withStreamFollow(userId, on),
  );
}
