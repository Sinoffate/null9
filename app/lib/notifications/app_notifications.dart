import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../hotkeys/hotkey_choices.dart';
import '../rounds/call_rounds.dart';
import '../message_body/plain_words.dart';
import '../timer/call_timers.dart';
import '../streamer_mode/streamer_mode.dart';
import '../call_signs/knocks.dart';
import '../api/live_updates.dart';
import '../api/models.dart';
import '../channel_copy/channel_copies.dart';
import '../channel_copy/save_copy_dialog.dart' show copyInWords;
import '../direct/direct_messages.dart';
import '../events/event_notices.dart';
import '../game_votes/game_vote.dart';
import '../game_votes/vote_notice.dart';
import '../game_votes/vote_notices.dart';
import '../events/planned_event.dart';
import '../live_alerts/live_card.dart';
import '../live_alerts/live_follows.dart';
import '../read_aloud/read_aloud.dart';
import '../state/app_model.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../incidents/incident.dart';
import '../incidents/incident_news.dart';
import '../tasks/task_news.dart';
import '../tournaments/match_notices.dart';
import '../tournaments/tournaments.dart';
import '../ui/raise_window.dart';
import 'direct_notice.dart';
import 'host_warnings.dart';
import 'notification_settings.dart';
import 'notice_text.dart';
import 'notifier.dart';
import 'phone.dart';
import 'phone_notifications.dart';
import 'quiet_connection.dart';
import 'server_settings.dart';
import 'system_notices.dart';

/// A button of the notification of the sleep timer.
enum SleepAnswer { stay, leave }

enum _SleepNotice { leaving, left }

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
    QuietConnect connectQuiet = connectQuiet,
    this._isInFront = _isAppInFront,
    this.readAloud,
  }) : _store = ServerNotificationSettings(_device) {
    follows = LiveFollows(_store, _device);
    if (system != null) {
      _notifier = Notifier(
        system: system,
        settings: _store.settings,
        isOnScreen: (arrival) => _session?.isOnScreen(arrival.message) ?? false,
        open: (arrival) => _opened.add(arrival.message),
        openBadge: () => _badgeOpened.add(null),
        openHealth: () => _healthOpened.add(null),
        openCopy: () {
          if (_copyShown case final channelId?) _copiesOpened.add(channelId);
        },
        openDirect: _onDirectOpened,
        openTask: _openedTasks.add,
        openIncident: _openedIncidents.add,
        textOf: _textOf,
        isHeldBack: () => _app.streamerMode.holdsBack,
        isLiveHeldBack: () => _app.streamerMode.holdsLive,
        namesNobody: () => _app.streamerMode.isOn,
        onKnock: _onKnockAnswer,
        onSleepAnswer: ({required stays}) =>
            _sleepAnswers.add(stays ? SleepAnswer.stay : SleepAnswer.leave),
      );
      _events = EventNotices(
        notifier: _notifier!,
        settings: _store.settings,
        device: _device,
        session: () => _session,
        open: _openedEvents.add,
        isHeldBack: () => _app.streamerMode.holdsBack,
        isLiveHeldBack: () => _app.streamerMode.holdsLive,
        namesNobody: () => _app.streamerMode.isOn,
      );
      _votes = VoteNotices(
        notifier: _notifier!,
        settings: _store.settings,
        device: _device,
        session: () => _session,
        open: _openedVotes.add,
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
          onNotices: _onNotices,
          onEvents: _onQuietEvents,
          onVotes: _onQuietVotes,
          onTurnedOff: _onTurnedOff,
        );
      }
    }
    if (_notifier case final notifier?) {
      _warnings = HostWarnings(
        device: _device,
        mayShow: _mayWarn,
        show: (warning) => unawaited(notifier.warned(warning)),
        clear: (about) => unawaited(notifier.clearWarning(about)),
      );
      _mayWarnNow = Listenable.merge([
        _device,
        _store.settings,
        _store.isLoaded,
        _app.streamerMode,
      ])..addListener(_warnings!.tell);
    }
    _app.addListener(_onApp);
    _device.addListener(_useDirect);
    _app.streamerMode.addListener(_onStreamerMode);
    _store.settings.addListener(_onSettings);
    _onApp();
  }

  final Settings _device;

  final AppModel _app;

  /// Reads messages out loud. This only hands it to the settings and the hotkeys.
  final ReadAloud? readAloud;
  final bool Function() _isInFront;

  static bool _isAppInFront() =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  final Phone? _phone;
  bool _asksStillThere = false;

  /// The end of a call that has a notification.
  FailedCall? _toldOf;

  /// Whether a ready check has a notification.
  bool _asksReady = false;

  /// Whether a viewer waits for an answer.
  bool _isAsked = false;
  final ServerNotificationSettings _store;
  Notifier? _notifier;
  EventNotices? _events;
  VoteNotices? _votes;
  MatchNotices? _matches;

  /// Null on a computer.
  PhoneNotifications? phone;
  Session? _session;
  List<StreamSubscription<void>> _listening = const [];

  /// Messages that arrived before the settings were known.
  final Set<ArrivedMessage> _waiting = {};

  final _opened = _Clicks<Message>();
  final _healthOpened = _Clicks<void>();
  final _badgeOpened = _Clicks<void>();
  final _copiesOpened = _Clicks<String>();

  /// The channel whose copy the last notice was about.
  String? _copyShown;

  String _textOf(ArrivedMessage arrival) => arrival.message.news != null
      // A stranger wrote it, so none of it means anything.
      ? arrival.message.words
      : plainWords(
          arrival.message.words,
          (id) => _session?.nameOf(id, serverId: arrival.serverId),
          triesLater: _device.triesLater,
        );

  /// Both are null where the app shows no notifications.
  HostWarnings? _warnings;
  Listenable? _mayWarnNow;

  bool _mayWarn() =>
      _session!.triesLater &&
      phone?.isOn != false &&
      !_app.streamerMode.holdsBack &&
      (phone?.isQuiet == true ||
          _store.isLoaded.value && !_store.settings.value.doNotDisturb);

  void _onWarnings() => _warnings?.hear(_session!.healthWarnings.value);

  final _openedChats = _Clicks<DirectChat>();
  final _openedEvents = _Clicks<EventNotice>();
  final _openedVotes = _Clicks<VoteNotice>();
  final _openedMatches = _Clicks<ReadyMatch>();

  /// Private conversations, as long as the app shows them.
  DirectMessages? _direct;
  List<StreamSubscription<void>> _listeningDirect = const [];

  /// Private messages that arrived before the settings were known.
  final Set<DirectArrival> _waitingDirect = {};

  /// Clicked before the conversation was there.
  String? _unopenedChat;

  late final ToldOnce _told = ToldOnce.tasks(_device);
  late final ToldOnce _toldIncidents = ToldOnce.incidents(_device);
  final _openedIncidents = _Clicks<ToldIncident>();

  /// What broke and is for this person. Null while nobody is signed in.
  IncidentNews? incidentNews;
  final _openedTasks = _Clicks<GivenTask>();

  /// The tasks that others give this person. Null while nobody is signed in.
  TaskNews? taskNews;

  final _openedChannels = StreamController<String>.broadcast();

  /// Voice channels to show, because a notification about a knock was clicked.
  Stream<String> get openedChannels => _openedChannels.stream;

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

  /// Tells when the notification of a badge was clicked.
  Stream<void> get badgeOpened => _badgeOpened.stream;

  /// What broke, from the notifications that were clicked.
  Stream<ToldIncident> get openedIncidents => _openedIncidents.stream;

  /// Tasks whose notification was clicked.
  Stream<GivenTask> get openedTasks => _openedTasks.stream;

  /// Events whose notification was clicked.
  Stream<EventNotice> get openedEvents => _openedEvents.stream;

  /// What the person clicked about a vote on a game night.
  Stream<VoteNotice> get openedVotes => _openedVotes.stream;

  /// Warnings about the machine whose notification was clicked.
  Stream<void> get healthOpened => _healthOpened.stream;

  /// Private conversations whose notification was clicked.
  Stream<DirectChat> get openedChats => _openedChats.stream;

  /// Channels whose copy ended, from the notifications about that.
  Stream<String> get copiesOpened => _copiesOpened.stream;

  /// Says how a copy of a channel ended, if nobody saw that.
  Future<void> copyEnded(ChannelCopy copy) async {
    if (_store.settings.value.doNotDisturb || _app.streamerMode.holdsBack) {
      return;
    }
    _copyShown = copy.channelId;
    await _notifier?.copyEnded(copyInWords(copy), copy.channelName);
  }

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
    _session?.rounds.removeListener(_onRound);
    _session?.healthWarnings.removeListener(_onWarnings);
    _warnings?.hear(const []);
    _session?.knocks.removeListener(_onKnocks);
    _isAsked = _asksReady = false;
    _toldOf = null;
    _asksStillThere = false;
    _sleep = null;
    _waiting.clear();
    _liveNews.value = const [];
    _opened.forget();
    _healthOpened.forget();
    _badgeOpened.forget();
    _copiesOpened.forget();
    _copyShown = null;
    _openedChats.forget();
    _openedEvents.forget();
    _openedVotes.forget();
    _openedMatches.forget();
    _openedTasks.forget();
    taskNews?.dispose();
    taskNews = null;
    _openedIncidents.forget();
    incidentNews?.dispose();
    incidentNews = null;
    if (_session != null) {
      _events?.clearAll();
      _votes?.clearAll();
      _matches?.clearAll();
      unawaited(_notifier?.clearAll());
    }
    _session = session;
    _store.use(session?.api);
    _useDirect();
    if (session == null) return;
    session.addListener(_onCall);
    session.healthWarnings.addListener(_onWarnings);
    _onWarnings();
    session.calls.watching.state.addListener(_onWatching);
    session.rounds.addListener(_onRound);
    taskNews = TaskNews(
      session,
      told: _told,
      settings: _store.settings,
      isReady: () => _store.current,
      isHeldBack: () => _app.streamerMode.holdsBack,
      isInFront: _isInFront,
      notify: _onTask,
      clear: (id) => unawaited(_notifier?.clearTask(id)),
    );
    incidentNews = IncidentNews(
      session,
      told: _toldIncidents,
      settings: _store.settings,
      isReady: () => _store.current,
      isHeldBack: () => _app.streamerMode.holdsBack,
      isInFront: _isInFront,
      notify: _onIncident,
      clear: (id) => unawaited(_notifier?.clearIncident(id)),
    );
    session.knocks.addListener(_onKnocks);
    final notifier = _notifier;
    _listening = [
      session.notificationChanges.listen((_) => _store.load()),
      session.pokes.listen(_onPoke),
      session.reportUpdates.listen(_onReport),
      session.liveStarts.listen(_onLive),
      session.eventNotices.listen(_onEvent),
      session.rounds.news.listen(_onAskedReady),
      session.voteNotices.listen(_onVote),
      session.timer.news.listen(_onTimer),
      session.knocks.news.listen(_onKnock),
      if (notifier != null) ...[
        session.arrivals.listen(_onArrival),
        session.readyMatches.listen(_onMatch),
        session.reads.listen((mark) {
          notifier.read(mark.id, mark.seq);
          _events!.readChannel(mark.id);
        }),
        session.deletions.listen((id) {
          _waiting.removeWhere((arrival) => arrival.message.id == id);
          notifier.deleted(id);
          _events!.deleted(id);
          _votes!.deleted(id);
        }),
        session.messageChanges.listen((message) {
          final state = message?.gameVote?.state;
          if (state != null && state != VoteState.tie) {
            _votes!.decided(message!.id);
          }
        }),
        session.lostChannels.listen((id) {
          _waiting.removeWhere((arrival) => arrival.channel.id == id);
          notifier.lostChannel(id);
          _events!.lostChannel(id);
          _votes!.lostChannel(id);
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

  /// Tells someone who is looking at another app. The card about it waits in Null9.
  void _onTask(GivenTask task) {
    if (_isInFront() || phone?.isOn == false) return;
    unawaited(_notifier?.taskGiven(task));
  }

  void _onIncident(ToldIncident incident) {
    if (_isInFront() || phone?.isOn == false) return;
    unawaited(_notifier?.broke(incident));
  }

  void _onNotices(Notices notices, Map<String, int> known) {
    unawaited(
      _notifier!.replace(
        notices.messages,
        known,
        direct: notices.direct.where(_wantsDirect).toList(),
      ),
    );
    if (!_device.triesLater) return;
    unawaited(
      _notifier!.replaceTasks(
        notices.tasks,
        isNews: (task) {
          final isNews = !_told.contains(task.id);
          if (isNews && !_app.streamerMode.holdsBack) _told.add(task.id);
          return isNews;
        },
      ),
    );
    unawaited(
      _notifier!.replaceIncidents(
        notices.incidents,
        isNews: (one) {
          final isNews = !_toldIncidents.contains(one.id);
          if (isNews && !_app.streamerMode.holdsBack) {
            _toldIncidents.add(one.id);
          }
          return isNews;
        },
      ),
    );
  }

  void _onSettings() {
    incidentNews?.refresh();
    final isQuiet = _store.settings.value.doNotDisturb;
    if (isQuiet == _wasQuiet) return;
    _wasQuiet = isQuiet;
    if (!isQuiet) taskNews?.refresh();
  }

  bool _wasQuiet = false;

  void _onStreamerMode() {
    taskNews?.refresh();
    incidentNews?.refresh();
    final mode = _app.streamerMode;
    if (mode.knocks != KnockTelling.everything) {
      unawaited(_notifier?.clearKnocks((_) => true));
    }
    if (mode.isOn) _events?.hold();
    if (mode.holdsBack) {
      _votes?.hold();
      _matches?.clearAll();
      unawaited(_notifier?.clearPoke());
      unawaited(_notifier?.clearReports());
      _clearReady();
      unawaited(_notifier?.clearBadge());
    } else {
      _events?.showHeld();
      _votes?.showHeld();
    }
    if (!mode.isOn) return;
    _liveNews.value = [
      for (final news in _liveNews.value)
        if (!news.isNamed && !mode.holdsLive) news,
    ];
    unawaited(_notifier?.hold());
    _clearReady();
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

  /// What the notification of the sleep timer says now.
  _SleepNotice? _sleep;
  final _sleepAnswers = StreamController<SleepAnswer>.broadcast();

  /// What the person pressed in the notification of the sleep timer.
  Stream<SleepAnswer> get sleepAnswers => _sleepAnswers.stream;

  /// Keeps a phone from sleeping, at most this long. Null on a computer.
  void Function(Duration time)? get keepAwake => switch (_phone) {
    final phone? => (time) => unawaited(phone.stayAwake(time)),
    null => null,
  };

  /// Follows the sleep timer, for someone who is not looking at Null9. [secondsLeft] is set
  /// in its last minute, and [leftAt] once it left the call. A computer says the second only
  /// in its window.
  void sleepTimer({int? secondsLeft, String? leftAt}) {
    final wanted = _isInFront() || phone?.isOn == false
        ? null
        : secondsLeft != null
        ? _SleepNotice.leaving
        : leftAt != null && phone != null
        ? _SleepNotice.left
        : null;
    if (wanted == _sleep) return;
    _sleep = wanted;
    unawaited(switch (wanted) {
      null => _notifier?.clearSleep(),
      _SleepNotice.leaving => _notifier?.leavingToSleep(
        isWholeMinute: secondsLeft! > 50,
      ),
      _SleepNotice.left => _notifier?.leftToSleep(leftAt!),
    });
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

  /// Tells someone who is looking at another app that it is their turn in the call, until
  /// it is not.
  Future<void> myTurn({required bool isIt}) async {
    _isMyTurn = isIt;
    if (!isIt) return _notifier?.clearYourTurn();
    final session = _session;
    await _store.current;
    if (!_isMyTurn ||
        session != _session ||
        _isInFront() ||
        phone?.isOn == false ||
        _app.streamerMode.holdsBack ||
        _store.settings.value.doNotDisturb) {
      return;
    }
    await _notifier?.yourTurn();
  }

  /// It may have ended while the settings were loading.
  bool _isMyTurn = false;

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

  static const _readyKey = 'ready check';
  static const _ready = 'ready';

  /// Asks someone who is looking at another app. The question also stands in Null9.
  Future<void> _onAskedReady(RoundNews news) async {
    final session = _session;
    if (news != RoundNews.asked || session == null) return;
    await _store.current;
    final rounds = session.rounds;
    final channel = session.callChannel;
    if (session != _session ||
        channel == null ||
        // They can have answered meanwhile.
        !rounds.isWaitingForMe ||
        _isInFront() ||
        phone?.isOn == false ||
        _app.streamerMode.holdsBack ||
        _store.settings.value.doNotDisturb) {
      return;
    }
    _asksReady = true;
    final key = _app.hotkeys?.labelOf(HotkeyAction.ready);
    unawaited(
      _notifier?.showOther(
        _readyKey,
        title: 'Are you ready?',
        body:
            '${noticeText(rounds.starter)} asks in ${noticeText(channel.name)}'
            '${key == null ? '' : '. Press $key, without leaving your game.'}',
        lockedTitle: 'Are you ready?',
        actions: const [NoticeAction(_ready, "I'm ready")],
        onAction: (action) {
          if (action == _ready) unawaited(_sayReady());
        },
      ),
    );
  }

  Future<void> _sayReady() async {
    final problem = await _session?.rounds.say(isReady: true);
    // The question is still open, and nobody sees a message in Null9.
    if (problem != null) await _onAskedReady(RoundNews.asked);
  }

  void _onRound() {
    if (!_session!.rounds.isWaitingForMe) _clearReady();
  }

  void _clearReady() {
    if (!_asksReady) return;
    _asksReady = false;
    unawaited(_notifier?.clearOther(_readyKey));
  }

  /// Tells someone who is looking at another app that they were given a badge.
  Future<void> badgeOffered(String title) async {
    final session = _session;
    await _store.current;
    if (session != _session ||
        _isInFront() ||
        _app.streamerMode.holdsBack ||
        _store.settings.value.doNotDisturb ||
        phone?.isOn == false) {
      return;
    }
    unawaited(_notifier?.badgeOffered(title));
  }

  /// The person knows of the badge that they were given.
  void badgeSeen() => unawaited(_notifier?.clearBadge());

  /// The app itself shows it to someone who is looking at it.
  Future<void> _onReport(LiveUpdate update) async {
    final session = _session;
    await _store.current;
    if (session != _session ||
        _isInFront() ||
        _app.streamerMode.holdsBack ||
        _store.settings.value.doNotDisturb ||
        phone?.isOn == false) {
      return;
    }
    if (update case LiveReportsChanged(:final serverId)) {
      final server = session?.servers
          .where((server) => server.id == serverId)
          .firstOrNull;
      if (server != null) unawaited(_notifier?.reported(server.name));
    } else {
      unawaited(_notifier?.reportHandled());
    }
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
    _showCard(stream);
  }

  void _showCard(ArrivedMessage stream, {bool isAsked = false}) {
    final all = [
      ..._liveNews.value,
      LiveNews(stream, isNamed: !_app.streamerMode.isOn, isAsked: isAsked),
    ];
    _liveNews.value = all.sublist(max(0, all.length - _mostCards));
  }

  /// Tells someone who is looking at another app that the time is up.
  void _onTimer(TimerNews news) {
    if (news != TimerNews.timeUp || _isInFront() || phone?.isOn == false) {
      return;
    }
    unawaited(_notifier?.timeIsUp());
  }

  /// Tells someone who is looking at another app that someone knocks on their call, or let
  /// them in. It leaves out what the person wrote, because others may see the screen.
  Future<void> _onKnock(KnockNews news) async {
    final session = _session;
    await _store.current;
    final telling = _app.streamerMode.knocks;
    if (session == null ||
        session != _session ||
        _isInFront() ||
        phone?.isOn == false ||
        telling == KnockTelling.nothing ||
        _store.settings.value.doNotDisturb) {
      return;
    }
    switch (news) {
      case SomeoneKnocks(:final knock):
        final channel = session.callChannel;
        if (channel == null ||
            !session.knocks.heard.any((one) => one.knock == knock)) {
          return;
        }
        unawaited(
          _notifier?.knocked(
            (channelId: channel.id, userId: knock.userId),
            // A phone can lie around locked, where this must name nobody and let nobody in.
            telling == KnockTelling.nameless || phone != null
                ? (
                    title: phone == null
                        ? 'Someone knocks'
                        : 'Someone knocks on your call',
                    body: 'Open Null9 to see who.',
                    isPrivate: false,
                    hasAnswers: false,
                  )
                : (
                    title: '${knock.name} knocks on ${channel.name}',
                    body: knock.message.isEmpty
                        ? 'You can let them in.'
                        : 'They wrote something. Open Null9 to read it.',
                    isPrivate: true,
                    hasAnswers: true,
                  ),
          ),
        );
      case WasLetIn(:final channel, :final by):
        final isNamed = telling == KnockTelling.everything;
        unawaited(
          _notifier?.knocked(
            (channelId: channel.id, userId: null),
            (
              title: isNamed ? '$by let you in' : 'Someone let you in',
              body: isNamed
                  ? 'You have 2 minutes to join ${channel.name}.'
                  : 'You have 2 minutes to join.',
              isPrivate: isNamed,
              hasAnswers: false,
            ),
          ),
        );
    }
  }

  /// Takes away what is over, or was answered in the app.
  void _onKnocks() {
    final knocks = _session?.knocks;
    if (knocks == null) return;
    final heard = {for (final one in knocks.heard) one.knock.userId};
    unawaited(
      _notifier?.clearKnocks(
        (notice) => switch (notice.userId) {
          final userId? => !heard.contains(userId),
          null => knocks.ownAt(notice.channelId)?.phase != KnockPhase.letIn,
        },
      ),
    );
  }

  void _onKnockAnswer(KnockNotice notice, KnockAnswer answer) {
    final session = _session;
    if (session == null) return;
    final (:channelId, :userId) = notice;
    switch (answer) {
      case KnockAnswer.open:
        _openedChannels.add(channelId);
      case KnockAnswer.notNow when userId != null:
        session.knocks.notNow(userId);
      case KnockAnswer.letIn
          when userId != null && session.callChannel?.id == channelId:
        unawaited(_letIn(session, notice, userId));
      case KnockAnswer.notNow || KnockAnswer.letIn:
    }
  }

  /// The person looks at another app, so a failure has to say so there.
  Future<void> _letIn(
    Session session,
    KnockNotice notice,
    String userId,
  ) async {
    await session.knocks.letIn(userId);
    final failed = session.knocks.heard
        .where((one) => one.knock.userId == userId && one.hasFailed)
        .firstOrNull;
    if (failed == null || session != _session || _isInFront()) return;
    if (_app.streamerMode.knocks != KnockTelling.everything) return;
    unawaited(
      _notifier?.knocked(notice, (
        title: '${failed.knock.name} still knocks',
        body: 'That did not work. Try again.',
        isPrivate: true,
        hasAnswers: true,
      )),
    );
  }

  /// The person closed the window about their pokes.
  void pokesSeen() => unawaited(_notifier?.clearPoke());

  /// Once nothing runs in the background, nothing would hide them on a locked phone.
  void _onTurnedOff() {
    _waiting.clear();
    _events!.clearAll();
    _votes!.clearAll();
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
    final session = _session;
    await _store.current;
    if (session != _session) return;
    if (notice.streamId case final id?) {
      final stream = await session!.liveStream(notice.serverId, id);
      if (stream == null || session != _session) return;
      if (_isInFront() && hasRoomForCards) {
        // A level is about what the person did not ask for.
        if (!(_events?.saw(notice) ?? true) ||
            _store.settings.value.doNotDisturb ||
            _app.streamerMode.holdsLive) {
          return;
        }
        return _showCard(stream, isAsked: true);
      }
    }
    if (phone?.isOn != false) _events?.arrived(notice);
  }

  Future<void> _onVote(VoteNotice notice) async {
    final session = _session;
    await _store.current;
    if (session == _session && phone?.isOn != false) _votes?.arrived(notice);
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

  void _onQuietVotes(List<VoteNotice> notices) =>
      _votes!.replace((_session?.showsGameVotes ?? false) ? notices : const []);

  void dispose() {
    _app.removeListener(_onApp);
    _device.removeListener(_useDirect);
    _direct?.removeListener(_openChat);
    for (final subscription in _listeningDirect) {
      unawaited(subscription.cancel());
    }
    _app.streamerMode.removeListener(_onStreamerMode);
    _mayWarnNow?.removeListener(_warnings!.tell);
    _store.settings.removeListener(_onSettings);
    incidentNews?.dispose();
    taskNews?.dispose();
    _session?.removeListener(_onCall);
    _session?.healthWarnings.removeListener(_onWarnings);
    _session?.calls.watching.state.removeListener(_onWatching);
    _session?.rounds.removeListener(_onRound);
    _session?.knocks.removeListener(_onKnocks);
    for (final subscription in _listening) {
      unawaited(subscription.cancel());
    }
    phone?.dispose();
    follows.dispose();
    _liveNews.dispose();
    _store.use(null);
    _opened.close();
    _badgeOpened.close();
    _openedEvents.close();
    _openedVotes.close();
    _openedMatches.close();
    _healthOpened.close();
    _copiesOpened.close();
    _openedTasks.close();
    _openedIncidents.close();
    _openedChats.close();
    unawaited(_sleepAnswers.close());
    unawaited(_openedChannels.close());
  }
}

/// What the person clicked. Keeps the last one until there is a screen to open it on.
class _Clicks<T> {
  (T,)? _waiting;
  late final StreamController<T> _all = StreamController<T>.broadcast(
    onListen: () {
      if (_waiting case (final click,)) _all.add(click);
      _waiting = null;
    },
  );

  Stream<T> get stream => _all.stream;

  void add(T click) => _all.hasListener ? _all.add(click) : _waiting = (click,);

  void forget() => _waiting = null;

  void close() => unawaited(_all.close());
}
