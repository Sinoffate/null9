import 'package:flutter/services.dart';

import 'system_notices.dart';

/// What the phone's own settings allow.
class PhoneState {
  const PhoneState({required this.mayNotify, required this.mayUseBattery});

  final bool mayNotify;

  /// Whether battery saving leaves the app alone. Otherwise the phone may cut its
  /// connection while it sleeps.
  final bool mayUseBattery;
}

/// What a phone does for an app that wants to stay connected without a screen.
abstract interface class Phone {
  /// Call once. [onWake] is for when the phone woke the app to look at its connection:
  /// it is on a new network, or the time given to [wakeIn] is over. The phone sleeps again
  /// once it completes. [onStopped] is for when the phone stopped what [hold] began.
  /// [onStopListening] is for "Stop" in the notification about the sound of a share.
  void listen({
    required Future<void> Function({required bool isNewNetwork}) onWake,
    required void Function() onStopped,
    required void Function() onStopListening,
  });

  /// Keeps the app running without a screen, also after the phone restarts. Answers
  /// whether that worked.
  Future<bool> hold();

  Future<void> release();

  Future<PhoneState> state();

  /// Asks the person, and completes once they answered.
  Future<void> askToNotify();

  Future<void> openNotificationSettings();

  Future<void> openBatterySettings();

  /// Keeps the phone from sleeping, at most this long.
  Future<void> stayAwake(Duration time);

  /// Wakes a sleeping phone after [time], in place of the time set before. Null is never.
  Future<void> wakeIn(Duration? time);

  /// Whether notifications leave out names and text while the phone is locked.
  Future<void> hideWhenLocked(bool hide);

  /// How long the screen has been off. Null while it is on, or when the app does not know.
  /// The answer stays on this device: never send, log or keep it.
  Future<Duration?> screenOffTime();
}

/// The other half is in `android/app/src/main/kotlin`.
class AndroidPhone implements Phone, SystemNotices {
  static const _background = MethodChannel('null9/background');
  static const _notices = MethodChannel('null9/notices');
  static const _screen = MethodChannel('null9/screen');

  @override
  void listen({
    required Future<void> Function({required bool isNewNetwork}) onWake,
    required void Function() onStopped,
    required void Function() onStopListening,
  }) => _background.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'wake':
        await onWake(isNewNetwork: call.arguments as bool);
      case 'stopped':
        onStopped();
      case 'stopListening':
        onStopListening();
    }
  });

  @override
  Future<bool> hold() async =>
      await _background.invokeMethod<bool>('hold') ?? false;

  @override
  Future<void> release() => _background.invokeMethod('release');

  @override
  Future<PhoneState> state() async {
    final state = await _background.invokeMapMethod<String, bool>('state');
    return PhoneState(
      mayNotify: state!['mayNotify']!,
      mayUseBattery: state['mayUseBattery']!,
    );
  }

  @override
  Future<void> askToNotify() => _background.invokeMethod('askToNotify');

  @override
  Future<void> openNotificationSettings() =>
      _background.invokeMethod('openNotificationSettings');

  @override
  Future<void> openBatterySettings() =>
      _background.invokeMethod('openBatterySettings');

  @override
  Future<void> stayAwake(Duration time) =>
      _background.invokeMethod('stayAwake', time.inMilliseconds);

  @override
  Future<void> wakeIn(Duration? time) =>
      _background.invokeMethod('wakeIn', time?.inMilliseconds);

  @override
  Future<void> hideWhenLocked(bool hide) =>
      _notices.invokeMethod('hideWhenLocked', hide);

  @override
  Future<Duration?> screenOffTime() async {
    final millis = await _screen.invokeMethod<int>('offTime');
    return millis == null ? null : Duration(milliseconds: millis);
  }

  @override
  Future<void> start({
    required void Function(int id) onOpened,
    required void Function(int id, String action) onAction,
  }) async {
    _notices.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'opened':
          onOpened(call.arguments as int);
        case 'action':
          final [id as int, action as String] = call.arguments as List;
          onAction(id, action);
      }
    });
    await clearAll();
  }

  @override
  Future<void> show(Notice notice) async {
    // A tap on the notification opens it already.
    final actions = notice.actions.where(
      (action) => action.id != NoticeAction.open.id,
    );
    final isAllowed = await _notices.invokeMethod<bool>('show', {
      'id': notice.id,
      'title': notice.title,
      'body': notice.body,
      'alerts': notice.alerts,
      'isPrivate': notice.isPrivate,
      'lockedTitle': notice.lockedTitle,
      'lockedBody': notice.lockedBody,
      'isSilent': notice.isSilent,
      'actionIds': [for (final action in actions) action.id],
      'actionLabels': [for (final action in actions) action.label],
    });
    if (!isAllowed!) throw StateError('The person turned notifications off.');
  }

  @override
  Future<void> clear(int id) => _notices.invokeMethod('clear', id);

  @override
  Future<void> clearAll() => _notices.invokeMethod('clearAll');
}
