import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../api/live_updates.dart';
import '../api/models.dart';
import '../live_alerts/live_card.dart';
import '../live_alerts/live_follows.dart';
import '../screens/mentions.dart';
import '../state/app_model.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../ui/raise_window.dart';
import 'notification_settings.dart';
import 'notifier.dart';
import 'phone.dart';
import 'phone_notifications.dart';
import 'server_settings.dart';
import 'system_notices.dart';

/// Notifications for whoever is signed in to the app.
class AppNotifications {
  /// [system] is null where the app can't show notifications yet. The settings
  /// still work there, because they count on the person's other devices.
  /// [phone] is for a device that stops apps in the background.
  AppNotifications({
    required this._app,
    required Settings device,
    SystemNotices? system,
    this._phone,
    QuietConnect connectQuiet = connectQuiet,
    this._isInFront = _isAppInFront,
  }) : _store = ServerNotificationSettings(device) {
    follows = LiveFollows(_store, device);
    if (system != null) {
      _notifier = Notifier(
        system: system,
        settings: _store.settings,
        isOnScreen: (arrival) => _session?.isOnScreen(arrival.message) ?? false,
        open: (arrival) => _open(arrival.message),
        textOf: (arrival) => readMentions(
          arrival.message.body,
          (id) => _session?.nameOf(id, serverId: arrival.serverId),
        ),
        isHeldBack: (arrival) => arrival.isStream
            ? _app.streamerMode.holdsLive
            : _app.streamerMode.holdsBack,
        namesNobody: () => _app.streamerMode.isOn,
      );
      unawaited(_notifier!.start());
      if (_phone case final phone?) {
        this.phone = PhoneNotifications(
          phone: phone,
          device: device,
          connect: connectQuiet,
          onNotices: (notices, known) =>
              unawaited(_notifier!.replace(notices, known)),
          onTurnedOff: _onTurnedOff,
        );
      }
    }
    _app.addListener(_onApp);
    _app.streamerMode.addListener(_onStreamerMode);
    _onApp();
  }

  final AppModel _app;
  final bool Function() _isInFront;

  static bool _isAppInFront() =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  final Phone? _phone;
  bool _asksStillThere = false;

  /// The end of a call that has a notification.
  FailedCall? _toldOf;

  /// Whether a viewer waits for an answer.
  bool _isAsked = false;
  final ServerNotificationSettings _store;
  Notifier? _notifier;

  /// Null on a computer.
  PhoneNotifications? phone;
  Session? _session;
  List<StreamSubscription<void>> _listening = const [];

  /// Messages that arrived before the settings were known.
  final Set<ArrivedMessage> _waiting = {};

  /// Clicked before there was a screen to open it on.
  Message? _unopened;
  late final StreamController<Message> _opened =
      StreamController<Message>.broadcast(
        onListen: () {
          if (_unopened case final message?) _opened.add(message);
          _unopened = null;
        },
      );

  void _open(Message message) =>
      _opened.hasListener ? _opened.add(message) : _unopened = message;

  NotificationSettingsStore get store => _store;

  /// Whose streams the person hears about.
  late final LiveFollows follows;

  /// Who went live just now, for a card in Null9. The newest is last.
  ValueListenable<List<LiveNews>> get liveNews => _liveNews;
  final _liveNews = ValueNotifier(const <LiveNews>[]);
  static const _mostCards = 3;

  /// False beside a game, where the edge bar is all that shows of Null9.
  bool hasRoomForCards = true;

  void closeLive(LiveNews news) => _liveNews.value = [
    for (final other in _liveNews.value)
      if (other != news) other,
  ];

  /// Whether the system shows notifications. Null where the app has none yet.
  ValueListenable<bool>? get working => _notifier?.working;

  /// Messages whose notification was clicked.
  Stream<Message> get opened => _opened.stream;

  void _onApp() {
    final session = _app.session;
    if (!_app.isStarting) phone?.use(session);
    if (session == _session) return;
    for (final subscription in _listening) {
      unawaited(subscription.cancel());
    }
    _listening = const [];
    _session?.removeListener(_onCall);
    _session?.calls.watching.state.removeListener(_onWatching);
    _isAsked = false;
    _toldOf = null;
    _asksStillThere = false;
    _waiting.clear();
    _unopened = null;
    _liveNews.value = const [];
    if (_session != null) unawaited(_notifier?.clearAll());
    _session = session;
    _store.use(session?.api);
    if (session == null) return;
    session.addListener(_onCall);
    session.calls.watching.state.addListener(_onWatching);
    final notifier = _notifier;
    _listening = [
      session.notificationChanges.listen((_) => _store.load()),
      session.pokes.listen(_onPoke),
      session.liveStarts.listen(_onLive),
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

  void _onStreamerMode() {
    if (!_app.streamerMode.isOn) return;
    _liveNews.value = [
      for (final news in _liveNews.value)
        if (!news.isNamed && !_app.streamerMode.holdsLive) news,
    ];
    unawaited(_notifier?.hold());
    if (_app.streamerMode.holdsBack) unawaited(_notifier?.clearPoke());
  }

  /// Tells someone who is looking at another app that nobody hears them any more.
  void _onCall() {
    final failed = _session?.failedCall;
    if (failed == _toldOf) return;
    if (_toldOf != null) unawaited(_notifier?.clearCall());
    _toldOf = null;
    if (failed == null || !failed.wasIn || failed.trouble == null) return;
    if (_isInFront() || phone?.isOn == false) return;
    _toldOf = failed;
    unawaited(_notifier?.tookOutOfCall());
  }

  /// How long a phone's screen has been off, for the away channel. Null too where a
  /// notification could not ask the person first, so that nobody is moved unasked.
  Future<Duration?> screenOffTime() async {
    final phone = this.phone;
    if (phone == null || !phone.isOn || phone.state?.mayNotify != true) {
      return null;
    }
    return _phone!.screenOffTime();
  }

  /// Follows whether the app asks someone if they are still there. A phone needs a
  /// notification for that while Null9 is not on screen. [isHeard] is whether others would
  /// hear them now.
  void stillThere({required bool isAsking, required bool isHeard}) {
    if (phone == null || isAsking == _asksStillThere) return;
    if (isAsking && _isInFront()) return;
    _asksStillThere = isAsking;
    unawaited(
      isAsking
          ? _notifier!.askStillThere(isHeard: isHeard)
          : _notifier!.clearStillThere(),
    );
  }

  /// Tells someone who is looking at another app that a viewer waits for an answer.
  void _onWatching() {
    final asks =
        _session?.calls.watching.state.value.own?.questions.isNotEmpty ?? false;
    if (asks == _isAsked) return;
    _isAsked = asks;
    if (!asks) {
      unawaited(_notifier?.clearAsked());
    } else if (!_isInFront() && phone?.isOn != false) {
      unawaited(_notifier?.askedToWatch());
    }
  }

  /// Tells someone who is looking at another app. The window about it waits in Null9.
  Future<void> _onPoke(LivePoke poke) async {
    final session = _session;
    await _store.current;
    if (session != _session ||
        _isInFront() ||
        _app.streamerMode.holdsBack ||
        _store.settings.value.doNotDisturb) {
      return;
    }
    unawaited(flashWindow());
    if (phone?.isOn == false) return;
    unawaited(_notifier?.poked(poke.name, poke.message));
  }

  /// Says that someone went live, in Null9 while the person looks at it.
  Future<void> _onLive(ArrivedMessage stream) async {
    final session = _session;
    await _store.current;
    if (session != _session) return;
    if (!_isInFront() || !hasRoomForCards) {
      if (phone?.isOn == false) return;
      return _notifier?.arrived(stream);
    }
    final settings = _store.settings.value;
    final level = settings.levelFor(
      serverId: stream.serverId,
      channelId: stream.channel.id,
    );
    if (settings.doNotDisturb ||
        level == NotifyLevel.nothing ||
        _app.streamerMode.holdsLive) {
      return;
    }
    final all = [
      ..._liveNews.value,
      LiveNews(stream, isNamed: !_app.streamerMode.isOn),
    ];
    _liveNews.value = all.sublist(max(0, all.length - _mostCards));
  }

  /// The person closed the window about their pokes.
  void pokesSeen() => unawaited(_notifier?.clearPoke());

  /// Once nothing runs in the background, nothing would hide them on a locked phone.
  void _onTurnedOff() {
    _waiting.clear();
    unawaited(_notifier!.clearAll());
  }

  Future<void> _onArrival(ArrivedMessage arrival) async {
    if (phone?.isOn == false) return;
    _waiting.add(arrival);
    await _store.current;
    if (_waiting.remove(arrival)) await _notifier!.arrived(arrival);
  }

  void dispose() {
    _app.removeListener(_onApp);
    _app.streamerMode.removeListener(_onStreamerMode);
    _session?.removeListener(_onCall);
    _session?.calls.watching.state.removeListener(_onWatching);
    for (final subscription in _listening) {
      unawaited(subscription.cancel());
    }
    phone?.dispose();
    follows.dispose();
    _liveNews.dispose();
    _store.use(null);
    unawaited(_opened.close());
  }
}
