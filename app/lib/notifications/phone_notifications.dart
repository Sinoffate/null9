import 'dart:async';

import 'package:flutter/widgets.dart';

import '../api/live_updates.dart';
import '../api/models.dart';
import '../api/server_address.dart';
import '../call/call_service.dart';
import '../events/planned_event.dart';
import '../game_votes/vote_notice.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'phone.dart';
import 'quiet_connection.dart';

/// Opens the connection that only carries notifications.
typedef QuietConnect = Future<LiveSocket> Function(
  ServerAddress address,
  String token, {
  required bool withStreams,
});

/// Notifications while the app is closed, on a phone. They are off until the person turns
/// them on, because the phone then shows that the app keeps running.
///
/// The app keeps one connection to the server at a time: the usual one while it is on
/// screen or in a call, and a [QuietConnection] otherwise.
class PhoneNotifications extends ChangeNotifier with WidgetsBindingObserver {
  PhoneNotifications({
    required this._phone,
    required this._device,
    required this._connect,
    required this._onNotices,
    required this._onEvents,
    required this._onVotes,
    required this._onTurnedOff,
  }) {
    _phone.listen(
      onWake: _onWake,
      onStopped: _onStopped,
      onStopListening: _stopListening,
    );
    unawaited(_phone.hideWhenLocked(!showsWhenLocked));
    WidgetsBinding.instance.addObserver(this);
    _lifecycle = WidgetsBinding.instance.lifecycleState;
    unawaited(refresh());
  }

  static const _on = 'phone_notifications';
  static const _whenLocked = 'notification_text_when_locked';

  final Phone _phone;
  final Settings _device;
  final QuietConnect _connect;

  /// [known] is what [Session.pause] answered.
  final void Function(Notices notices, Map<String, int> known) _onNotices;
  final void Function(List<EventNotice> notices) _onEvents;
  final void Function(List<VoteNotice> notices) _onVotes;
  final void Function() _onTurnedOff;

  Session? _session;

  /// Whether [use] was called: a phone that just started may not have looked yet.
  bool _isKnown = false;
  QuietConnection? _quiet;

  /// For the channels on the home screen: when a [quiet] connection was made, and what the
  /// server answered on it.
  void Function()? onQuietConnected;
  void Function(Json calls)? onCalls;

  /// The connection while the app is in the background, or null.
  QuietConnection? get quiet => _quiet;

  bool _isLookedAt = false;

  /// Whether the person looks at a page of the app that Flutter does not draw.
  set isLookedAt(bool isLookedAt) {
    _isLookedAt = isLookedAt;
    _apply();
  }

  AppLifecycleState? _lifecycle;
  bool _isHeld = false;
  bool _hasStopped = false;
  PhoneState? _state;

  bool get isOn => _device.choice<bool>(_on) ?? false;
  bool get showsWhenLocked => _device.choice<bool>(_whenLocked) ?? false;

  /// Whether the server chooses what to show, and so knows about do not disturb.
  bool get isQuiet => _quiet != null;

  /// Whether the phone refused to let the app run in the background, or ended that.
  bool get hasStopped => _hasStopped;

  /// What the phone allows. Null until it has answered.
  PhoneState? get state => _state;

  Future<void> setOn(bool on) async {
    if (on) await _phone.askToNotify();
    _device.setChoice(_on, on);
    if (!on) _onTurnedOff();
    await refresh();
  }

  void setShowsWhenLocked(bool shows) {
    _device.setChoice(_whenLocked, shows);
    unawaited(_phone.hideWhenLocked(!shows));
    notifyListeners();
  }

  Future<void> openNotificationSettings() => _phone.openNotificationSettings();
  Future<void> openBatterySettings() => _phone.openBatterySettings();

  /// Whose notifications these are, or null once they are signed out.
  void use(Session? session) {
    if (_isKnown && session == _session) return;
    _isKnown = true;
    _unhear();
    _quiet?.stop();
    _quiet = null;
    _session = session;
    session?.calls.state.addListener(_apply);
    session?.calls.watching.state.addListener(_apply);
    unawaited(refresh());
  }

  /// Looks at what the phone allows, and starts or stops running in the background.
  Future<void> refresh() async {
    final wanted = isOn && _session != null;
    if (wanted && !_isHeld) {
      final isHeld = await _phone.hold();
      // It may have been turned off while the phone started it.
      if (isOn && _session != null) {
        _isHeld = isHeld;
        _hasStopped = !isHeld;
      }
    } else if (!wanted && _isKnown) {
      _isHeld = false;
      await _phone.release();
    }
    _apply();
    _state = await _phone.state();
    notifyListeners();
  }

  void _unhear() {
    _session?.calls.state.removeListener(_apply);
    _session?.calls.watching.state.removeListener(_apply);
  }

  void _stopListening() => _session?.calls.watching.stopListening();

  void _apply() {
    final session = _session;
    if (session == null) return;
    final isAway =
        !_isLookedAt &&
        switch (_lifecycle) {
          // Null is for an app that the phone started without a screen.
          null ||
          AppLifecycleState.paused ||
          AppLifecycleState.detached => true,
          _ => false,
        };
    final inCall = session.calls.state.value.phase != CallPhase.idle;
    // Its keys come over the usual connection too.
    final isListening = session.calls.watching.state.value.isListening;
    final isQuiet = _isHeld && isAway && !inCall && !isListening;
    if (isQuiet == (_quiet != null)) return;
    if (isQuiet) {
      final known = session.pause();
      _quiet = QuietConnection(
        connect: () => _connect(
          session.address,
          session.api.token!,
          withStreams: _device.triesLater,
        ),
        phone: _phone,
        onNotices: (notices) => _onNotices(notices, known),
        onEvents: _onEvents,
        onVotes: _onVotes,
        onWarnings: (warnings) => session.healthWarnings.value = warnings,
        onSignedOut: session.askWhyEnded,
        onAccountDeleted: session.onAccountDeleted,
        onConnected: () => onQuietConnected?.call(),
        onCalls: (calls) => onCalls?.call(calls),
      );
      unawaited(_quiet!.connect());
    } else {
      _quiet!.stop();
      _quiet = null;
      session.resume();
    }
  }

  Future<void> _onWake({required bool isNewNetwork}) async =>
      _quiet?.connect(isNewNetwork: isNewNetwork);

  void _onStopped() {
    _isHeld = false;
    _hasStopped = true;
    _apply();
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    // The app now outlives its screen, but nobody should be heard without one.
    if (state == AppLifecycleState.detached) {
      unawaited(_session?.leaveCall());
      _stopListening();
    }
    _apply();
    // The person may come back from the phone's settings.
    if (state == AppLifecycleState.resumed) unawaited(refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _unhear();
    _quiet?.stop();
    super.dispose();
  }
}
