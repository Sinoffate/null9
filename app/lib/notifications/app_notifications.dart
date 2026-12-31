import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../api/live_updates.dart';
import '../api/models.dart';
import '../api/server_address.dart';
import '../direct/direct_messages.dart';
import '../events/event_notices.dart';
import '../events/planned_event.dart';
import '../screens/mentions.dart';
import '../state/app_model.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../tournaments/match_notices.dart';
import '../tournaments/tournaments.dart';
import '../ui/raise_window.dart';
import 'direct_notice.dart';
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
    required this._device,
    SystemNotices? system,
    this._phone,
    Future<LiveSocket> Function(ServerAddress address, String token)
        connectQuiet =
        connectQuiet,
    this._isInFront = _isAppInFront,
  }) : _store = ServerNotificationSettings(_device) {
    if (system != null) {
      _notifier = Notifier(
        system: system,
        settings: _store.settings,
        isOnScreen: (arrival) => _session?.isOnScreen(arrival.message) ?? false,
        open: (arrival) => _opened.add(arrival.message),
        openDirect: _onDirectOpened,
        textOf: (arrival) => readMentions(
          arrival.message.body,
          (id) => _session?.nameOf(id, serverId: arrival.serverId),
        ),
        isHeldBack: () => _app.streamerMode.holdsBack,
      );
      _events = EventNotices(
        notifier: _notifier!,
        settings: _store.settings,
        device: _device,
        session: () => _session,
        open: _openedEvents.add,
        isHeldBack: () => _app.streamerMode.holdsBack,
      );
      _matches = MatchNotices(
        notifier: _notifier!,
        settings: _store.settings,
        open: _openedMatches.add,
      );
      unawaited(_notifier!.start());
      if (_phone case final phone?) {
        this.phone = PhoneNotifications(
          phone: phone,
          device: _device,
          connect: connectQuiet,
          onNotices: (notices, known) => unawaited(
            _notifier!.replace(
              notices.messages,
              known,
              direct: notices.direct.where(_wantsDirect).toList(),
            ),
          ),
          onEvents: _onQuietEvents,
          onTurnedOff: _onTurnedOff,
        );
      }
    }
    _app.addListener(_onApp);
    _device.addListener(_useDirect);
    _app.streamerMode.addListener(_onStreamerMode);
    _onApp();
  }

  final Settings _device;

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
  EventNotices? _events;
  MatchNotices? _matches;

  /// Null on a computer.
  PhoneNotifications? phone;
  Session? _session;
  List<StreamSubscription<void>> _listening = const [];

  /// Messages that arrived before the settings were known.
  final Set<ArrivedMessage> _waiting = {};

  final _opened = _Clicks<Message>();
  final _openedChats = _Clicks<DirectChat>();
  final _openedEvents = _Clicks<EventNotice>();
  final _openedMatches = _Clicks<ReadyMatch>();

  /// Private conversations, as long as the app shows them.
  DirectMessages? _direct;
  List<StreamSubscription<void>> _listeningDirect = const [];

  /// Private messages that arrived before the settings were known.
  final Set<DirectArrival> _waitingDirect = {};

  /// Clicked before the conversation was there.
  String? _unopenedChat;

  NotificationSettingsStore get store => _store;

  /// Whether the system shows notifications. Null where the app has none yet.
  ValueListenable<bool>? get working => _notifier?.working;

  /// Messages whose notification was clicked.
  Stream<Message> get opened => _opened.stream;

  /// Events whose notification was clicked.
  Stream<EventNotice> get openedEvents => _openedEvents.stream;

  /// Private conversations whose notification was clicked.
  Stream<DirectChat> get openedChats => _openedChats.stream;

  /// Matches whose notification was clicked.
  Stream<ReadyMatch> get openedMatches => _openedMatches.stream;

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
    _opened.forget();
    _openedChats.forget();
    _openedEvents.forget();
    _openedMatches.forget();
    if (_session != null) {
      _events?.clearAll();
      _matches?.clearAll();
      unawaited(_notifier?.clearAll());
    }
    _session = session;
    _store.use(session?.api);
    _useDirect();
    if (session == null) return;
    session.addListener(_onCall);
    session.calls.watching.state.addListener(_onWatching);
    final notifier = _notifier;
    _listening = [
      session.notificationChanges.listen((_) => _store.load()),
      session.pokes.listen(_onPoke),
      if (notifier != null) ...[
        session.arrivals.listen(_onArrival),
        session.eventNotices.listen(_onEvent),
        session.readyMatches.listen(_onMatch),
        session.reads.listen((mark) => notifier.read(mark.id, mark.seq)),
        session.deletions.listen((id) {
          _waiting.removeWhere((arrival) => arrival.message.id == id);
          notifier.deleted(id);
        }),
        session.lostChannels.listen((id) {
          _waiting.removeWhere((arrival) => arrival.channel.id == id);
          notifier.lostChannel(id);
          _events!.lostChannel(id);
          _matches!.lostChannel(id);
        }),
      ],
    ];
  }

  /// Follows the private conversations. The person can turn on what is coming at any time.
  void _useDirect() {
    final direct = _notifier == null ? null : _session?.direct;
    if (direct == _direct) return;
    for (final subscription in _listeningDirect) {
      unawaited(subscription.cancel());
    }
    _direct?.removeListener(_openChat);
    _listeningDirect = const [];
    _waitingDirect.clear();
    _unopenedChat = null;
    _direct = direct;
    if (direct == null) return unawaited(_notifier?.clearDirect());
    direct.addListener(_openChat);
    _listeningDirect = [
      direct.arrivals.listen(_onDirectArrival),
      direct.cleared.listen((id) {
        _waitingDirect.removeWhere((arrival) => arrival.chat.id == id);
        unawaited(_notifier!.directCleared(id));
      }),
    ];
  }

  Future<void> _onDirectArrival(DirectArrival arrival) async {
    final DirectArrival(:chat, :message) = arrival;
    final session = _session!;
    if (phone?.isOn == false) return;
    _waitingDirect.add(arrival);
    await _store.current;
    if (!_waitingDirect.remove(arrival)) return;
    if (!chat.notifies ||
        (session.whisperChoices?.blocked.contains(message.authorId) ?? false) ||
        session.chatsInView.contains(chat)) {
      return;
    }
    final author = chat.others
        .where((one) => one.id == message.authorId)
        .firstOrNull;
    await _notifier!.directArrived(
      DirectNotice(
        chatId: chat.id!,
        number: message.number,
        author: author?.name ?? 'Someone',
        isGroup: chat.isGroup,
        isRequest: chat.state == DirectState.request,
      ),
      message.at,
    );
  }

  DirectChat? _chatOf(String id) =>
      _direct?.chats.where((chat) => chat.id == id).firstOrNull;

  /// The server chose it, but what this device knows counts too.
  bool _wantsDirect(DirectNotice notice) =>
      _direct != null && (_chatOf(notice.chatId)?.notifies ?? true);

  void _onDirectOpened(String id) {
    _unopenedChat = id;
    _openChat();
  }

  void _openChat() {
    final id = _unopenedChat;
    if (id == null) return;
    if (_chatOf(id) case final chat?) {
      _unopenedChat = null;
      _openedChats.add(chat);
    }
  }

  void _onStreamerMode() {
    if (!_app.streamerMode.holdsBack) return _events?.showHeld();
    _events?.hold();
    _matches?.clearAll();
    unawaited(_notifier?.hold());
    unawaited(_notifier?.clearPoke());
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

  /// The person closed the window about their pokes.
  void pokesSeen() => unawaited(_notifier?.clearPoke());

  /// Once nothing runs in the background, nothing would hide them on a locked phone.
  void _onTurnedOff() {
    _waiting.clear();
    _events!.clearAll();
    _waitingDirect.clear();
    _matches!.clearAll();
    unawaited(_notifier!.clearAll());
  }

  Future<void> _onArrival(ArrivedMessage arrival) async {
    if (phone?.isOn == false) return;
    _waiting.add(arrival);
    await _store.current;
    if (_waiting.remove(arrival)) await _notifier!.arrived(arrival);
  }

  Future<void> _onEvent(EventNotice notice) async {
    if (phone?.isOn == false) return;
    final session = _session;
    await _store.current;
    if (session == _session) _events!.arrived(notice);
  }

  /// Tells someone who is looking at another app. In Null9 it shows by itself.
  Future<void> _onMatch(ReadyMatch match) async {
    final session = _session;
    await _store.current;
    if (session != _session ||
        _isInFront() ||
        phone?.isOn == false ||
        _app.streamerMode.holdsBack ||
        _store.settings.value.doNotDisturb) {
      return;
    }
    _matches!.show(match);
  }

  void _onQuietEvents(List<EventNotice> notices) =>
      _events!.replace((_session?.triesLater ?? false) ? notices : const []);

  void dispose() {
    _app.removeListener(_onApp);
    _device.removeListener(_useDirect);
    _direct?.removeListener(_openChat);
    for (final subscription in _listeningDirect) {
      unawaited(subscription.cancel());
    }
    _app.streamerMode.removeListener(_onStreamerMode);
    _session?.removeListener(_onCall);
    _session?.calls.watching.state.removeListener(_onWatching);
    for (final subscription in _listening) {
      unawaited(subscription.cancel());
    }
    phone?.dispose();
    _store.use(null);
    _opened.close();
    _openedEvents.close();
    _openedMatches.close();
    _openedChats.close();
  }
}

/// What the person clicked. Keeps the last one until there is a screen to open it on.
class _Clicks<T extends Object> {
  T? _waiting;
  late final StreamController<T> _controller = StreamController<T>.broadcast(
    onListen: () {
      if (_waiting case final clicked?) _controller.add(clicked);
      _waiting = null;
    },
  );

  Stream<T> get stream => _controller.stream;

  void add(T clicked) =>
      _controller.hasListener ? _controller.add(clicked) : _waiting = clicked;
  void forget() => _waiting = null;
  void close() => unawaited(_controller.close());
}
