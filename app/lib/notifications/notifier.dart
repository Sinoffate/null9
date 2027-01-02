import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ai/models.dart';
import '../health/health_text.dart';
import '../health/machine_health.dart';
import '../state/session.dart';
import 'direct_notice.dart';
import '../incidents/incident.dart';
import '../tasks/task_news.dart';
import 'notice_text.dart';
import 'notification_settings.dart';
import 'system_notices.dart';

/// The thread, channel or stream. Each has one notification at a time, and is read as a
/// whole.
extension on ArrivedMessage {
  String get conversationId =>
      isStream ? message.id : message.threadRootId ?? message.channelId;
}

class _Shown {
  _Shown(this.id, this.arrival);

  final int id;
  final ArrivedMessage arrival;
}

/// What a notification about a knock is about. [userId] is null for this person's own.
typedef KnockNotice = ({String channelId, String? userId});

typedef KnockWords = ({
  String title,
  String body,

  /// As in [Notice.isPrivate].
  bool isPrivate,

  /// Whether it can be answered right there.
  bool hasAnswers,
});

enum KnockAnswer { open, notNow, letIn }

/// Decides which messages become notifications, and clears them once they are read.
class Notifier {
  Notifier({
    required this._system,
    required this._settings,
    required this._isOnScreen,
    required this._open,
    this._openBadge = _nothing,
    this._openDirect,
    required this._textOf,
    this._openHealth,
    this._openCopy,
    this._openTask = _ignore,
    this._openIncident = _ignoreIncident,
    this._isHeldBack = _never,
    this._isLiveHeldBack = _never,
    this._namesNobody = _never,
    this._onSleepAnswer,
    this._onKnock,
    this._now = DateTime.now,
  });

  /// After a lost connection the server sends what was missed. Older messages than
  /// this only show as unread, so that nobody gets a pile of old news.
  static const _fresh = Duration(minutes: 2);

  final SystemNotices _system;
  final ValueListenable<NotificationSettings> _settings;
  final bool Function(ArrivedMessage arrival) _isOnScreen;
  final void Function(ArrivedMessage arrival) _open;
  final void Function() _openBadge;

  static void _nothing() {}

  /// For a warning about the machine.
  final void Function()? _openHealth;

  /// For a copy of a channel that ended.
  final void Function()? _openCopy;

  /// Opens the private conversation with this id.
  final void Function(String chatId)? _openDirect;

  /// The message as plain text, with names in place of user ids.
  final String Function(ArrivedMessage arrival) _textOf;

  /// Whether messages may not show now, because others can see the screen.
  final bool Function() _isHeldBack;

  /// The same for what says that someone went live.
  final bool Function() _isLiveHeldBack;

  /// Whether what says that someone went live leaves out who, for the same reason.
  final bool Function() _namesNobody;
  final DateTime Function() _now;

  /// Gets whether the person stays in the call that the sleep timer is about to leave.
  final void Function({required bool stays})? _onSleepAnswer;

  /// The person clicked something about a knock.
  final void Function(KnockNotice notice, KnockAnswer answer)? _onKnock;

  static bool _never() => false;

  final void Function(GivenTask task) _openTask;
  static void _ignore(GivenTask _) {}

  final void Function(ToldIncident incident) _openIncident;
  static void _ignoreIncident(ToldIncident _) {}

  bool _holds(ArrivedMessage arrival) =>
      arrival.isStream ? _isLiveHeldBack() : _isHeldBack();

  final _ids = <String, int>{};
  final _shown = <String, _Shown>{};
  final _shownDirect = <String, ({int id, DirectNotice notice})>{};
  final _read = <String, int>{};

  /// The notifications about tasks, by the id of the task.
  final _tasks = <String, ({int id, GivenTask task})>{};

  /// The notifications about what broke, by its id.
  final _incidents = <String, ({int id, ToldIncident incident})>{};

  /// The newest message in each conversation that was shown.
  final _alerted = <String, int>{};

  /// What a press does on the notices that are not about messages. It gets the key of the
  /// button.
  final _others = <int, void Function(String action)>{};
  Future<void> _last = Future.value();

  final _working = ValueNotifier(true);

  /// False when the system refused the last notification, such as on a Linux desktop
  /// without a notification service.
  ValueListenable<bool> get working => _working;

  Future<void> start() =>
      _inOrder(() => _system.start(onOpened: _opened, onAction: _onAction));

  Future<void> arrived(ArrivedMessage arrival) {
    // The server repeats messages that came in on the other connection of a phone.
    if (!_wanted(arrival) || !_isNews(arrival)) return Future.value();
    if (_holds(arrival)) return _skip(arrival);
    return _show(arrival);
  }

  bool _isNews(ArrivedMessage arrival) =>
      arrival.message.seq > (_alerted[arrival.conversationId] ?? 0);

  /// Shows [wanted] and nothing else. The server chose them, so the settings and the
  /// read marks are not looked at. [known] has the newest event that the app saw in each
  /// server: it decided about messages up to there by itself.
  /// It also has the newest number that it knew in each of the private conversations.
  Future<void> replace(
    List<ArrivedMessage> wanted,
    Map<String, int> known, {
    List<DirectNotice> direct = const [],
  }) {
    wanted.where(_holds).forEach(_skip);
    final shown = [
      for (final arrival in wanted)
        if (!_holds(arrival)) arrival,
    ];
    final conversations = {for (final arrival in shown) arrival.conversationId};
    if (_isHeldBack()) {
      direct.forEach(_skipDirect);
      direct = const [];
    }
    return Future.wait([
      _clearWhere((old) => !conversations.contains(old.conversationId)),
      // The newest is first, and should also be the last to appear.
      for (final arrival in shown.reversed)
        if (_isChange(arrival, known[arrival.serverId] ?? 0)) _show(arrival),
      _clearDirect(
        (old) => !direct.any((notice) => notice.chatId == old.chatId),
      ),
      for (final notice in direct.reversed)
        if (_isDirectChange(notice, known[notice.chatId] ?? 0))
          _showDirect(notice),
    ]);
  }

  /// A private message arrived at [at] while the app was connected.
  Future<void> directArrived(DirectNotice notice, DateTime at) {
    if (!_mayShow(at) || !_isDirectNews(notice)) return Future.value();
    if (_isHeldBack()) return _skipDirect(notice);
    return _showDirect(notice);
  }

  /// As [_skip].
  Future<void> _skipDirect(DirectNotice notice) {
    if (_isDirectNews(notice)) _alerted[notice.chatId] = notice.number;
    return Future.value();
  }

  bool _isDirectNews(DirectNotice notice) =>
      notice.number > (_alerted[notice.chatId] ?? 0);

  bool _isDirectChange(DirectNotice notice, int known) {
    final shown = _shownDirect[notice.chatId]?.notice;
    if (shown == null) return _isDirectNews(notice) && notice.number > known;
    return shown.number != notice.number || shown.isRequest != notice.isRequest;
  }

  Future<void> _showDirect(DirectNotice direct) {
    final isNews = _isDirectNews(direct);
    if (isNews) _alerted[direct.chatId] = direct.number;
    final id = _ids.putIfAbsent(direct.chatId, () => _ids.length + 1);
    _shownDirect[direct.chatId] = (id: id, notice: direct);
    // Nobody can put their name on this screen before the person accepts them.
    final notice = direct.isRequest
        ? Notice(
            id: id,
            title: 'Someone wants to write to you',
            body: 'Open Null9 to see who.',
            alerts: false,
          )
        : Notice(
            id: id,
            title: noticeText(direct.author),
            body: direct.isGroup ? 'Wrote in a group' : 'New private message',
            alerts: isNews,
          );
    return _inOrder(() => _system.show(notice));
  }

  /// The person read this private conversation, or it is gone.
  Future<void> directCleared(String chatId) =>
      _clearDirect((notice) => notice.chatId == chatId);

  /// For when the app shows no private messages any more.
  Future<void> clearDirect() => _clearDirect((_) => true);

  Future<void> _clearDirect(bool Function(DirectNotice notice) test) {
    final gone = [
      for (final shown in _shownDirect.values)
        if (test(shown.notice)) shown,
    ];
    for (final shown in gone) {
      _shownDirect.remove(shown.notice.chatId);
    }
    return Future.wait([
      for (final shown in gone) _inOrder(() => _system.clear(shown.id)),
    ]);
  }

  bool _isChange(ArrivedMessage arrival, int known) {
    final shown = _shown[arrival.conversationId]?.arrival.message;
    if (shown == null) return _isNews(arrival) && arrival.message.seq > known;
    return shown.id != arrival.message.id;
  }

  /// Leaves the message as unread. It does not pop up later either, when it is old.
  Future<void> _skip(ArrivedMessage arrival) {
    if (_isNews(arrival)) {
      _alerted[arrival.conversationId] = arrival.message.seq;
    }
    return Future.value();
  }

  /// Takes off the screen what others may not see. The other notices name nobody, and stay.
  Future<void> hold() => Future.wait([
    _clearWhere(
      (arrival) => _holds(arrival) || (arrival.isStream && _namesNobody()),
    ),
    if (_isHeldBack()) ...[
      clearDirect(),
      replaceTasks(const []),
      replaceIncidents(const []),
    ] else if (_namesNobody())
      for (final shown in [..._incidents.values])
        broke(shown.incident, alerts: false),
  ]);

  /// Says that something broke. On a locked phone, and where others may see the screen, it
  /// names only the server.
  Future<void> broke(ToldIncident incident, {bool alerts = true}) {
    final id = _ids.putIfAbsent(
      'incident ${incident.id}',
      () => _ids.length + 1,
    );
    _incidents[incident.id] = (id: id, incident: incident);
    final inShort = noticeText(brokeOn(incident));
    const noText = 'Open Null9 to see it.';
    final isShort = _namesNobody() || _settings.value.hideText;
    final notice = Notice(
      id: id,
      title: isShort
          ? inShort
          : '${noticeText(incident.line)} · ${noticeText(incident.serverName)}',
      body: isShort ? noText : noticeText(askedBy(incident)),
      alerts: alerts,
      lockedTitle: inShort,
      lockedBody: noText,
    );
    return _inOrder(() => _system.show(notice));
  }

  Future<void> clearIncident(String id) => switch (_incidents.remove(id)) {
    final shown? => _inOrder(() => _system.clear(shown.id)),
    null => Future.value(),
  };

  /// Shows the notifications about [wanted], and about nothing else that broke. [isNews] says
  /// whether the person has not heard of one yet.
  Future<void> replaceIncidents(
    List<ToldIncident> wanted, {
    bool Function(ToldIncident incident)? isNews,
  }) {
    if (_isHeldBack()) wanted = const [];
    final ids = {for (final one in wanted) one.id};
    return Future.wait([
      for (final id in [..._incidents.keys])
        if (!ids.contains(id)) clearIncident(id),
      for (final one in wanted.reversed)
        if (!_incidents.containsKey(one.id) && (isNews?.call(one) ?? true))
          broke(one),
    ]);
  }

  /// Says that someone gave this person a task.
  Future<void> taskGiven(GivenTask task, {bool alerts = true}) {
    final id = _ids.putIfAbsent('task ${task.id}', () => _ids.length + 1);
    _tasks[task.id] = (id: id, task: task);
    final by = noticeText(task.byName);
    final channel = noticeText(task.channelName);
    final notice = Notice(
      id: id,
      title: '$by gave you a task · #$channel · ${noticeText(task.serverName)}',
      body: _settings.value.hideText || task.title.isEmpty
          ? 'Open Null9 to see it.'
          : noticeText(task.title),
      alerts: alerts,
    );
    return _inOrder(() => _system.show(notice));
  }

  Future<void> clearTask(String taskId) => switch (_tasks.remove(taskId)) {
    final shown? => _inOrder(() => _system.clear(shown.id)),
    null => Future.value(),
  };

  /// Shows the notifications about [wanted], and about no other task. [isNews] says whether
  /// the person has not heard of one yet.
  Future<void> replaceTasks(
    List<GivenTask> wanted, {
    bool Function(GivenTask task)? isNews,
  }) {
    if (_isHeldBack()) wanted = const [];
    final ids = {for (final task in wanted) task.id};
    return Future.wait([
      for (final id in [..._tasks.keys])
        if (!ids.contains(id)) clearTask(id),
      for (final task in wanted.reversed)
        if (_tasks[task.id]?.task case final shown?) ...[
          if (shown.title != task.title) taskGiven(task, alerts: false),
        ] else if (isNews?.call(task) ?? true)
          taskGiven(task),
    ]);
  }

  Future<void> _show(ArrivedMessage arrival) {
    final conversation = arrival.conversationId;
    final isNews = _isNews(arrival);
    if (isNews) _alerted[conversation] = arrival.message.seq;
    final id = _ids.putIfAbsent(conversation, () => _ids.length + 1);
    _shown[conversation] = _Shown(id, arrival);
    final notice = arrival.isStream
        ? _liveNotice(id, arrival, alerts: isNews)
        : Notice(
            id: id,
            title: noticeTitle(arrival),
            body: switch (arrival.message.body) {
              _ when _settings.value.hideText => 'Sent a message',
              _ when arrival.message.kind == MessageKind.aiAnswer => noticeText(
                arrival.message.aiAnswer?.text ?? 'Open Null9 to read it.',
              ),
              '' => 'Sent a file',
              _ => noticeText(_textOf(arrival)),
            },
            alerts: isNews,
          );
    return _inOrder(() => _system.show(notice));
  }

  Notice _liveNotice(int id, ArrivedMessage stream, {required bool alerts}) =>
      _namesNobody()
      ? Notice(
          id: id,
          title: someoneIsLive,
          body: 'Open Null9 to see who.',
          alerts: alerts,
          isPrivate: false,
        )
      : Notice(
          id: id,
          title: liveTitle(stream),
          body: _settings.value.hideText ? livePlace(stream) : liveText(stream),
          alerts: alerts,
          lockedTitle: someoneIsLive,
          lockedBody: livePlace(stream),
        );

  /// The person read a channel or thread up to [seq], on this device or another. Whoever
  /// read a channel knows of the streams in it.
  Future<void> read(String conversationId, int seq) {
    if (seq > (_read[conversationId] ?? 0)) _read[conversationId] = seq;
    return _clearWhere(
      (arrival) =>
          arrival.message.seq <= seq &&
          (arrival.conversationId == conversationId ||
              (arrival.isStream && arrival.channel.id == conversationId)),
    );
  }

  Future<void> deleted(String messageId) =>
      _clearWhere((arrival) => arrival.message.id == messageId);

  /// The person can no longer see this channel, so its threads go too.
  Future<void> lostChannel(String channelId) => Future.wait([
    _clearWhere((arrival) => arrival.channel.id == channelId),
    for (final shown in [..._tasks.values])
      if (shown.task.channelId == channelId) clearTask(shown.task.id),
    for (final shown in [..._incidents.values])
      if (shown.incident.channelId == channelId)
        clearIncident(shown.incident.id),
  ]);

  Future<void> _clearWhere(bool Function(ArrivedMessage arrival) test) {
    final gone = [
      for (final shown in _shown.values)
        if (test(shown.arrival)) shown,
    ];
    for (final shown in gone) {
      _shown.remove(shown.arrival.conversationId);
    }
    return Future.wait([
      for (final shown in gone) _inOrder(() => _system.clear(shown.id)),
    ]);
  }

  /// No conversation has this one.
  static const _callId = 0;
  static const _watchId = -1;

  /// Says that the app ended the call by itself. This ignores do not disturb, because the
  /// person thinks that others hear them. It names no channel and nobody in it.
  Future<void> tookOutOfCall() => _inOrder(
    () => _system.show(
      const Notice(
        id: _callId,
        title: 'Null9 took you out of the call',
        body: 'Open Null9 to see why.',
      ),
    ),
  );

  Future<void> clearCall() => _inOrder(() => _system.clear(_callId));

  /// The phone's own lasting notification has -1.
  static const _stillThereId = -2;

  /// Asks someone who has been away from a call whether they are still there. Turning the
  /// screen on is an answer, so this needs no button. [isHeard] is whether speaking is one.
  Future<void> askStillThere({required bool isHeard}) => _inOrder(
    () => _system.show(
      Notice(
        id: _stillThereId,
        title: 'Are you still there?',
        body:
            'You have been quiet in a call, and will be moved to the away channel in a '
            'minute. Turn on the screen ${isHeard ? 'or speak ' : ''}to stay.',
        isPrivate: false,
      ),
    ),
  );

  Future<void> clearStillThere() =>
      _inOrder(() => _system.clear(_stillThereId));

  /// Says that someone waits to be let in to what this person shares. It names nobody,
  /// because the notification could be in the picture.
  Future<void> askedToWatch() async {
    if (_settings.value.doNotDisturb) return;
    await _inOrder(
      () => _system.show(
        const Notice(
          id: _watchId,
          title: 'Someone wants to watch your screen',
          body: 'Open Null9 to answer.',
        ),
      ),
    );
  }

  Future<void> clearAsked() => _inOrder(() => _system.clear(_watchId));

  /// Shows a notice that is not about a message, in place of the last one for [key].
  Future<void> showOther(
    String key, {
    required String title,
    required String body,
    required String lockedTitle,
    String? lockedBody,
    required List<NoticeAction> actions,
    required void Function(String action) onAction,
  }) {
    final id = _ids.putIfAbsent(key, () => _ids.length + 1);
    _others[id] = onAction;
    return _inOrder(
      () => _system.show(
        Notice(
          id: id,
          title: title,
          body: body,
          lockedTitle: lockedTitle,
          lockedBody: lockedBody,
          actions: actions,
        ),
      ),
    );
  }

  Future<void> clearOther(String key) async {
    final id = _ids[key];
    if (id == null || _others.remove(id) == null) return;
    await _inOrder(() => _system.clear(id));
  }

  static const _sleepId = -4;
  static const _stay = 'stay';
  static const _leave = 'leave';

  /// Says that the sleep timer is about to leave the call. This and [leftToSleep] name no
  /// channel and nobody in it, and ignore do not disturb: they make no sound.
  Future<void> leavingToSleep({required bool isWholeMinute}) => _inOrder(
    () => _system.show(
      Notice(
        id: _sleepId,
        title: isWholeMinute
            ? 'Leaving in 1 minute'
            : 'Leaving in less than a minute',
        body: 'Your sleep timer ends.',
        alerts: false,
        isPrivate: false,
        isSilent: true,
        actions: const [
          NoticeAction(_stay, 'Stay'),
          NoticeAction(_leave, 'Leave now'),
        ],
      ),
    ),
  );

  /// [time] is in words.
  Future<void> leftToSleep(String time) => _inOrder(
    () => _system.show(
      Notice(
        id: _sleepId,
        title: 'You left the call at $time',
        body: 'Your sleep timer ended.',
        alerts: false,
        isPrivate: false,
        isSilent: true,
      ),
    ),
  );

  Future<void> clearSleep() => _inOrder(() => _system.clear(_sleepId));

  void _onAction(int id, String action) {
    if (id == _sleepId && const [_stay, _leave].contains(action)) {
      _onSleepAnswer?.call(stays: action == _stay);
    }
    final answer = switch (action) {
      _notNow => KnockAnswer.notNow,
      _letIn => KnockAnswer.letIn,
      _ => null,
    };
    if (answer != null) {
      if (_takeKnock(id) case final notice?) _onKnock?.call(notice, answer);
    }
    _others[id]?.call(action);
  }

  static const _timerId = -5;

  /// Says that the timer of the call has ended.
  Future<void> timeIsUp() async {
    if (_settings.value.doNotDisturb) return;
    await _inOrder(
      () => _system.show(
        const Notice(
          id: _timerId,
          title: 'Time is up',
          body: 'The timer in your call has ended.',
        ),
      ),
    );
  }

  static const _turnId = -9;

  /// Says that it is this person's turn at the table of their call.
  Future<void> yourTurn() => _inOrder(
    () => _system.show(
      const Notice(
        id: _turnId,
        title: 'It is your turn',
        body: 'Open Null9 to see the table.',
        // There is nothing about anyone in it.
        isPrivate: false,
      ),
    ),
  );

  Future<void> clearYourTurn() => _inOrder(() => _system.clear(_turnId));

  static const _pokeId = -3;

  /// Says that [name] poked this person. The newest poke replaces the one before.
  Future<void> poked(String name, String message) => _inOrder(
    () => _system.show(
      Notice(
        id: _pokeId,
        title: '${noticeText(name)} poked you',
        body: message.isEmpty || _settings.value.hideText
            ? 'Open Null9 to answer.'
            : noticeText(message),
      ),
    ),
  );

  Future<void> clearPoke() => _inOrder(() => _system.clear(_pokeId));

  static const _badgeId = -12;

  /// Says that this person was given a badge, with who gave it and where in [title]. Which
  /// one is for their eyes only.
  Future<void> badgeOffered(String title) => _inOrder(
    () => _system.show(
      Notice(
        id: _badgeId,
        title: noticeText(title),
        body: 'Open Null9 to answer.',
      ),
    ),
  );

  Future<void> clearBadge() => _inOrder(() => _system.clear(_badgeId));

  // -9 is for turns.
  static const _reportId = -10;
  static const _handledId = -11;

  /// Says that someone sent a report which this person can read, without a name or a reason.
  Future<void> reported(String server) => _inOrder(
    () => _system.show(
      Notice(
        id: _reportId,
        title: 'There is a new report in ${noticeText(server)}',
        body: 'Open Null9 to read it.',
      ),
    ),
  );

  /// Says that someone looked at a report from this person.
  Future<void> reportHandled() => _inOrder(
    () => _system.show(
      const Notice(
        id: _handledId,
        title: 'Your report was looked at',
        body: 'Thank you.',
      ),
    ),
  );

  Future<void> clearReports() => _inOrder(() async {
    await _system.clear(_reportId);
    await _system.clear(_handledId);
  });

  /// These go on downwards, far from the others, so that both can grow.
  static int _healthId(HealthPart about) => -100 - about.index;

  /// Warns the person who runs the server. A newer warning about the same thing replaces
  /// the one before.
  Future<void> warned(HealthWarning warning) {
    final (:title, :text) = noticeOf(warning);
    return _inOrder(
      () => _system.show(
        Notice(id: _healthId(warning.about), title: title, body: text),
      ),
    );
  }

  /// Each knock has a number of its own, so that a press can't let in someone else who
  /// knocked just then. They count down from here.
  int _nextKnockId = -1000;
  final _knocks = <int, KnockNotice>{};

  /// Says that someone knocks on this person's call, or that someone let this person in.
  Future<void> knocked(KnockNotice about, KnockWords words) {
    final id = _nextKnockId--;
    _knocks[id] = about;
    return _inOrder(
      () => _system.show(
        Notice(
          id: id,
          title: noticeText(words.title),
          body: noticeText(words.body),
          isPrivate: words.isPrivate,
          actions: words.hasAnswers
              ? const [
                  NoticeAction(_notNow, 'Not now'),
                  NoticeAction(_letIn, 'Let in'),
                ]
              : const [],
        ),
      ),
    );
  }

  static const _copyId = -20;

  /// Says how saving a copy of a channel ended, while its window was closed.
  Future<void> copyEnded(String title, String channel) => _inOrder(
    () => _system.show(
      Notice(
        id: _copyId,
        title: title,
        body: _settings.value.hideText
            ? 'Open Null9 to see it.'
            : noticeText(channel),
      ),
    ),
  );

  Future<void> clearWarning(HealthPart about) =>
      _inOrder(() => _system.clear(_healthId(about)));

  static const _notNow = 'not-now';
  static const _letIn = 'let-in';

  Future<void> clearKnocks(bool Function(KnockNotice notice) test) {
    final gone = [
      for (final MapEntry(:key, :value) in _knocks.entries)
        if (test(value)) key,
    ];
    gone.forEach(_knocks.remove);
    return Future.wait([
      for (final id in gone) _inOrder(() => _system.clear(id)),
    ]);
  }

  /// Not every system takes a notice away once it was clicked.
  KnockNotice? _takeKnock(int id) {
    final notice = _knocks.remove(id);
    if (notice != null) unawaited(_inOrder(() => _system.clear(id)));
    return notice;
  }

  /// For when the session ends, or the person turns notifications off.
  Future<void> clearAll() {
    // Ids and read marks too: someone else may sign in next.
    _shown.clear();
    _others.clear();
    _shownDirect.clear();
    _tasks.clear();
    _incidents.clear();
    _ids.clear();
    _read.clear();
    _alerted.clear();
    _knocks.clear();
    return _inOrder(_system.clearAll);
  }

  /// Whether any notification about something that was written at [at] may show. What comes
  /// while [_isHeldBack] is left out for good.
  bool _mayShow(DateTime at) =>
      !_settings.value.doNotDisturb && _now().difference(at) <= _fresh;

  bool _wanted(ArrivedMessage arrival) {
    final message = arrival.message;
    final settings = _settings.value;
    if (!_mayShow(message.createdAt) ||
        message.seq <= (_read[arrival.conversationId] ?? 0) ||
        _isOnScreen(arrival)) {
      return false;
    }
    final level = settings.levelFor(
      serverId: arrival.serverId,
      channelId: arrival.channel.id,
    );
    if (arrival.isStream) return level != NotifyLevel.nothing;
    final personal = arrival.isMention || arrival.isFollowedThread;
    return switch (level) {
      NotifyLevel.nothing => false,
      NotifyLevel.mentions => personal,
      // A thread's replies are not in the channel's own list.
      NotifyLevel.all => personal || message.threadRootId == null,
    };
  }

  void _opened(int id) {
    if (_takeKnock(id) case final notice?) {
      return _onKnock?.call(notice, KnockAnswer.open);
    }
    if (id == _badgeId) return _openBadge();
    if (id == _copyId) return _openCopy?.call();
    if (_others[id] case final press?) return press(NoticeAction.open.id);
    if (HealthPart.values.any((about) => _healthId(about) == id)) {
      return _openHealth?.call();
    }
    for (final shown in _tasks.values) {
      if (shown.id == id) return _openTask(shown.task);
    }
    for (final shown in _incidents.values) {
      if (shown.id == id) return _openIncident(shown.incident);
    }
    for (final shown in _shown.values) {
      if (shown.id == id) return _open(shown.arrival);
    }
    for (final shown in _shownDirect.values) {
      if (shown.id == id) return _openDirect?.call(shown.notice.chatId);
    }
  }

  /// One at a time, so that clearing a notice can't overtake showing it.
  Future<void> _inOrder(Future<void> Function() step) =>
      _last = _last.then((_) async {
        try {
          await step();
          _working.value = true;
        } catch (_) {
          // The error could quote the message, so it goes nowhere.
          _working.value = false;
        }
      });
}
