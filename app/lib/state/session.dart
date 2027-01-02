import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../ai/ai_line.dart';
import '../ai/ai_notices.dart';
import '../ai/models.dart';
import '../friends/friends.dart';
import '../activity/activity_news.dart';
import '../activity/game_activity.dart';
import '../activity/game_sharing.dart';
import '../api/live_updates.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../api/server_address.dart';
import '../covering_apps/app_cover.dart';
import '../call/call_access.dart';
import '../call/call_details.dart';
import '../call/call_key_link.dart';
import '../call/call_service.dart';
import '../call/keys/api.dart' show CallDevice;
import '../call/network_changes.dart';
import '../call/cameras.dart';
import '../call/watching.dart';
import '../call/share_support.dart';
import '../call/voice_sound.dart';
import '../celebrations/fallen_paper.dart';
import '../forms/channel_form.dart';
import '../call/whisper_agreement.dart';
import '../games_in_common/steam_link.dart';
import '../call_signs/call_signs.dart';
import '../call_signs/knocks.dart';
import '../direct/direct_messages.dart';
import '../guests/models.dart';
import '../events/planned_event.dart';
import '../events/planned_events.dart';
import '../game_servers/game_servers.dart';
import '../free_times/own_times.dart';
import '../game_news/news_lists.dart';
import '../game_votes/game_vote.dart';
import '../game_votes/vote_draft.dart';
import '../game_votes/vote_notice.dart';
import '../health/machine_health.dart';
import '../incidents/broken_now.dart';
import '../incidents/incident.dart';
import '../incidents/incidents.dart';
import '../own_login/browser_trip.dart';
import '../own_login/models.dart';
import '../pause_card/pause_card.dart';
import '../screen_part/share_frame.dart';
import '../permissions/models.dart';
import '../permissions/names.dart' show giveBadges, makeEvents;
import '../permissions/timeouts.dart' show minutesText;
import '../link_previews/message_links.dart';
import '../message_body/markup.dart';
import '../predictions/predictions.dart';
import '../profiles/profile_pictures.dart';
import '../reports/report_news.dart';
import '../rounds/call_rounds.dart';
import '../sounds/join_sounds.dart';
import '../terminal/terminal_socket.dart';
import '../status/idle_news.dart';
import '../status/person_status.dart';
import '../stream_log/stream_log.dart';
import '../stream_reactions/stream_reactions.dart';
import '../tournaments/tournament_words.dart';
import '../decisions/decisions.dart';
import '../short_commands/short_commands.dart';
import '../tournaments/tournaments.dart';
import '../two_factor/models.dart';
import '../game_shelf/section_draft.dart';
import '../game_shelf/section_work.dart';
import '../game_shelf/shelves.dart';
import '../tasks/channel_tasks.dart';
import '../teams/call_teams.dart';
import '../voice_input/voice_input.dart';
import '../voice_messages/voice_draft.dart';
import '../watch_together/watch_together.dart';
import '../welcome/welcomes.dart';
import 'channel_people.dart';
import 'closed.dart';
import 'connection_news.dart';
import 'code_checks.dart';
import 'counters.dart';
import 'known_devices.dart';
import 'settings.dart';
import 'slow_wait.dart';
import '../timer/call_timer.dart';
import '../timer/call_timers.dart';
import '../zoom/share_zoom.dart';
import 'streams.dart';
import 'talking_news.dart';
import 'timeline.dart';
import 'typing.dart';

/// A message that someone else sent while this app was connected.
class ArrivedMessage {
  const ArrivedMessage({
    required this.serverId,
    required this.serverName,
    required this.channel,
    required this.message,
    required this.isMention,
    required this.isFollowedThread,
  });

  final String serverId;
  final String serverName;
  final Channel channel;
  final Message message;
  final bool isMention;

  /// Whether it is a reply in a thread that the person follows.
  final bool isFollowedThread;

  /// Whether someone went live, rather than wrote something.
  bool get isStream => message.isStream;
}

/// Why a session ended without the person signing out.
enum SessionEnd {
  signedOut,

  /// The login service of the server ended it.
  loginEnded,

  /// The account was tied to the login service on another device.
  accountTied,

  /// The host changed the login service, so the person needs a code from them.
  loginChanged,

  /// The person deleted their account in this app.
  deleted,

  /// Another device, or whoever runs the server, deleted the account.
  deletedElsewhere,

  /// The person wanted to delete their account, and the answer got lost.
  perhapsDeleted,
}

/// How far someone has read, on any of their devices.
class ReadMark {
  const ReadMark(this.id, this.seq);

  /// Of a channel, or of the message that started a thread.
  final String id;
  final int seq;
}

/// What someone closed in a call.
typedef _Closed = ({bool isMuted, bool isDeafened});

/// Where this device is, after it lost a call on a server that only works at home.
enum HomeCall {
  away,

  /// In another network than that, which may be the one at home.
  back,
}

/// A call that could not be joined, or that ended by itself.
typedef FailedCall = ({
  String serverId,
  String channelId,

  /// Whether the person was in the call before it went wrong.
  bool wasIn,

  /// Set if it is about encryption.
  CallTrouble? trouble,

  /// What the person had closed in it.
  _Closed? closed,
});

/// Looks at the page behind a link. Null if there is nothing to show.
typedef FindPreview = Future<FoundPreview?> Function(Uri link);

/// A call that was left, and what the person had closed in it.
typedef _LeftCall = ({String serverId, String channelId, _Closed closed});

/// Everything the app knows while someone is signed in, kept up to date live.
class Session extends ChangeNotifier {
  Session({
    required this.address,
    required this.api,
    required this.account,
    required Future<LiveSocket> Function() connectLive,
    this.connectBoard,
    this._connectTerminal,
    required this.voice,
    required this._onEnded,
    required this.knownDevices,
    this.asksAboutLists = false,
    this._isTied = false,
    this.loginBrowser,
    this._onNewToken,
    bool Function()? sharesTyping,
    bool Function()? triesNext,
    bool Function()? triesLater,
    bool Function()? isCallElsewhere,
    this._untilCallIsFree,
    bool Function()? wantsLinkPreviews,
    this._findPreview,
    this._settings,
    this.games,
    this._networks,
    this.steam,
    this._makeDirect,
    Idleness? idleness,
    this.streamLog,
    this.deviceKey,
    AiNotices? aiNotices,
    SecretStore? sectionDrafts,
  }) : signedInId = account.id,
       sectionDrafts = SectionDrafts(sectionDrafts, '$address ${account.id}'),
       _triesNext = triesNext ?? (() => false),
       _wantsLinkPreviews = wantsLinkPreviews ?? (() => true),
       _triesLater = triesLater ?? (() => false),
       _isCallElsewhere = isCallElsewhere ?? (() => false),
       aiNotices = aiNotices ?? AiNotices(account.id) {
    knownDevices.listen(
      namesOf: (userId) => [
        for (final members in _members.values)
          if (members[userId] case final member?) ...[
            member.displayName,
            member.username,
          ],
        ?_guestOnAny(userId)?.name,
      ],
      onProblem: (problem) => _sayOfCall(problem.message),
    );
    unawaited(knownDevices.open(address, account));
    _callDevices = CallDevices(
      accountId: account.id,
      store: deviceKey,
      onProblem: (problem) => _sayOfCall(switch (problem) {
        DeviceKeyProblem.lost =>
          "This device's key is gone from the system's key store. It gets a new "
              'one, so others will see it as a new device.',
        DeviceKeyProblem.notKept =>
          "The system's key store can't be used, so others will see this as a new "
              'device each time you start Null9.',
      }),
    );
    api.onSignedOut = _onRefused;
    _live = LiveUpdates(
      connect: connectLive,
      cursors: () => Map.of(_cursors),
      onUpdate: _onUpdate,
      onSignedOut: () => unawaited(askWhyEnded()),
      onAccountDeleted: onAccountDeleted,
    );
    _live.status.addListener(_onLiveStatus);
    codeChecks = CodeChecks(
      _ownCall,
      usernameOf: (userId) => _members[_callServerId]?[userId]?.username,
      canRemember: canRemember,
      guestSignOf: guestSignOf,
      known: knownDevices,
      personCodeOf: calls.personCode,
    );
    typing = Typing(send: _live.send, isShared: sharesTyping ?? () => true);
    if (games case final games?) _activity = ActivityNews(games, _live.send);
    if (idleness != null) {
      _idleNews = IdleNews(
        idleness,
        isWatching: () => calls.watching.state.value.watched.isNotEmpty,
        send: _live.send,
      );
    }
    calls.state.addListener(_onCallState);
    // It has to hear of a changed screen, also when nothing shows it.
    shareFrame;
    appCover;
    _cameraNews;
    calls.cameras.addListener(_onCameras);
    calls.connection.addListener(_sayHowConnectionDoes);
    if (!_isCallElsewhere()) calls.watching.use(_WatchServer(this));
    _moves = _networks?.changes.listen(_onNetworkChanged);
    _needsNetwork.addListener(_lookForNetworks);
    _lookForNetworks();
    calls.watching.state.addListener(_followPredictions);
    streams.addListener(notifyListeners);
    rounds = CallRounds(this);
    signs = CallSigns(this);
    if (!_isCallElsewhere()) voice.onTalkKey = signs.onTalkKey;
    streamLog?.addListener(notifyListeners);
    tasks.addListener(notifyListeners);
    shelves.addListener(_onShelves);
    timer = CallTimers(this);
    teams.addListener(notifyListeners);
    knocks = Knocks(this);
  }

  final Future<TerminalSocket?> Function(String groupId)? _connectTerminal;
  final ServerAddress address;
  final Null9Api api;
  final void Function(SessionEnd end) _onEnded;
  final VoiceInput voice;

  /// The way to the login service of the server. Null in an app without one.
  final LoginBrowser? loginBrowser;

  /// Keeps a token that replaces the one before.
  final Future<void> Function(String token)? _onNewToken;
  CallService get calls => voice.calls;

  /// Covers what this person shares or streams.
  late final pauseCard = PauseCard(calls, callState);

  /// Enlarges it for viewers.
  late final shareZoom = ShareZoom(calls, callState);

  /// Keeps the frame, if they share only a part of their screen.
  late final shareFrame = ShareFrame(
    calls,
    callState,
    pauseCard,
    _settings,
    hasChannel: (channelId) => _serverOf(channelId) != null,
  );

  /// Covers the screen that they share while an app of their list is open there.
  late final appCover = AppCover(
    calls,
    callState,
    pauseCard,
    _settings,
    hasChannel: (channelId) => _serverOf(channelId) != null,
  );

  /// Whether the call on this device belongs to another session. Then nothing here may take
  /// it for its own.
  final bool Function() _isCallElsewhere;

  /// Completes once a call of another session that is ending has ended.
  final Future<void> Function()? _untilCallIsFree;

  bool get isCallElsewhere => _isCallElsewhere();

  /// [CallService.state], as long as the call can be this session's.
  ValueListenable<CallState> get callState => _ownCall;
  late final ValueNotifier<CallState> _ownCall = ValueNotifier(_ownCallNow);
  CallState get _ownCallNow =>
      _isCallElsewhere() ? const CallState() : calls.state.value;

  /// Whether this person is a guest: without an account, and here for one call only.
  bool get isGuest => false;

  /// Everything about watching and the talk key goes through this session again, after another
  /// one had it.
  void takeCalls() {
    calls.watching.use(_WatchServer(this));
    voice.onTalkKey = signs.onTalkKey;
  }

  late final LiveUpdates _live;
  late final CodeChecks codeChecks;

  /// Whom the person verified, in all calls.
  final KnownDevices knownDevices;

  /// Where the key of this device is. Null keeps it in memory only.
  final SecretStore? deviceKey;

  /// Whether to ask about the lists that other accounts left on this device, because the
  /// person has just signed in.
  bool asksAboutLists;
  late final Typing typing;

  /// The raised hands and breaks in this person's own call.
  late final CallSigns signs;

  /// Who knocks on this person's own call, and where this person knocked.
  late final Knocks knocks;

  final Settings? _settings;

  /// The emoji that people send to streams.
  late final streamReactions = StreamReactions(
    send: _live.send,
    settings: _settings,
  );

  /// Whether streams in a channel can get reactions, and this person sees what comes after the
  /// next release.
  bool hasStreamReactions(String channelId) =>
      triesLater &&
      (_details[_serverOf(channelId)]?.hasStreamReactions ?? false);

  /// The predictions in the call of this device and on its streams.
  late final predictions = Predictions(api);

  /// The video that this device watches together with others.
  late final videos = WatchTogether(api, send: _live.send);

  /// Whether people can watch videos together in a channel, and this person sees what comes
  /// after the next release.
  bool hasVideos(String channelId) =>
      triesLater && (_details[_serverOf(channelId)]?.hasVideos ?? false);

  /// Starts a video from YouTube in the voice channel [channel], and watches it. Throws an
  /// [ApiException].
  Future<Message?> startVideo(
    Channel channel, {
    required String title,
    required String youtubeId,
    required Duration position,
    required bool viewersControl,
  }) async {
    final serverId = _serverOf(channel.id);
    if (serverId == null) return null;
    final made = await api.startVideo(
      channel.id,
      title: title,
      nonce: PendingMessage.newNonce(),
      youtubeId: youtubeId,
      position: position,
      viewersControl: viewersControl,
    );
    if (_isDisposed) return null;
    videos.watch(made.id);
    if (streams.of(serverId) == null) {
      try {
        await streams.load(serverId);
      } on ApiException {
        // The video runs all the same, and its page doesn't need the list.
      }
    }
    streams.apply(serverId, made, isNew: true);
    return made;
  }

  /// Whether people can guess who wins in a channel, and this person sees what comes after the
  /// next release.
  bool hasPredictions(String channelId) =>
      triesLater &&
      !isGuest &&
      (_details[_serverOf(channelId)]?.hasPredictions ?? false);

  /// Looks where this device can take part now. The server says nothing about predictions that
  /// started before that.
  void _followPredictions() {
    final watching = calls.watching.state.value;
    final own = watching.own;
    final places = <PredictionPlace, bool>{
      if (_callChannelId case final channelId?)
        (channelId: channelId, streamId: null):
            calls.state.value.phase == CallPhase.inCall,
      if (own?.streamId case final streamId?)
        (channelId: own!.channelId, streamId: streamId): true,
      for (final share in watching.watched)
        if (share.streamId case final streamId?)
          (channelId: share.channelId, streamId: streamId):
              share.phase == WatchPhase.watching,
    };
    predictions.follow({
      for (final MapEntry(key: place, value: isReady) in places.entries)
        if (hasPredictions(place.channelId)) place: isReady,
    });
  }

  final bool Function() _triesNext;

  final bool Function() _wantsLinkPreviews;

  /// Looks at the page behind a link. Null if this device can't.
  final FindPreview? _findPreview;

  /// Whether the person sees previews of links, and lets this device make them.
  bool get showsLinkPreviews => triesNext && _wantsLinkPreviews();

  /// The previews to show under [message], each with its link in the text.
  List<(MessageLink, LinkPreview)> linkPreviewsOf(Message message) {
    if (message.previews.isEmpty || !_hasLinkPreviews(message.channelId)) {
      return const [];
    }
    final byUrl = {
      for (final preview in message.previews) preview.url: preview,
    };
    return [
      for (final (:link, :typed) in previewLinks(message.body))
        if (byUrl[typed] case final preview?) (link, preview),
    ];
  }

  bool _hasLinkPreviews(String channelId) =>
      showsLinkPreviews &&
      (_details[_serverOf(channelId)]?.hasLinkPreviews ?? false);

  /// Looks at the pages behind the links in a message that the person just sent, and adds
  /// what they say about themselves. Nobody else's device ever asks those pages.
  Future<void> _addPreviews(Message sent) async {
    final find = _findPreview;
    if (find == null || !_hasLinkPreviews(sent.channelId)) return;
    final found = [
      for (final (:link, :typed) in previewLinks(sent.body))
        (typed, find(link.uri)),
    ];
    for (final (typed, looking) in found) {
      final preview = await looking;
      if (preview == null) continue;
      // Either switch can have been turned meanwhile.
      if (_isDisposed || !_hasLinkPreviews(sent.channelId)) return;
      try {
        // The live update brings it on screen.
        await api.addLinkPreview(sent.id, typed, preview);
      } on ApiException {
        // The link stays alone, as if the page had nothing to show.
      }
    }
  }

  void _onSent(Message sent) => unawaited(_addPreviews(sent));

  /// Whether the person sees what is coming in the next release. See `Settings.triesNext`.
  bool get triesNext => _triesNext();

  final bool Function() _triesLater;

  /// Connects to the whiteboard with this id.
  final Future<LiveSocket> Function(String boardId)? connectBoard;

  /// Whether the person sees what comes after that. See `Settings.triesLater`.
  bool get triesLater => _triesLater();

  /// Where this person has read what happens with a question to the AI.
  final AiNotices aiNotices;
  late final aiLine = AiLine(api.ai);

  /// The AI that people can ask in [channel], on the server on screen. Null where they can't,
  /// or don't see what is coming.
  ServerAi? aiIn(Channel? channel) => switch (server?.ai) {
    final ai? when triesLater && ai.isOn && channel?.ai != null => ai,
    _ => null,
  };

  /// The texts that the person saved for the message box. Null while they don't see what comes
  /// after the next release.
  ShortCommands? get shortCommands => switch (_settings) {
    final settings? when triesLater => ShortCommands(settings),
    _ => null,
  };

  final DirectMessages? Function(Session session)? _makeDirect;
  DirectMessages? _direct;
  bool _isDirectClosed = false;

  /// Private conversations. Null in an app without them, and as long as the person does not
  /// see what is coming.
  DirectMessages? get direct => triesNext && !_isDirectClosed
      ? _direct ??= _makeDirect?.call(this)
      : null;

  /// The conversations whose newest message is on screen.
  final Set<DirectChat> chatsInView = {};

  late final Friends _friends = Friends(api);

  /// Null as long as the person does not see what is coming. They load with the first look.
  Friends? get friends => triesNext ? (_friends..want()) : null;

  final _chatRequests = StreamController<DirectChat>.broadcast();

  /// Conversations to bring on screen, from a window or a menu.
  Stream<DirectChat> get chatRequests => _chatRequests.stream;
  void showChat(DirectChat chat) => _chatRequests.add(chat);

  /// Ends private conversations before the rest. See [DirectMessages.close].
  Future<void> closeDirect({required bool erases}) async {
    if (_isDirectClosed) return;
    _isDirectClosed = true;
    await _direct?.close(erases: erases);
  }

  /// The games on this computer. Null on a phone.
  final GameSharing? games;

  /// This person's own connection to Steam.
  final SteamLink? steam;
  ActivityNews? _activity;
  IdleNews? _idleNews;
  late final channelPeople = ChannelPeople(api);
  late final counters = Counters(api);

  /// What the people in the call of this device do together, such as a ready check.
  late final CallRounds rounds;

  /// When people are free, for the questions that are open, with what the person marked.
  late final ownTimes = OwnTimesBook(
    api,
    ownId: account.id,
    changes: messageChanges,
  );
  late final tournaments = Tournaments(api.tournaments);
  late final decisions = Decisions(api);

  /// The timer of the call that this device is in.
  late final CallTimers timer;
  late final _talking = TalkingNews(_live.send);
  late final _closedNews = ClosedNews(_live.send);
  late final _connections = ConnectionNews(_live.send);
  late final reports = ReportNews(api.reports.reports);
  late final pictures = ProfilePictures(api);
  late final shelfPictures = ProfilePictures.shelf(api.shelf);
  late final emojiPictures = ProfilePictures.emoji(api);
  late final banners = ProfilePictures.banners(api);
  late final _joinSounds = LoadedJoinSounds(api);

  /// What people stream, also without being in voice.
  late final streams = Streams(
    api,
    calls,
    askForPlace: (channelId, {required withSound}) =>
        _askForPlace(() => api.shareInCall(channelId, withSound: withSound)),
    onNotice: _sayOfCall,
  );

  /// How this device's last streams went. Null in an app that doesn't count that.
  final StreamLog? streamLog;

  /// What people plan to do together.
  late final events = PlannedEvents(
    api,
    areShownOn: (serverId) =>
        triesLater && (_details[serverId]?.hasEvents ?? false),
  )..addListener(_onEvents);

  void _onEvents() {
    // Before they count as unread, so that nothing is drawn for that.
    for (final timeline in inView) {
      if (timeline.root == null) markRead(timeline);
    }
    var hasChanged = false;
    for (final serverId in [..._details.keys]) {
      hasChanged = _countPosts(serverId) || hasChanged;
    }
    if (hasChanged) notifyListeners();
  }

  /// Counts the events posted in each channel that this person has not read. Says whether
  /// that changed something.
  bool _countPosts(String serverId) {
    var hasChanged = false;
    for (final channel in _details[serverId]!.channels) {
      final count = _unreadPosts(serverId, channel);
      if (count == channel.unreadEvents) continue;
      hasChanged = true;
      _replaceChannel(serverId, channel.withUnreadEvents(count));
    }
    return hasChanged;
  }

  int _unreadPosts(String serverId, Channel channel) =>
      !events.areShownOn(serverId)
      ? 0
      : events
            .postsIn(serverId, channel.id)
            .where(
              (event) =>
                  event.post!.seq > channel.readSeq &&
                  event.madeBy != account.id &&
                  !event.isCalledOff,
            )
            .length;

  /// The events that stand between the messages of a channel on the server on screen.
  List<PlannedEvent> eventsPostedIn(String channelId) =>
      showsEvents ? events.postsIn(_serverId!, channelId) : const [];

  /// The text channels where this person can post an event.
  List<Channel> get channelsForPosts => [
    for (final channel in textChannelsOf(_serverId ?? ''))
      if (channel.may('send_messages')) channel,
  ];

  /// The games whose news the server posts.
  late final gameNews = NewsLists(
    api,
    areShownOn: (serverId) =>
        showsGameNews && (_details[serverId]?.hasGameNews ?? false),
  )..addListener(notifyListeners);

  /// Whether the person sees news of games as such. Apps show a text about them otherwise.
  bool get showsGameNews => triesLater;

  /// Whether the app shows events on the server on screen.
  bool get showsEvents => events.areShownOn(_serverId ?? '');

  /// Whether people can plan streams on the server on screen, and the app shows that.
  bool get showsStreamPlans => showsEvents && (server?.hasStreamPlans ?? false);

  /// The group's game servers, for who runs which at home.
  late final gameServers = GameServers(
    api,
    areShownOn: (serverId) => triesLater && _details.containsKey(serverId),
  )..addListener(_onGameServers);
  bool _hadGameServers = false;

  /// The lists of pages change only when the first one is there or the last one is gone.
  void _onGameServers() {
    if (hasGameServers == _hadGameServers) return;
    _hadGameServers = hasGameServers;
    notifyListeners();
  }

  /// Whether the server on screen shows this person any.
  bool get hasGameServers => gameServers.hasAny(_serverId);

  /// Whether the page "Events" has anything on it.
  bool get hasEventsPage => showsEvents || showsTournaments;

  /// The voice channels in which an event can be. A temporary one is gone before that.
  List<Channel> get channelsForEvents => [
    for (final channel in voiceChannels)
      if (channel.temporary == null) channel,
  ];

  bool get canPlanEvents =>
      (server?.permissions.contains(makeEvents) ?? false) &&
      channelsForEvents.isNotEmpty;

  /// Asks for the events, the game servers and the game shelves that are not here yet.
  void lookForEvents() {
    _details.keys.forEach(events.look);
    _details.keys.forEach(gameServers.look);
    _details.keys.forEach(shelves.look);
    // The switch for them may have changed.
    _onEvents();
  }

  /// What each server tells people who open it.
  late final welcomes = Welcomes(api, isOn: () => triesLater)
    ..addListener(notifyListeners);

  /// Calls that are split into teams.
  late final teams = CallTeams(this);
  bool _isDisposed = false;

  Account account;

  /// The id that the account had at sign-in. What this device keeps belongs to that one, even
  /// if the server says later that the person is someone else.
  final String signedInId;

  /// Whether the forms that the person began were erased from this device. A window that is
  /// still open must not save its own again.
  bool areFormsErased = false;

  /// Why nothing could be loaded yet.
  ApiException? problem;
  Timer? _startAgain;
  bool _isStarting = false;
  bool _isPaused = false;

  /// Whether [servers] came from the server yet.
  bool isLoaded = false;
  List<ServerSummary> servers = const [];
  final Map<String, ServerDetails> _details = {};
  final Map<String, Map<String, Member>> _members = {};

  /// The last event seen in each server.
  final Map<String, int> _cursors = {};

  /// Messages that arrived since each server was last asked for, because the
  /// answer may not count them yet.
  final Map<String, List<Message>> _sinceLoad = {};
  final Map<String, Future<void>> _loading = {};
  final Set<String> _loadAgain = {};

  String? _serverId;
  final Map<String, String> _channelIds = {};
  final Map<String, Timeline> _timelines = {};
  Timeline? thread;

  /// Closed threads that still have something to send or to finish writing, by
  /// the message that started them.
  final Map<String, Timeline> _closedThreads = {};

  /// The streams whose chat is open in a window of their own, by the message that started
  /// them, once for each place that shows it. It is among [_closedThreads] unless it is
  /// [thread] too.
  final _inWindows = <String>[];

  Iterable<Timeline> get _open => [
    ..._timelines.values,
    ?thread,
    ..._closedThreads.values,
  ];

  ValueListenable<LiveStatus> get liveStatus => _live.status;

  /// The server on screen. Null until it has loaded, or if there is none.
  ServerDetails? get server => _details[_serverId];
  String? get serverId => _serverId;

  /// A server as far as it is loaded, on screen or not.
  ServerDetails? detailsOf(String serverId) => _details[serverId];

  /// The channel on screen.
  Channel? get channel => _channel(server, _channelIds[_serverId]);
  Timeline? get timeline => _timelines[channel?.id];

  /// Whether a voice message waits in a channel to be sent.
  bool hasVoiceDraft(String channelId) =>
      switch (_timelines[channelId]?.voiceDraft.value) {
        final draft? => draft.phase != DraftPhase.failed,
        null => false,
      };

  /// Any server that this person is on. Null until it has loaded.
  ServerDetails? loadedServer(String id) => _details[id];

  /// The channel with [id] on the server on screen, or null.
  Channel? channelHere(String? id) => _channel(server, id);

  /// The messages of [channel], for a place beside the channel on screen.
  Timeline timelineOf(Channel channel) =>
      _timelines[channel.id] ??= _channelTimeline(channel.id)..load();

  Timeline _channelTimeline(String channelId) =>
      Timeline.channel(api, channelId, wait: slowWaitIn(channelId))
        ..onSent = _onSent;

  Timeline _threadTimeline(Message root) =>
      Timeline.thread(api, root, wait: slowWaitIn(root.channelId))
        ..onSent = _onSent;

  /// By channel.
  final Map<String, SlowWait> _slowWaits = {};

  /// How long this person still has to wait in a channel. For every thread of it too.
  SlowWait slowWaitIn(String channelId) =>
      _slowWaits[channelId] ??= SlowWait(() => _secondsBetween(channelId));

  /// How long slow mode makes this person wait between two messages. 0 for not at all.
  int _secondsBetween(String channelId) {
    if (!triesNext) return 0;
    final channel = loadedChannel(channelId);
    if (channel == null || channel.may('manage_messages')) return 0;
    return channel.slowModeSeconds ?? 0;
  }

  void _tellSlowWaits(ServerDetails server) {
    for (final channel in server.channels) {
      if ((channel.slowModeSeconds ?? 0) == 0 &&
          !_slowWaits.containsKey(channel.id)) {
        continue;
      }
      slowWaitIn(channel.id).tell(channel.slowModeWait, seq: server.seq);
    }
  }

  static Channel? _channel(ServerDetails? server, String? id) =>
      server?.channels.where((channel) => channel.id == id).firstOrNull;

  bool hasUnread(String serverId) =>
      _details[serverId]?.channels.any((channel) => channel.unread > 0) ??
      false;

  final _arrivals = StreamController<ArrivedMessage>.broadcast();
  final _pokes = StreamController<LivePoke>.broadcast();
  final _badgeChanges = StreamController<String>.broadcast();
  final _serverChanges = StreamController<String>.broadcast();
  final _tableNews = StreamController<LiveTable>.broadcast();
  final _tableMisses = StreamController<void>.broadcast();
  final _reportUpdates = StreamController<LiveUpdate>.broadcast();
  final _liveStarts = StreamController<ArrivedMessage>.broadcast();
  final _readyMatches = StreamController<ReadyMatch>.broadcast();
  final _eventNotices = StreamController<EventNotice>.broadcast();
  final _voteNotices = StreamController<VoteNotice>.broadcast();
  final _reads = StreamController<ReadMark>.broadcast();
  final _taskNews = StreamController<LiveUpdate>.broadcast();
  final _deletions = StreamController<String>.broadcast();
  final _messageChanges = StreamController<Message?>.broadcast();
  final _lostChannels = StreamController<String>.broadcast();

  // These run at once, because sending and playing must stop before the server
  // hears that something changed.
  late final CallDevices _callDevices;
  final _callMessages = StreamController<Json>.broadcast(sync: true);
  final _callConnections = StreamController<void>.broadcast(sync: true);
  final _callDisconnections = StreamController<void>.broadcast(sync: true);
  final _whisperAnswers = WhisperAnswers();
  final _whisperChanges = StreamController<void>.broadcast(sync: true);
  final _nameChanges = StreamController<void>.broadcast();

  /// Whose whispers this person accepts. Null until the server has said so.
  WhisperChoices? get whisperChoices => _whisperChoices;
  WhisperChoices? _whisperChoices;

  /// Whether the app shows who whispers to this person. It plays no whisper otherwise.
  bool get showsWhispers => _showsWhispers;
  bool _showsWhispers = false;
  set showsWhispers(bool shows) {
    _showsWhispers = shows;
    if (!_whisperChanges.isClosed) _whisperChanges.add(null);
  }

  Future<void> loadWhisperChoices() async {
    try {
      _setWhisperChoices(await api.whisperChoices());
    } on ApiException {
      // The server keeps to them anyway. The next connection tries again.
    }
  }

  void _setWhisperChoices(WhisperChoices choices) {
    if (_ended.isCompleted) return;
    _whisperChoices = choices;
    _whisperChanges.add(null);
    notifyListeners();
  }

  /// Takes effect here at once, also if the server can't be reached. Throws an
  /// [ApiException] then, because the server would forget it.
  Future<void> setWhispersOn({required bool on}) => _changeWhispers(
    (old) => WhisperChoices(areOn: on, blocked: old.blocked),
    () => api.setWhispersOn(on: on),
  );

  Future<void> setWhispersBlocked(String userId, {required bool blocked}) =>
      _changeWhispers(
        (old) => WhisperChoices(
          areOn: old.areOn,
          blocked: blocked
              ? {...old.blocked, userId}
              : ({...old.blocked}..remove(userId)),
        ),
        () => api.setWhispersBlocked(userId, blocked: blocked),
      );

  Future<void> _changeWhispers(
    WhisperChoices Function(WhisperChoices old) change,
    Future<void> Function() save,
  ) async {
    _setWhisperChoices(change(_whisperChoices ?? const WhisperChoices()));
    await save();
  }

  final _watchMessages = StreamController<Json>.broadcast(sync: true);
  final _watchConnections = StreamController<void>.broadcast(sync: true);
  final _presences = StreamController<void>.broadcast(sync: true);
  final _notificationChanges = StreamController<void>.broadcast();
  final _settingsChanges = StreamController<void>.broadcast();
  final _profileChanges = StreamController<String>.broadcast();
  final _reconnections = StreamController<void>.broadcast();
  final _ended = Completer<void>();

  /// The ids of people who changed something in their profile.
  Stream<String> get profileChanges => _profileChanges.stream;

  /// Tells the person about something that went wrong by itself.
  void say(String problem) => _sayOfCall(problem);

  final _directNews = StreamController<Json>.broadcast(sync: true);

  /// Everything from the server about private messages, whose types start with `direct`. The
  /// first one after each connection has the type `direct`.
  Stream<Json> get directNews => _directNews.stream;

  /// Our device for private messages, with the same key as in calls.
  Future<CallDevice> directDevice(String identity) =>
      _callDevices.forCall(identity);

  /// Tells when the live connection is back. The server may have been updated meanwhile.
  Stream<void> get reconnections => _reconnections.stream;

  /// New messages from others, as they arrive.
  Stream<ArrivedMessage> get arrivals => _arrivals.stream;
  Stream<ReadMark> get reads => _reads.stream;

  /// Others who want this person's attention now.
  Stream<LivePoke> get pokes => _pokes.stream;

  /// The ids of servers where this person was given a badge, or answered one elsewhere.
  Stream<String> get badgeChanges => _badgeChanges.stream;

  /// The ids of servers that were changed, or where too much was missed to know.
  Stream<String> get serverChanges => _serverChanges.stream;

  /// Whether this person can give badges on the server on screen.
  bool get mayGiveBadges =>
      triesLater && (server?.permissions.contains(giveBadges) ?? false);

  /// The dice and turns of the call that this device is in.
  Stream<LiveTable> get tableNews => _tableNews.stream;

  /// Tells when something of [tableNews] may have been missed.
  Stream<void> get tableMisses => _tableMisses.stream;

  /// A [LiveReportsChanged] for each new report that this person can read, and a
  /// [LiveReportHandled] when someone looked at one of theirs.
  Stream<LiveUpdate> get reportUpdates => _reportUpdates.stream;

  /// Streams that just started, of people whom this person follows.
  Stream<ArrivedMessage> get liveStarts => _liveStarts.stream;

  /// Matches of tournaments that this person can play from now on.
  Stream<ReadyMatch> get readyMatches => _readyMatches.stream;

  /// Whether the person sees tournaments on the server on screen, which may be too old for
  /// them.
  bool get showsTournaments => triesLater && (server?.hasTournaments ?? false);

  /// What paper fell already in messages about people's days.
  late final fallenPaper = FallenPaper(_settings);

  /// The id of the server that has the channel, if it is loaded.
  String? serverOfChannel(String channelId) => _serverOf(channelId);

  /// The servers that celebrate people's days, if the person sees that.
  List<ServerSummary> get celebratingServers => [
    if (triesLater)
      for (final server in servers)
        if (_details[server.id]?.hasCelebrations ?? false) server,
  ];

  /// Whether the person sees what was decided on the server on screen.
  bool get showsDecisions => triesLater && (server?.hasDecisions ?? false);

  /// News about events that this person comes to. The same one can arrive again.
  Stream<EventNotice> get eventNotices => _eventNotices.stream;

  /// What the server tells this person about votes on a game night.
  Stream<VoteNotice> get voteNotices => _voteNotices.stream;

  /// What the server warns about, if this person runs it. Tells its listeners each time that
  /// the server says it.
  final healthWarnings = ValueNotifier<List<HealthWarning>>(const []);
  Timer? _healthIsOver;

  /// The server says nothing on a new connection if there is nothing to warn about.
  void _missHealth() {
    _healthIsOver?.cancel();
    if (healthWarnings.value.isEmpty) return;
    _healthIsOver = Timer(
      const Duration(seconds: 5),
      () => healthWarnings.value = const [],
    );
  }

  /// Each [LiveTaskGiven] and [LiveTaskSeen].
  Stream<LiveUpdate> get taskNews => _taskNews.stream;

  /// Whether this person can poke someone now, on the server on screen or on [serverId].
  bool mayPoke(String userId, {String? serverId}) {
    final id = serverId ?? _serverId;
    return userId != account.id &&
        (_details[id]?.permissions.contains('poke') ?? false) &&
        (_online[id]?.contains(userId) ?? false);
  }

  /// The ids of messages that are deleted.
  Stream<String> get deletions => _deletions.stream;

  /// Every message that is new or changed, on any server. Null when so much was missed that
  /// any message may have changed.
  Stream<Message?> get messageChanges => _messageChanges.stream;

  /// The ids of channels that are gone, or that the person may no longer see.
  Stream<String> get lostChannels => _lostChannels.stream;

  /// When the notification settings on the server may differ from those known
  /// here: after every new connection, and after a change on another device.
  Stream<void> get notificationChanges => _notificationChanges.stream;

  /// The same for what the person's devices have in common.
  Stream<void> get settingsChanges => _settingsChanges.stream;

  /// Completes once the person is signed out.
  Future<void> get ended => _ended.future;

  /// The timelines whose newest message can be seen now.
  final Set<Timeline> inView = {};

  /// Whether [message] would show up in front of the person.
  bool isOnScreen(Message message) => _shownFor(message).isNotEmpty;

  List<Timeline> _shownFor(Message message) => [
    for (final timeline in inView)
      if (timeline.channelId == message.channelId &&
          timeline.root?.id == message.threadRootId)
        timeline,
  ];

  final Map<String, List<FollowedThread>> _threads = {};

  /// The followed threads of the server on screen, the newest reply first. Null
  /// until they have loaded. Holds only the first page.
  List<FollowedThread>? get followedThreads => _threads[_serverId];

  String nameOf(String userId, {String? serverId}) {
    final id = serverId ?? _serverId;
    return _members[id]?[userId]?.displayName ??
        _guestOn(id, userId)?.name ??
        'Someone';
  }

  /// The name that any server here gives them now, or null.
  String? currentNameOf(String userId) =>
      [
        ?_members[_callServerId]?[userId],
        for (final members in _members.values) ?members[userId],
      ].firstOrNull?.displayName ??
      _guestOnAny(userId)?.name;

  /// By server, then channel, then person.
  final Map<String, Map<String, Map<String, Guest>>> _guests = {};

  /// Everyone who was a guest since the app started. They are never remembered for later
  /// calls, also when the server has forgotten them by the time that a call ends.
  final Set<String> _wereGuests = {};

  Guest? _guestOn(String? serverId, String userId) => [
    for (final guests
        in _guests[serverId]?.values ?? const <Map<String, Guest>>[])
      ?guests[userId],
  ].firstOrNull;

  Guest? _guestOnAny(String userId) =>
      [for (final id in _guests.keys) ?_guestOn(id, userId)].firstOrNull;

  /// What stands beside the name of a guest. Null for everyone else.
  GuestSign? guestSignOf(String userId) {
    final guest = _guestOnAny(userId);
    if (guest == null) return null;
    final host = guest.guestOf;
    return GuestSign(
      host: host == null ? null : currentNameOf(host),
      until: guest.expiresAt,
    );
  }

  /// The name of someone with whose guest they are, for a sentence. Where the name stands
  /// alone, the mark belongs beside it.
  String nameInWords(String userId, {String? serverId}) {
    final name = nameOf(userId, serverId: serverId);
    final sign = guestSignOf(userId);
    return sign == null ? name : '$name (${sign.inText})';
  }

  /// Whether the devices of someone may be noted for later calls. The key of a guest is gone
  /// after this one.
  bool canRemember(String userId) => !_wereGuests.contains(userId);

  /// Someone on any server that is loaded, and the name of that server.
  ({String name, String server})? findPerson(String userId) => [
    for (final server in servers)
      if (_members[server.id]?[userId] case final member?)
        (name: member.displayName, server: server.name),
  ].firstOrNull;

  /// Someone as any server here knows them now, or null.
  Member? findMember(String userId) =>
      [for (final members in _members.values) ?members[userId]].firstOrNull;

  /// Everyone on the server on screen, by name.
  List<Member> get members => [...?_members[_serverId]?.values]
    ..sort(
      (a, b) =>
          a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
    );

  /// Everyone on any server that this person is on, in no order.
  Iterable<Member> membersOn(String serverId) =>
      _members[serverId]?.values ?? const [];

  /// Everyone who shares a server with this person, by name.
  List<Member> get everyone =>
      [
        ...{
          for (final members in _members.values)
            for (final member in members.values) member.id: member,
        }.values,
      ]..sort(
        (a, b) =>
            a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
      );

  /// The names of the servers that [userId] is on too.
  List<String> serversWith(String userId) => [
    for (final server in sharedServers(userId)) server.name,
  ];

  /// The servers that [userId] is on too.
  List<ServerSummary> sharedServers(String userId) => [
    for (final server in servers)
      if (_members[server.id]?.containsKey(userId) ?? false) server,
  ];

  /// Null for someone who is not on the server on screen.
  Member? memberOf(String userId) => _members[_serverId]?[userId];

  /// Another object whenever anything about the members changed.
  Object? get membersState => _members[_serverId];

  int get memberCount => _members[_serverId]?.length ?? 0;

  String? usernameOf(String userId) => _members[_serverId]?[userId]?.username;

  void start() {
    _secondTry?.cancel();
    _startAgain?.cancel();
    unawaited(_start());
  }

  Future<void> _start() async {
    if (_isStarting) return;
    _isStarting = true;
    try {
      final before = account.id;
      account = await api.me();
      // Another account must not see what this one knew.
      if (account.id != before) {
        await knownDevices.open(address, account);
        asksAboutLists = true;
      }
      final found = await api.servers();
      if (_isDisposed) return;
      servers = found;
      // They may have left one on another device.
      unawaited(
        sectionDrafts.keepOnly({for (final server in found) server.id}),
      );
      // The one to open first can be gone.
      if (!isLoaded && !found.any((server) => server.id == _serverId)) {
        _serverId = null;
      }
      isLoaded = true;
      for (final server in found) {
        _cursors[server.id] = server.seq;
      }
      _serverId ??= found.firstOrNull?.id;
      problem = null;
      if (!_isPaused) _live.start();
      await Future.wait([for (final server in found) _load(server.id)]);
    } on ApiException catch (error) {
      if (_isDisposed) return;
      problem = error;
      if (!_isResting) _startAgain = Timer(_pause, start);
    } finally {
      _isStarting = false;
    }
    notifyListeners();
  }

  /// Ends the live updates, for when nobody looks at the app. Answers the last event
  /// seen in each server, unless there were no live updates yet, and the newest number in
  /// each private conversation.
  Map<String, int> pause() {
    _isPaused = true;
    _hasFreshCalls = false;
    _live.stop();
    _callDisconnections.add(null);
    return {
      if (_wasReady) ..._cursors,
      for (final chat in direct?.chats ?? const <DirectChat>[])
        ?chat.id: chat.newest,
    };
  }

  void _onLiveStatus() {
    if (liveStatus.value.isConnected) return;
    _hasFreshCalls = false;
    _callDisconnections.add(null);
  }

  /// Whether the live updates run, so that what this knows is right at this moment.
  bool get isLive => _hasFreshCalls;

  final NetworkChanges? _networks;
  StreamSubscription<void>? _moves;

  late final _needsNetwork = Listenable.merge([
    calls.state,
    calls.streaming.state,
    calls.watching.state,
  ]);

  void _lookForNetworks() => _networks?.isUrgent =
      calls.state.value.phase != CallPhase.idle ||
      calls.streaming.state.value.isOn ||
      calls.watching.state.value.watched.isNotEmpty ||
      homeCall == HomeCall.away;

  /// Everything goes over at once. By itself, each connection would wait until the old way
  /// has failed.
  void _onNetworkChanged(NetworkKind kind) {
    // The call is first, and sends nothing before the server knows us again. The session that
    // it belongs to does this, because only its connection gets the answer.
    if (!_isCallElsewhere()) calls.networkChanged(kind);
    _live.networkChanged();
    _leftNetwork = kind == NetworkKind.mobile || kind == NetworkKind.other;
    if (homeCall == HomeCall.away && kind != NetworkKind.mobile) {
      homeCall = HomeCall.back;
      _lookForNetworks();
      notifyListeners();
    }
  }

  /// Whether this device left a network since it joined the call, for one that may not lead
  /// to everything at home.
  bool _leftNetwork = false;

  /// Set beside [failedCall] when that call is lost because its server only works at home.
  HomeCall? homeCall;

  Future<void> _lookWhetherAtHome() async {
    final failed = failedCall;
    if (!await isOnlyAtHome(address.host)) return;
    if (_isDisposed || failedCall != failed || failed == null) return;
    // It can have come back already.
    if (!_leftNetwork) return;
    homeCall = HomeCall.away;
    _lookForNetworks();
    notifyListeners();
  }

  /// Gets everything that was missed since [pause].
  void resume() {
    _isPaused = false;
    if (_isResting) {
      unawaited(askToGoOn());
    } else if (isLoaded) {
      _live.start();
    }
  }

  /// Connects again now instead of waiting.
  void tryNow() {
    if (problem != null) {
      start();
    } else {
      _live.tryNow();
    }
  }

  static const _pause = Duration(seconds: 10);
  final Map<String, Timer> _loadLater = {};

  /// Loads a server again when the person's timeout or a lockdown there ends, because the
  /// server does not say so by itself.
  final Map<String, Timer> _timeouts = {};

  void _watchTimeout(ServerDetails server) {
    _timeouts.remove(server.id)?.cancel();
    final ends = [?server.timedOutUntil, ?server.lockdown?.until]..sort();
    if (ends.isEmpty) return;
    final until = ends.first;
    final left = until.difference(DateTime.now());
    // This device's clock may be ahead of the server's.
    final wait = left.isNegative ? const Duration(seconds: 30) : left;
    _timeouts[server.id] = Timer(
      wait + const Duration(seconds: 1),
      () => _load(server.id),
    );
  }

  /// Loads a server. Tries again by itself if the server could not answer. Asking again while it loads makes it load once more after.
  Future<void> _load(String serverId) {
    _loadLater.remove(serverId)?.cancel();
    if (_loading[serverId] case final loading?) {
      _loadAgain.add(serverId);
      return loading;
    }
    return _loading[serverId] = _loadNow(serverId).whenComplete(() {
      _loading.remove(serverId);
    });
  }

  Future<void> _loadNow(String serverId) async {
    do {
      _loadAgain.remove(serverId);
      _sinceLoad[serverId] = [];
      try {
        final needsMembers = !_members.containsKey(serverId);
        final (details, threads, _, _) = await (
          api.server(serverId),
          api.threads(serverId),
          needsMembers ? _loadMembers(serverId) : Future<void>.value(),
          streams.isStale(serverId)
              ? streams.load(serverId)
              : Future<void>.value(),
        ).wait;
        if (_isDisposed || !_cursors.containsKey(serverId)) return;
        final old = _details[serverId];
        _details[serverId] = details.inParts;
        _countPosts(serverId);
        _watchTimeout(details);
        // A timeout decides whether they can change the shelf.
        if (old != null &&
            (old.timedOutUntil == null) != (details.timedOutUntil == null)) {
          shelves.miss(serverId);
        } else if (shelves.of(serverId)?.canEdit == false) {
          unawaited(_dropSectionTexts(serverId));
        }
        _tellSlowWaits(details);
        if (serverId == _callServerId) {
          _limitShare(details.myScreenLimits);
          if (callChannel case final channel?) {
            final before = _channel(old, channel.id)?.sound;
            if (before != null && before.mode != channel.sound.mode) {
              // It changes what others hear of this person's room.
              callNotice = channel.sound.isForMusic
                  ? '${channel.name} is for music now. Noise removal is off, so '
                        'others also hear the room you are in.'
                  : '${channel.name} is for voice now. Noise removal works as '
                        'you set it.';
            }
            unawaited(calls.setSound(channel.sound));
          }
        }
        _limitStream();
        _threads[serverId] = threads.threads;
        servers = [
          for (final server in servers)
            server.id == serverId ? details : server,
          if (!servers.any((server) => server.id == serverId)) details,
        ];
        _serverId ??= serverId;
        _dropChannels({
          for (final channel in old?.channels ?? const <Channel>[])
            if (_channel(details, channel.id) == null) channel.id,
        });
        unawaited(events.look(serverId));
        unawaited(gameServers.look(serverId));
        unawaited(shelves.look(serverId));
        for (final message in _sinceLoad.remove(serverId)!) {
          if (message.seq > details.seq) _count(serverId, message);
        }
        _tidy(serverId);
      } on ParallelWaitError {
        _sinceLoad.remove(serverId);
        if (_isDisposed) return;
        if (_cursors.containsKey(serverId) && !_loadAgain.contains(serverId)) {
          _loadLater[serverId] = Timer(_pause, () => _load(serverId));
        }
      }
      if (_isDisposed) return;
      notifyListeners();
      await _loadPlaceRoles(serverId);
      if (_isDisposed) return;
    } while (_loadAgain.contains(serverId));
  }

  final Map<String, List<PlaceRole>> _placeRoles = {};

  /// The roles that people on the server on screen hold in one place only, as far as the
  /// person sees those places. Empty on an older server.
  List<PlaceRole> get placeRoles => _placeRoles[_serverId] ?? const [];

  /// They only settle what to offer, so without an answer the last ones stay until the server
  /// loads again.
  Future<void> _loadPlaceRoles(String serverId) async {
    if (!(_details[serverId]?.knowsPlaceRoles ?? false)) return;
    try {
      final held = await api.permissions.placeRoles(serverId);
      if (_isDisposed || !_cursors.containsKey(serverId)) return;
      if (listEquals(_placeRoles[serverId] ?? const [], held)) return;
      _placeRoles[serverId] = held;
      notifyListeners();
    } on ApiException {
      return;
    }
  }

  final Map<String, Future<void>> _loadingMembers = {};
  final Set<String> _loadMembersAgain = {};
  final Map<String, Timer> _loadMembersLater = {};

  /// Loads the members of a server, in the same way as [_load].
  Future<void> _loadMembers(String serverId) {
    _loadMembersLater.remove(serverId)?.cancel();
    if (_loadingMembers[serverId] case final loading?) {
      _loadMembersAgain.add(serverId);
      return loading;
    }
    return _loadingMembers[serverId] = _loadMembersNow(serverId)
        .whenComplete(() {
          _loadingMembers.remove(serverId);
        });
  }

  Future<void> _loadMembersNow(String serverId) async {
    do {
      _loadMembersAgain.remove(serverId);
      try {
        final members = await api.members(serverId);
        if (_isDisposed || !_cursors.containsKey(serverId)) return;
        _members[serverId] = {for (final member in members) member.id: member};
        _nameChanges.add(null);
        notifyListeners();
      } on ApiException {
        if (_isDisposed || !_cursors.containsKey(serverId)) return;
        if (_loadMembersAgain.contains(serverId)) continue;
        // Names stay as they were until then.
        _loadMembersLater[serverId] = Timer(
          _pause,
          () => _loadMembers(serverId),
        );
      }
    } while (_loadMembersAgain.contains(serverId));
  }

  /// Drops what is no longer there, and opens a channel if none is.
  void _tidy(String serverId) {
    final details = _details[serverId]!;
    if (_channel(details, _channelIds[serverId]) == null) {
      if (serverId == _serverId) _closeThread();
      final first = details.channels
          .where((channel) => channel.kind == ChannelKind.text)
          .firstOrNull;
      if (first == null) {
        _channelIds.remove(serverId);
      } else {
        _channelIds[serverId] = first.id;
      }
    }
    if (serverId == _serverId) _openTimeline();
    if (_callServerId == serverId && callChannel == null) _loseCall();
  }

  /// The emoji of each server. Null for one that is too old to have any.
  final Map<String, EmojiList?> _emoji = {};
  final Set<String> _loadingEmoji = {};
  final Set<String> _loadEmojiAgain = {};
  final Map<String, Timer> _loadEmojiLater = {};

  /// The emoji of a server. Null while they load, if it can't have any, and for people who
  /// don't see what is coming in the next release. Asks for them once someone needs them.
  EmojiList? emojiOf(String? serverId) {
    if (serverId == null || !triesNext) return null;
    if (!_emoji.containsKey(serverId) &&
        !_loadEmojiLater.containsKey(serverId) &&
        _cursors.containsKey(serverId) &&
        !_loadingEmoji.contains(serverId)) {
      unawaited(_loadEmoji(serverId));
    }
    return _emoji[serverId];
  }

  /// The same for the server that a channel is on.
  EmojiList? emojiIn(String channelId) => emojiOf(_serverOf(channelId));

  /// The name of the server that a channel is in, which need not be the open one.
  String? serverNameOf(String channelId) =>
      _details[_serverOf(channelId)]?.name;

  Future<void> _loadEmoji(String serverId) async {
    _loadEmojiLater.remove(serverId)?.cancel();
    if (!_loadingEmoji.add(serverId)) {
      _loadEmojiAgain.add(serverId);
      return;
    }
    do {
      _loadEmojiAgain.remove(serverId);
      try {
        final found = await api.serverEmoji(serverId);
        if (_isDisposed || !_cursors.containsKey(serverId)) break;
        _emoji[serverId] = found;
        notifyListeners();
      } on ApiException {
        if (_isDisposed || !_cursors.containsKey(serverId)) break;
        if (_loadEmojiAgain.contains(serverId)) continue;
        // Messages show the names until then.
        _loadEmojiLater[serverId] = Timer(_pause, () => _loadEmoji(serverId));
      }
    } while (_loadEmojiAgain.contains(serverId));
    _loadingEmoji.remove(serverId);
  }

  /// Loads the emoji of a server again if they were needed before.
  void _missEmoji(String serverId) {
    if (_emoji.containsKey(serverId) || _loadingEmoji.contains(serverId)) {
      unawaited(_loadEmoji(serverId));
    }
  }

  /// Changes the emoji of the server on screen, and shows the change at once. Throws an
  /// [ApiException].
  Future<void> changeEmoji(
    Future<void> Function(Null9Api api, String serverId) change,
  ) async {
    final serverId = _serverId!;
    await change(api, serverId);
    if (!_isDisposed) await _loadEmoji(serverId);
  }

  void _openTimeline() {
    final open = channel;
    if (open == null || open.kind != ChannelKind.text) return;
    if (!_timelines.containsKey(open.id)) {
      timelineOf(open);
    } else if (timeline!.needsLoad) {
      unawaited(timeline!.load());
    }
  }

  void selectServer(String serverId) {
    _closeThread();
    _serverId = serverId;
    if (_details.containsKey(serverId)) {
      _tidy(serverId);
    } else {
      unawaited(_load(serverId));
    }
    notifyListeners();
  }

  /// Shows a channel of any server. False if the person can't see it, or its server has not
  /// loaded.
  bool goToChannel(String channelId) {
    final serverId = _serverOf(channelId);
    if (serverId == null) return false;
    if (serverId != _serverId) selectServer(serverId);
    selectChannel(channelId);
    return true;
  }

  /// Shows a channel, or has it shown once everything is loaded. Does nothing if it is gone.
  void openFirst(String serverId, String channelId) {
    if (!isLoaded) {
      _serverId = serverId;
      _channelIds[serverId] = channelId;
      return;
    }
    if (_channel(_details[serverId], channelId) == null) return;
    if (_serverId != serverId) selectServer(serverId);
    selectChannel(channelId);
  }

  /// Whether a thread stands beside a channel. Otherwise it stands in its place.
  bool hasRoomForThread = true;

  void selectChannel(String channelId) {
    // Whoever streams reads its chat beside anything else.
    if (!_isOwnStreamOpen || !hasRoomForThread) _closeThread();
    _channelIds[_serverId!] = channelId;
    _openTimeline();
    notifyListeners();
  }

  bool get _isOwnStreamOpen => switch (thread?.root) {
    final root? => root.isStream && streams.isOnThisDevice(root),
    null => false,
  };

  /// The stream whose chat [message] is in or starts. Null for any other message. Throws
  /// an [ApiException].
  Future<Message?> streamOf(Message message) async {
    // A notification has only a part of it, and it may have ended since.
    if (message.isStream) return _findRoot(message.id);
    final rootId = message.threadRootId;
    // Only streams have chats in voice channels.
    if (rootId == null ||
        loadedChannel(message.channelId)?.kind != ChannelKind.voice) {
      return null;
    }
    return _findRoot(rootId);
  }

  /// Opens the chat of [stream], on whichever server it is.
  void openStream(Message stream) {
    sawStream(stream);
    if (thread?.root?.id == stream.id) return;
    if (_serverOf(stream.channelId) case final serverId?
        when serverId != _serverId) {
      selectServer(serverId);
    }
    openThread(stream);
  }

  /// Keeps the chat of [stream] open for a window, whatever the app itself shows.
  Timeline openInWindow(Message stream) {
    _inWindows.add(stream.id);
    final open = chatInWindow(stream.id);
    if (open != null) return open;
    final chat = _closedThreads[stream.id] = _threadTimeline(stream);
    unawaited(chat.load());
    return chat;
  }

  /// Null when its channel is gone.
  Timeline? chatInWindow(String streamId) =>
      thread?.root?.id == streamId ? thread : _closedThreads[streamId];

  /// The window with the chat of this stream is gone.
  void leaveWindow(String streamId) {
    if (_isDisposed || !_inWindows.remove(streamId)) return;
    _forgetClosed();
  }

  /// Puts the chat of a stream away, unless this device streams it.
  void leaveStream(String streamId) {
    if (_isDisposed || thread?.root?.id != streamId || _isOwnStreamOpen) return;
    closeThread();
  }

  void openThread(Message root) {
    unawaited(_showThread(root).load());
    notifyListeners();
  }

  Timeline _showThread(Message root) {
    _closeThread();
    final kept = _closedThreads.remove(root.id);
    kept?.root = root;
    return thread = kept ?? _threadTimeline(root);
  }

  /// Brings [message] on screen, in its channel or thread. Throws an
  /// [ApiException] if that does not work out.
  Future<void> openAt(Message message) async {
    final rootId = message.threadRootId;
    final root = rootId == null ? null : await _findRoot(rootId);
    final serverId = _details.entries
        .where((entry) => _channel(entry.value, message.channelId) != null)
        .firstOrNull
        ?.key;
    if (_isDisposed) return;
    if (serverId == null) {
      throw const ApiException(
        ApiProblem.notFound,
        'The channel of that message is gone.',
      );
    }
    _closeThread();
    _serverId = serverId;
    if (!(root ?? message).isStream) {
      _channelIds[serverId] = message.channelId;
    } else if (root == null) {
      return openStream(message);
    }
    if (root == null) {
      final open = _timelines[message.channelId] ??= _channelTimeline(
        message.channelId,
      );
      notifyListeners();
      return open.loadAround(message);
    }
    _openTimeline();
    final open = _showThread(root);
    notifyListeners();
    return open.loadAround(message);
  }

  /// The stream with this id, over or not.
  Future<Message> streamWith(String id) => _findRoot(id);

  Future<Message> _findRoot(String id) async =>
      _knownMessage(id) ?? await api.message(id);

  Message? _knownMessage(String id) {
    return [
      for (final timeline in _open) ...[?timeline.root, ...timeline.messages],
      for (final threads in _threads.values)
        for (final thread in threads) thread.root,
      ?streams.find(id),
    ].where((message) => message.id == id).firstOrNull;
  }

  void closeThread() {
    _closeThread();
    notifyListeners();
  }

  void _closeThread() {
    if (thread case final closing?) _closedThreads[closing.root!.id] = closing;
    thread = null;
    _forgetClosed();
  }

  void _forgetClosed() {
    final done = [
      for (final MapEntry(:key, :value) in _closedThreads.entries)
        if (!_inWindows.contains(key) &&
            value.pending.isEmpty &&
            value.draft.trim().isEmpty &&
            value.voiceDraft.value == null)
          key,
    ];
    _disposeLater([for (final id in done) _closedThreads.remove(id)!]);
  }

  /// Forgets the messages of channels that are gone. They may come back with
  /// more than was here.
  void _dropChannels(Set<String> channelIds) {
    tasks.forget(channelIds);
    final closing = [
      for (final timeline in _open)
        if (channelIds.contains(timeline.channelId)) timeline,
    ];
    if (closing.contains(thread)) thread = null;
    _timelines.removeWhere((_, timeline) => closing.contains(timeline));
    _closedThreads.removeWhere((_, timeline) => closing.contains(timeline));
    _disposeLater(closing);
    counters.forget(channelIds);
    if (!_isDisposed) channelIds.forEach(_lostChannels.add);
  }

  /// Widgets may still listen until the next frame.
  void _disposeLater(List<Timeline> closing) => scheduleMicrotask(() {
    for (final timeline in closing) {
      timeline.dispose();
    }
  });

  void _onUpdate(LiveUpdate update) {
    switch (update) {
      case LiveReady(:final cursors):
        _missHealth();
        _notificationChanges.add(null);
        _settingsChanges.add(null);
        unawaited(loadWhisperChoices());
        _onReady(cursors);
        aiLine.reconnected();
        _talking.reconnected();
        _closedNews.reconnected();
        _connections.reconnected();
        reports.reconnected();
        _activity?.reconnected();
        _idleNews?.reconnected();
        _callConnections.add(null);
        _tableMisses.add(null);
        // A share needs its call to be known on the new connection first.
        _watchConnections.add(null);
        knocks.reconnected();
        videos.reconnected();
      case LiveSignInRests(:final at):
        _restsAt = at;
        _lookWhetherItRests();
        notifyListeners();
      case LiveHealth(:final warnings):
        _healthIsOver?.cancel();
        healthWarnings.value = warnings;
      case LiveCall(:final message):
        _callMessages.add(message);
      case LiveWatch(:final message):
        _watchMessages.add(message);
      case LiveDirect(:final message):
        _directNews.add(message);
      case LiveAiQuestions(:final channelId, :final questions):
        aiLine.hear(channelId, questions);
      case LiveNotificationsChanged():
        _notificationChanges.add(null);
      case LiveSettingsChanged():
        _settingsChanges.add(null);
      case LiveWhispersChanged():
        unawaited(loadWhisperChoices());
      case LiveFriendsChanged():
        _friends.changed();
      case LiveWelcomeSeen(:final serverId):
        welcomes.miss(serverId);
      case LiveEvent():
        _onEvent(update);
      case LiveResync(:final serverId, :final seq):
        _cursors[serverId] = seq;
        _members.remove(serverId);
        _missEmoji(serverId);
        _serverChanges.add(serverId);
        welcomes.miss(serverId);
        streams.miss(serverId);
        events.miss(serverId);
        shelves.miss(serverId);
        predictions.reload();
        if (serverId == _callServerId) unawaited(rounds.load());
        gameNews.miss(serverId);
        channelPeople.changed();
        if (serverId == _callServerId) _tableMisses.add(null);
        tasks.missed();
        incidents.missed();
        _messageChanges.add(null);
        tournaments.changed(serverId);
        decisions.lists.allChanged();
        final channels = _details[serverId]?.channels ?? const [];
        counters.miss([for (final channel in channels) channel.id]);
        for (final channel in channels) {
          unawaited(_timelines[channel.id]?.load());
        }
        if (serverId == _serverId) unawaited(thread?.load());
        for (final open in [?thread, ..._closedThreads.values]) {
          if (channels.any((channel) => channel.id == open.channelId)) {
            if (open != thread && _inWindows.contains(open.root!.id)) {
              unawaited(open.load());
            }
            unawaited(_reloadRoot(open));
          }
        }
        unawaited(_load(serverId));
      case LivePresence(
        :final serverId,
        :final online,
        :final calls,
        :final streams,
        :final boards,
        :final activities,
        :final idle,
        :final splits,
        :final shownTeams,
        :final guests,
        :final lines,
        :final timers,
      ):
        if (!_cursors.containsKey(serverId)) return;
        final wasOnline = _online[serverId];
        _online[serverId] = online;
        final old = _calls[serverId];
        _calls[serverId] = calls;
        final before = _liveStreams[serverId];
        _liveStreams[serverId] = streams;
        final wereOpen = _boards[serverId];
        _boards[serverId] = boards;
        final played = _activities[serverId];
        _activities[serverId] = activities;
        final wasIdle = _idle[serverId];
        _idle[serverId] = idle;
        final hasTeamNews = teams.hear(serverId, splits, shownTeams);
        final hadGuests = _guests[serverId] ?? const {};
        _guests[serverId] = guests;
        for (final here in guests.values) {
          _wereGuests.addAll(here.keys);
        }
        final areGuestsSame = _areEqual(hadGuests, guests);
        if (!areGuestsSame) _nameChanges.add(null);
        final wrote = _lines[serverId];
        _lines[serverId] = lines;
        final timed = _timers[serverId];
        _timers[serverId] = timers;
        final isSame =
            !hasTeamNews &&
            old != null &&
            areGuestsSame &&
            setEquals(wasIdle, idle) &&
            mapEquals(wereOpen, boards) &&
            mapEquals(wrote, lines) &&
            mapEquals(played, activities) &&
            mapEquals(timed, timers) &&
            setEquals(wasOnline, online) &&
            before != null &&
            _areEqual(old, calls) &&
            _areEqual(before, streams);
        if (isSame) return;
        _presences.add(null);
        notifyListeners();
      case LiveTalking(:final serverId, :final channels):
        if (_cursors.containsKey(serverId)) _talking.hear(serverId, channels);
      case LiveConnections(:final serverId, :final channels):
        if (_cursors.containsKey(serverId)) {
          _connections.hear(serverId, channels);
        }
      case LiveCounters(:final serverId, :final channelId, counters: final all):
        if (_cursors.containsKey(serverId)) counters.apply(channelId, all);
      case LiveTyping():
        typing.onNews(update);
      case LiveTable():
        _tableNews.add(update);
      case LiveStreamReactions():
        streamReactions.onNews(update);
      case LiveVideoNews():
        videos.onNews(update);
      case LivePrediction(:final channelId, :final prediction):
        if (prediction != null && hasPredictions(channelId)) {
          predictions.onNews(channelId, prediction);
        }
      case LivePoke(:final serverId, :final userId):
        final isBlocked = _whisperChoices?.blocked.contains(userId) ?? false;
        if (_cursors.containsKey(serverId) && !isBlocked) _pokes.add(update);
      case LiveBadgesChanged(:final serverId):
        if (_cursors.containsKey(serverId)) _badgeChanges.add(serverId);
      case LiveShelfChanged(:final serverId):
        if (_cursors.containsKey(serverId)) shelves.miss(serverId);
      case LiveReportsChanged(:final serverId, :final isNew) when triesNext:
        reports.changed(serverId);
        if (isNew) _reportUpdates.add(update);
      case LiveReportHandled() when triesNext:
        _reportUpdates.add(update);
      case LiveReportsChanged() || LiveReportHandled():
        // Someone who doesn't see the next release has no screens for them.
        break;
      case LiveStreamStarted():
        if (triesLater) unawaited(_onStreamStarted(update));
      case LiveMatchReady(:final channelId, :final tournamentId, :final number):
        unawaited(_onMatchReady(channelId, tournamentId, number));
      case LiveEventNotice(:final notice):
        if (triesLater && _cursors.containsKey(notice.serverId)) {
          _eventNotices.add(notice);
        }
      case LiveVoteNotice(:final notice):
        if (showsGameVotes && _cursors.containsKey(notice.serverId)) {
          _voteNotices.add(notice);
        }
      case LiveEventReminderChanged(:final eventId):
        events.reminderChanged(eventId);
      case LiveHandLowered(:final channelId, :final by):
        signs.wasLowered(channelId, by: by);
      case LiveTaskGiven():
        if (triesLater && _cursors.containsKey(update.serverId)) {
          _taskNews.add(update);
        }
      case LiveTaskSeen(:final taskId):
        tasks.wasSeen(taskId);
        _taskNews.add(update);
      case LiveRoundChanged(:final channelId, :final round):
        rounds.hear(channelId, round);
      case LiveIncidentOpened():
        // The channel comes with an event of its own, and `IncidentNews` waits for that.
        break;
      case LiveIncidentSeen(:final incidentId):
        _wasSeen(incidentId);
      case LiveKnock(:final channelId, :final knock):
        knocks.onKnock(channelId, knock);
      case LiveKnockEnded(:final channelId, :final userId, :final by):
        knocks.onEnded(channelId, userId, by: by);
      case LiveLetIn(:final channelId, :final by, :final secondsLeft):
        knocks.onLetIn(channelId, by: by, secondsLeft: secondsLeft);
      case LiveCallModeration():
        unawaited(_onModerated(update));
      case LiveJoined(:final serverId, :final seq):
        unawaited(_join(serverId, seq));
      case LiveRemoved(:final serverId):
        _forget(serverId);
      case LiveThreadRead(:final rootId, :final seq):
        _reads.add(ReadMark(rootId, seq));
        final serverId = _serverOfThread(rootId);
        if (serverId != null) _loadSoon(serverId);
      case LiveThreadFollowed(:final rootId, :final isFollowing):
        final serverId = _serverOfThread(rootId);
        if (isFollowing && serverId == null) {
          // Which server it is in was not said.
          _details.keys.forEach(_loadSoon);
        } else if (!isFollowing && serverId != null) {
          _loadSoon(serverId);
        }
      case LiveChannelRead(:final channelId, :final seq):
        _reads.add(ReadMark(channelId, seq));
        for (final server in _details.values) {
          final read = _channel(server, channelId);
          if (read != null && read.readSeq != seq) unawaited(_load(server.id));
        }
    }
  }

  Future<void> _onMatchReady(String channelId, String id, int number) async {
    final news = await _newsOfMatch(channelId, id, number);
    if (news != null && !_isDisposed) _readyMatches.add(news);
  }

  /// The same match as it is now. Null if it is over, or out of this person's sight.
  Future<ReadyMatch?> stillReady(ReadyMatch match) =>
      _newsOfMatch(match.channelId, match.id, match.number, again: true);

  Future<ReadyMatch?> _newsOfMatch(
    String channelId,
    String id,
    int number, {
    bool again = false,
  }) async {
    final serverId = _serverOf(channelId);
    if (serverId == null || !triesLater) return null;
    return tournaments.newsOf(
      serverId,
      id,
      number,
      (of) => TournamentWords(
        of,
        ownId: account.id,
        nameOf: (userId) => nameOf(userId, serverId: serverId),
      ),
      again: again,
    );
  }

  String? _serverOfThread(String rootId) => _threads.entries
      .where((entry) => entry.value.any((thread) => thread.root.id == rootId))
      .firstOrNull
      ?.key;

  final Map<String, Timer> _loadingSoon = {};

  /// Loads a server once things have settled, such as a run of replies.
  void _loadSoon(String serverId) =>
      _loadingSoon[serverId] ??= Timer(const Duration(seconds: 1), () {
        _loadingSoon.remove(serverId);
        if (_cursors.containsKey(serverId)) unawaited(_load(serverId));
      });

  Future<void> follow(Message root, {required bool isFollowing}) async {
    await api.follow(root.id, isFollowing: isFollowing);
    final serverId = _serverOfThread(root.id);
    if (serverId != null) await _load(serverId);
  }

  /// Loads the server on screen again, after a change that this app made. Live
  /// updates do the same, but may be a moment behind or offline.
  Future<void> reload() async {
    final serverId = _serverId;
    if (serverId == null) return;
    await (_load(serverId), _loadMembers(serverId)).wait;
  }

  Future<void> createChannel(
    String name,
    ChannelKind kind, {
    String? groupId,
    List<PermissionOverride> overrides = const [],
    VoiceSound? sound,
    bool addsToGroup = false,
  }) async {
    final serverId = _serverId!;
    final id = await api.createChannel(
      serverId,
      name: name,
      kind: kind,
      groupId: groupId,
      overrides: overrides,
      sound: sound,
      addsToGroup: addsToGroup,
    );
    await _load(serverId);
    if (_isDisposed || _serverId != serverId) return;
    if (_channel(server, id) != null) selectChannel(id);
  }

  /// Makes a voice channel that goes away by itself, and leaves the person where they are.
  /// Null if they went to another server meanwhile.
  Future<Channel?> makeTemporaryChannel(
    String name, {
    required String groupId,
    int? maxPeople,
  }) async {
    final serverId = _serverId!;
    final id = await api.makeTemporaryChannel(
      serverId,
      groupId: groupId,
      name: name,
      maxPeople: maxPeople,
    );
    await _load(serverId);
    if (_isDisposed || _serverId != serverId) return null;
    return _channel(server, id);
  }

  static bool _areEqual<T>(
    Map<String, Map<String, T>> a,
    Map<String, Map<String, T>> b,
  ) =>
      a.length == b.length &&
      b.entries.every((one) => mapEquals(a[one.key], one.value));

  void _announce(String serverId, Message message) {
    // Nobody is told that someone streams. It stands in the list. The server tells nobody
    // of people's days either.
    if (message.isStream || message.kind == MessageKind.celebration) return;
    // Nor of what the server says, or that the AI answered someone else.
    final asker = message.aiAnswer?.askedBy;
    if (!message.kind.isPost && asker != account.id) return;
    final server = _details[serverId];
    final channel = _channel(server, message.channelId);
    if (channel == null || message.authorId == account.id) return;
    final rootId = message.threadRootId;
    _arrivals.add(
      ArrivedMessage(
        serverId: serverId,
        serverName: server!.name,
        channel: channel,
        message: message,
        isMention: message.mentions(account.id),
        isFollowedThread:
            rootId != null &&
            (asker == account.id ||
                _serverOfThread(rootId) == serverId ||
                // The first reply makes the thread a followed one.
                _knownMessage(rootId)?.authorId == account.id),
      ),
    );
  }

  /// The server only tells whoever wants to hear of it and can see the channel.
  Future<void> _onStreamStarted(LiveStreamStarted news) async {
    if (await liveStream(news.serverId, news.messageId) case final stream?) {
      _liveStarts.add(stream);
    }
  }

  /// A stream that the person could watch now. Null if it is over, or no news to them.
  Future<ArrivedMessage?> liveStream(String serverId, String id) async {
    final Message stream;
    try {
      stream = await _findRoot(id);
    } on ApiException {
      // It may be over already.
      return null;
    }
    final server = _details[serverId];
    final channel = _channel(server, stream.channelId);
    final isWatched = calls.watching.state.value.watched.any(
      (one) => one.streamId == stream.id && one.phase != WatchPhase.ended,
    );
    if (_isDisposed ||
        channel == null ||
        !stream.isStream ||
        stream.streamEndedAt != null ||
        isWatched ||
        (_whisperChoices?.blocked.contains(stream.authorId) ?? false)) {
      return null;
    }
    return ArrivedMessage(
      serverId: serverId,
      serverName: server!.name,
      channel: channel,
      message: stream,
      isMention: false,
      isFollowedThread: false,
    );
  }

  /// The person knows of [stream] now, so that no device has to say it any more.
  void sawStream(Message stream) {
    final channel = loadedChannel(stream.channelId);
    if (!triesLater || channel == null || channel.readSeq >= stream.seq) return;
    _reads.add(ReadMark(channel.id, stream.seq));
    _ignoreProblems(api.markRead(channel.id, stream.seq));
  }

  bool _wasReady = false;

  /// By server, then channel, then person.
  final Map<String, Map<String, Map<String, Caller>>> _calls = {};

  /// By server, then channel, then stream.
  final Map<String, Map<String, Map<String, LiveStream>>> _liveStreams = {};

  /// The open whiteboards, by server, then channel.
  final Map<String, Map<String, OpenBoard>> _boards = {};

  /// Null without an open whiteboard in this channel.
  OpenBoard? boardOf(String channelId) =>
      _boards[_serverOf(channelId)]?[channelId];

  /// Whether the server of this channel has said what is open, since the connection is there.
  /// Until then, no answer of [boardOf] means anything.
  bool knowsBoardsOf(String channelId) =>
      _boards.containsKey(_serverOf(channelId));

  final Map<String, Set<String>> _online = {};

  /// By server, then person.
  final Map<String, Map<String, GameActivity>> _activities = {};

  /// By server, those who use none of their devices.
  final Map<String, Set<String>> _idle = {};

  bool isOnline(String userId) => _online[_serverId]?.contains(userId) ?? false;

  /// What someone on the server on screen plays, if they want others to know.
  GameActivity? activityOf(String userId) => _activities[_serverId]?[userId];

  /// The Seerr of the server on screen, once the person sees what comes with 0.5.0.
  String? get seerrAddress => triesNext ? server?.seerrAddress : null;

  /// Whether the person sees and sets statuses. The server may be too old for them.
  bool get showsStatuses => triesNext && account.hasStatuses;

  /// Whether the person can compare games with others. The server may be too old for that.
  bool get comparesGames => triesNext && account.sharesGames != null;

  /// Whether the person gets to their own games. Whoever shares them can always stop.
  bool get hasMyGames => comparesGames || (account.sharesGames ?? false);

  /// What someone says about themselves, as others see it, on the server on screen or on
  /// [serverId].
  PersonStatus statusOf(String userId, {String? serverId}) =>
      _statusOn(serverId ?? _serverId, userId);

  PersonStatus _statusOn(String? serverId, String userId) {
    if (!triesNext) return const PersonStatus();
    final status = userId == account.id
        ? account.status
        : _members[serverId]?[userId]?.status ?? const PersonStatus();
    // Whoever is offline is neither away nor silent.
    if (!(_online[serverId]?.contains(userId) ?? false)) {
      return status.having(Availability.online);
    }
    return status.availability == Availability.online &&
            (_idle[serverId]?.contains(userId) ?? false)
        ? status.having(Availability.away)
        : status;
  }

  /// A server where [userId] is online, or else one that both are on.
  String? _serverWith(String userId) =>
      _online.entries
          .where((one) => one.value.contains(userId))
          .firstOrNull
          ?.key ??
      _members.entries
          .where((one) => one.value.containsKey(userId))
          .firstOrNull
          ?.key;

  /// The same as [isOnline], [statusOf] and [activityOf], on any server that both are on.
  bool isOnlineAnywhere(String userId) =>
      _online.values.any((people) => people.contains(userId));
  PersonStatus statusAnywhere(String userId) =>
      _statusOn(_serverWith(userId), userId);
  GameActivity? activityAnywhere(String userId) =>
      _activities[_serverWith(userId)]?[userId];

  /// Changes only how the person wants to be found. See [setStatus].
  Future<void> setAvailability(Availability availability) {
    final now = account.status;
    // The server refuses words that are over, and may not have said yet that they are.
    final areOver = now.endsAt?.isBefore(DateTime.now()) ?? false;
    return setStatus(
      areOver
          ? PersonStatus(availability: availability)
          : now.having(availability),
    );
  }

  int _statusTurn = 0;

  /// Changes the person's own status. It counts at once, and the old one comes back with an
  /// [ApiException] if that did not work out.
  Future<void> setStatus(PersonStatus status) async {
    final turn = ++_statusTurn;
    final before = account.status;
    _setAccount(account.withStatus(status));
    try {
      final changed = await api.setStatus(status);
      // The person may have chosen another one meanwhile.
      if (turn == _statusTurn) _setAccount(changed);
    } on ApiException {
      if (turn == _statusTurn) _setAccount(account.withStatus(before));
      rethrow;
    }
  }

  /// How many members of the server on screen are online. Null until the server
  /// said so.
  int? get onlineCount => _online[_serverId]
      ?.where((id) => _members[_serverId]?.containsKey(id) ?? false)
      .length;

  /// Who is in the call in a channel of the server on screen, or of [serverId].
  Map<String, Caller> callers(String channelId, {String? serverId}) =>
      _calls[serverId ?? _serverId]?[channelId] ?? const {};

  /// The same for a channel of any server.
  Map<String, Caller> callersAnywhere(String channelId) =>
      _calls[_serverOf(channelId)]?[channelId] ?? const {};

  final Map<String, Map<String, CallLine>> _lines = {};

  /// What someone in the call of a channel says is going on there. Null without.
  CallLine? lineOf(Channel channel) =>
      !triesLater ? null : _lines[_serverOf(channel.id)]?[channel.id];

  /// Whether this person may write that now.
  bool mayWriteLine(Channel channel) =>
      triesLater &&
      _callHasLine &&
      callChannel?.id == channel.id &&
      calls.state.value.phase == CallPhase.inCall &&
      channel.may('speak') &&
      !channel.isMutedHere;

  Future<void> writeLine(Channel channel, String text) async {
    await api.setCallLine(channel.id, text);
    _showLine(channel, text.isEmpty ? null : (text: text, userId: account.id));
  }

  /// Takes away what someone wrote, also from outside the call.
  Future<void> removeLine(Channel channel) async {
    await api.removeCallLine(channel.id);
    _showLine(channel, null);
  }

  /// The server says it to everyone within about a second. Until then, this stands here.
  void _showLine(Channel channel, CallLine? line) {
    final serverId = _serverOf(channel.id);
    if (serverId == null) return;
    _lines[serverId] = {..._lines[serverId] ?? const {}}..remove(channel.id);
    if (line != null) _lines[serverId]![channel.id] = line;
    notifyListeners();
  }

  /// The user ids in every call on a server, by channel.
  Map<String, Iterable<String>> peopleInCalls(String serverId) => {
    for (final MapEntry(:key, :value) in (_calls[serverId] ?? const {}).entries)
      key: value.keys,
  };

  /// Whether the server said who is in the calls on [serverId] since it was last connected.
  bool knowsCallsOn(String serverId) =>
      _hasFreshCalls && _calls.containsKey(serverId);

  /// Whether what the server said about calls is from this connection.
  var _hasFreshCalls = false;

  /// Whether the server has said who is in which call now, on all servers.
  bool get knowsCalls =>
      _hasFreshCalls &&
      servers.every((server) => _calls.containsKey(server.id));

  /// Whether the server says that this person is in a call, on any device.
  bool get isInSomeCall => _calls.values.any(
    (channels) => channels.values.any((call) => call.containsKey(account.id)),
  );

  /// Who the server says is in the call that this device is in.
  Map<String, Caller> get callersInCall =>
      _calls[_callServerId]?[_callChannelId] ?? const {};

  /// Who is in the call in a channel of the server on screen, or in the call that this device
  /// is in, on whichever server that is.
  Map<String, Caller> callersIn(String channelId) =>
      channelId == _callChannelId ? callersInCall : callers(channelId);

  /// The name of someone on the server that has the channel, or on the one on screen if no
  /// loaded one has it.
  String nameIn(String channelId, String userId) =>
      nameOf(userId, serverId: _serverOf(channelId));

  /// Whether the server of the call that this device is in knows this kind of round.
  bool callHasRound(String kind) =>
      _callChannelId != null && _callRounds.contains(kind);
  Set<String> _callRounds = const {};

  /// By server, and then by channel.
  final Map<String, Map<String, CallTimer>> _timers = {};

  /// The timer of the call that this device is in, as the server described it last.
  CallTimer? get timerInCall => _timers[_callServerId]?[_callChannelId];

  /// Whether the server can run a timer in the call that this device is in.
  bool get callHasTimer => _callChannelId != null && _callHasTimer;
  bool _callHasTimer = false;

  /// Changes with [isTalkingIn], which is far more often than the rest of this.
  Listenable get talking => Listenable.merge([_talking, calls.state]);

  /// Whether someone can be heard in the call in [channelId], on the server on screen. In
  /// this person's own call only the app's own measurement counts.
  bool isTalkingIn(String channelId, String userId) {
    if (_isIn(channelId)) {
      return calls.state.value.people.any(
        (person) =>
            person.userId == userId && person.isTalking && !person.isMuted,
      );
    }
    final serverId = _serverId;
    return serverId != null && _talking.isTalking(serverId, channelId, userId);
  }

  /// Whether this device is in the call in [channelId], and so knows about it by itself.
  bool _isIn(String channelId) =>
      channelId == _callChannelId &&
      switch (calls.state.value.phase) {
        CallPhase.inCall || CallPhase.reconnecting => true,
        CallPhase.idle || CallPhase.joining => false,
      };

  /// What someone closed for themselves in the call in [channelId], as for [callersIn]. In
  /// this person's own call the app sees by itself who is muted, and has the
  /// server's word only for who is deafened. Changes with [talking] and with the rest.
  Closed closedIn(String channelId, String userId) {
    final caller = callersIn(channelId)[userId];
    var isMuted = caller?.isSelfMuted ?? false;
    var isDeafened = caller?.isDeafened ?? false;
    if (_isIn(channelId)) {
      final state = calls.state.value;
      final theirs = state.people.where(
        (person) => person.userId == userId && person.isConnected,
      );
      isMuted =
          theirs.isNotEmpty &&
          theirs.every(
            (person) => person.isMuted || person.isMe && !state.maySpeak,
          );
      if (userId == account.id) isDeafened = state.isDeafened;
    }
    if (!isMuted) return Closed.nothing;
    return isDeafened ? Closed.everything : Closed.microphone;
  }

  /// Changes with [connectionOf].
  Listenable get connections => _connections;

  /// Whether this person sees how the connections of others do, on the server on screen.
  bool get seesConnections =>
      server?.permissions.contains('administrator') ?? false;

  /// How the connection of someone in the call in [channelId] does, on the server on screen.
  /// It is the word of their own app. Null if it says nothing, or this person may not know.
  CallDetails? connectionOf(String channelId, String userId) {
    final serverId = _serverId;
    if (serverId == null || !seesConnections) return null;
    return _connections.of(serverId, channelId, userId);
  }

  /// Lets the owner and administrators see how this device's connection to its call does.
  void _sayHowConnectionDoes() {
    final details = calls.connection.value;
    final channelId = _callChannelId;
    if (details == null || channelId == null || !_isIn(channelId)) return;
    _connections.measured(channelId, details);
  }

  /// Lets others see what this person closed in their call.
  void _sayWhatIsClosed() {
    final state = calls.state.value;
    final channelId = _callChannelId;
    if (channelId == null || !_isIn(channelId)) {
      _closedNews.show(null, Closed.nothing);
      return;
    }
    _closedNews.show(
      channelId,
      state.isDeafened
          ? Closed.everything
          : state.isMuted || !state.maySpeak
          ? Closed.microphone
          : Closed.nothing,
    );
  }

  /// Lets the people outside this person's call see when they talk in it.
  void _sayWhetherTalking() {
    final state = calls.state.value;
    final isHeard =
        state.phase == CallPhase.inCall &&
        state.people.any(
          (person) => person.isMe && person.isTalking && !person.isMuted,
        );
    _talking.talkIn(isHeard ? _callChannelId : null);
  }

  void _onReady(Map<String, int> cursors) {
    // The server says it again if there is still a call.
    _calls.clear();
    _hasFreshCalls = !_isPaused;
    _liveStreams.clear();
    _boards.clear();
    _lines.clear();
    _online.clear();
    _activities.clear();
    _idle.clear();
    _guests.clear();
    for (final MapEntry(key: serverId, value: seq) in cursors.entries) {
      // It may have been joined on another device in the meantime.
      if (!_cursors.containsKey(serverId)) unawaited(_join(serverId, seq));
      _cursors[serverId] = max(_cursors[serverId]!, seq);
    }
    // The connection is also lost while the server is updated. It may know more now, so
    // everything is asked for again that shows what a server can do.
    if (_wasReady) {
      _reconnections.add(null);
      predictions.reconnected();
      unawaited(loadAccount());
      _friends.changed();
      _members.keys.forEach(_loadMembers);
    }
    // Reads on other devices are not repeated after a lost connection.
    for (final server in servers) {
      if (_wasReady) {
        streams.miss(server.id);
        events.miss(server.id);
        shelves.miss(server.id);
        gameNews.miss(server.id);
        _missEmoji(server.id);
        counters.miss([
          for (final channel in _details[server.id]?.channels ?? const [])
            channel.id,
        ]);
        welcomes.miss(server.id);
      }
      if (_wasReady || !_details.containsKey(server.id)) {
        unawaited(_load(server.id));
      }
    }
    _wasReady = true;
    for (final timeline in _open) {
      // A closed thread loads when it is opened again.
      final isClosed =
          _closedThreads.containsValue(timeline) &&
          !_inWindows.contains(timeline.root!.id);
      if (timeline.needsLoad && !isClosed) unawaited(timeline.load());
      unawaited(timeline.sendWaiting());
    }
  }

  void _onEvent(LiveEvent event) {
    final serverId = event.serverId;
    final isNew = event.seq > (_cursors[serverId] ?? 0);
    if (isNew) _cursors[serverId] = event.seq;
    switch (event.kind) {
      case 'message_created' || 'message_updated':
        final message = event.message;
        if (message == null) return;
        _onMessage(message);
        if (event.kind == 'message_created') typing.onMessage(message);
        streams.apply(
          serverId,
          message,
          isNew: event.kind == 'message_created' && isNew,
        );
        if (message.isDeleted) _deletions.add(message.id);
        if (message.isInTimeline || message.isDeleted) {
          if (loadedChannel(message.channelId)?.incident case final incident?) {
            incidents.changed(incident.id);
          }
        }
        _messageChanges.add(message);
        decisions.onMessage(message);
        if (message.threadRootId != null) _loadSoon(serverId);
        if (event.kind == 'message_created' && isNew) {
          _sinceLoad[serverId]?.add(message);
          // Perhaps from another device. Starting a stream is free.
          if (message.authorId == account.id && !message.isStream) {
            slowWaitIn(message.channelId).start(seq: message.seq);
          }
          // Before it counts as unread, so that nothing is drawn for that.
          _shownFor(message).forEach(markRead);
          _count(serverId, message);
          if (!message.isDeleted) _announce(serverId, message);
        }
      case 'planned_events_changed':
        unawaited(events.load(serverId));
      case 'member_updated':
        unawaited(_loadMembers(serverId));
        if (event.userId case final userId?) {
          _profileChanges.add(userId);
          if (userId == account.id) unawaited(loadAccount());
        }
      case 'member_joined' || 'member_left':
        unawaited(_loadMembers(serverId));
        channelPeople.changed();
        // Whoever left comes to no event any more, and is in no tournament.
        if (event.kind == 'member_left') {
          unawaited(events.load(serverId));
          tournaments.changed(serverId);
          // Nobody has the tasks of someone who left, and they lead nothing.
          tasks.missed();
          incidents.missed();
        }
      case 'tournament_changed':
        tournaments.changed(serverId, event.tournamentId);
      case 'decisions_changed':
        if (event.channelId case final channelId?) {
          decisions.lists.changed(channelId);
        }
      case 'task_changed':
        if ((event.channelId, event.taskId) case (final at?, final id?)) {
          tasks.changed(at, id);
        }
      case 'incident_changed':
        if (event.incidentId case final id?) incidents.changed(id);
      case 'emoji_changed':
        _missEmoji(serverId);
      case 'welcome_changed':
        welcomes.miss(serverId);
      case _:
        if (event.kind == 'access_changed') {
          unawaited(_loadMembers(serverId));
          channelPeople.changed();
          shelves.miss(serverId);
        }
        if (event.kind == 'server_updated') _serverChanges.add(serverId);
        streams.miss(serverId);
        // Other channels may be there now.
        tournaments.changed(serverId);
        decisions.lists.allChanged();
        events.miss(serverId);
        gameNews.miss(serverId);
        if (isNew) unawaited(_load(serverId));
    }
  }

  void _onMessage(Message message) {
    final timeline = _timelines[message.channelId];
    timeline?.apply(message);
    for (final thread in [?thread, ..._closedThreads.values]) {
      thread.apply(message);
    }
    if (message.threadRootId == null) return;
    if (message.isDeleted) {
      unawaited(_refreshRoot(message));
    } else if (!message.isEdited) {
      timeline?.noteReply(message);
      thread?.noteReply(message);
    }
  }

  /// Pins [message] to its channel, or takes that back. Throws an [ApiException].
  Future<void> pin(Message message, {required bool pinned}) async {
    final changed = await api.pin(message.id, pinned: pinned);
    if (_isDisposed) return;
    _onMessage(changed);
    _messageChanges.add(changed);
  }

  /// Whether the person sees a question about when people are free as one.
  bool get showsFreeTimes => triesLater;

  /// Whether the person can ask that on this server.
  bool get hasFreeTimes => showsFreeTimes && (server?.hasFreeTimes ?? false);

  /// Marks [message] as decided, or changes what was said about it. Throws an
  /// [ApiException].
  Future<void> decide(
    Message message, {
    required String line,
    String? replaces,
  }) async {
    final made = await api.decide(message.id, line: line, replaces: replaces);
    if (_isDisposed) return;
    decisions.lists.changed(message.channelId);
    if (made.message case final changed?) _onMessage(changed);
  }

  /// Takes a decision off the list. Its message stays. Throws an [ApiException].
  Future<void> removeDecision(String channelId, String id) async {
    await api.removeDecision(id);
    if (!_isDisposed) decisions.lists.changed(channelId);
  }

  /// The game shelves of the servers.
  late final Shelves shelves = Shelves(
    api.shelf,
    areShownOn: (serverId) =>
        triesLater && (_details[serverId]?.hasShelf ?? false),
  );

  /// What the page with the games of the server on screen is called. With one part only, it
  /// has the name of that. Null if there is none.
  String? get gamesPage {
    final parts = [
      if (shelves.isThereOn(_serverId)) GamesTab.shelf,
      if (hasGameServers) GamesTab.servers,
      if (comparesGames) GamesTab.inCommon,
    ];
    return switch (parts) {
      [] => null,
      [final one] => one.title,
      _ => 'Games',
    };
  }

  /// The tabs of that page. A place can be open of a shelf where nothing is left to see. It
  /// then says so.
  List<GamesTab> get gamesTabs => [
    if (shelves.isThereOn(_serverId) || shelves.openOn(_serverId) != null)
      GamesTab.shelf,
    if (hasGameServers) GamesTab.servers,
    if (comparesGames) GamesTab.inCommon,
  ];

  /// The tab that shows: the one that was opened last, if the server has it.
  GamesTab get gamesTab => switch (gamesTabs) {
    final tabs when tabs.contains(shelves.tab) => shelves.tab,
    [final first, ...] => first,
    _ => GamesTab.shelf,
  };

  void _onShelves() {
    for (final serverId in _details.keys) {
      switch (shelves.of(serverId)?.canEdit) {
        case true:
          _shelfEditors.add(serverId);
        case false:
          unawaited(_dropSectionTexts(serverId));
        case null:
      }
    }
    notifyListeners();
  }

  /// The servers whose shelf this person could edit the last time.
  final _shelfEditors = <String>{};
  final _droppingTexts = <String>{};

  /// Forgets what was begun for a shelf that this person may not edit any more. During a timeout
  /// they only can't for now, so it waits for them.
  Future<void> _dropSectionTexts(String serverId) async {
    if (!_droppingTexts.add(serverId)) return;
    try {
      if (_shelfEditors.contains(serverId)) {
        // The details from before don't say why they can't.
        final before = _details[serverId];
        await _load(serverId);
        // It loads again by itself, and this is asked again then.
        if (identical(before, _details[serverId])) return;
      }
      if (_isDisposed ||
          _details[serverId]?.timedOutUntil != null ||
          shelves.of(serverId)?.canEdit != false) {
        return;
      }
      _shelfEditors.remove(serverId);
      sectionWorks.drop(serverId);
      await sectionDrafts.drop(serverId);
    } finally {
      _droppingTexts.remove(serverId);
    }
  }

  /// The texts for a shelf that this person began on this device.
  final SectionDrafts sectionDrafts;

  /// The sections that they write now.
  final sectionWorks = SectionWorks();

  /// The tasks of the channels on screen.
  late final ChannelTasks tasks = ChannelTasks(api.tasks);

  /// Whether the person sees the tasks of [channel].
  bool hasTasks(Channel channel) =>
      triesLater &&
      channel.kind == ChannelKind.text &&
      (_details[_serverOf(channel.id)]?.hasTasks ?? false);

  /// Whether the person sees the counters of a channel.
  bool hasCountersIn(String channelId) =>
      triesLater &&
      !isGuest &&
      (_details[_serverOf(channelId)]?.hasCounters ?? false);

  /// The stream that this person runs in a voice channel, on any of their devices.
  Message? ownStreamIn(String channelId) => streams
      .of(_serverOf(channelId))
      ?.running
      .where((one) => one.channelId == channelId && one.authorId == account.id)
      .firstOrNull;

  Future<void> showCounterOn(
    Message stream,
    Counter counter,
    CounterCorner corner,
  ) async => _takeIn(await api.showCounter(stream.id, counter.id, corner));

  Future<void> hideCounterOn(Message stream) async =>
      _takeIn(await api.hideCounter(stream.id));

  void _takeIn(Message stream) {
    final serverId = _serverOf(stream.channelId);
    if (serverId != null) streams.apply(serverId, stream, isNew: false);
  }

  /// The timelines of what broke.
  late final Incidents incidents = Incidents(api.incidents);

  /// Whether the person sees what broke on a server, and not only its channels.
  bool showsIncidentsOn(String? serverId) =>
      triesLater && (_details[serverId]?.hasIncidents ?? false);

  /// Whether this person can open channels for something that broke, on this server.
  bool get mayOpenIncidents =>
      showsIncidentsOn(_serverId) &&
      (server?.permissions.contains('open_incidents') ?? false);

  /// Whether this person can end [incident] of the server on screen, and open it again.
  bool mayEnd(Incident incident) =>
      incident.inCharge == account.id || mayOpenIncidents;

  /// What broke, if [channel] is the text channel for it.
  Incident? incidentOf(Channel channel) =>
      showsIncidentsOn(_serverOf(channel.id)) ? channel.incident : null;

  /// What is broken now on this server, with the channels for it.
  List<BrokenNow> get brokenNow =>
      showsIncidentsOn(_serverId) ? brokenOn(server!) : const [];

  /// Opens both channels for something that broke, and shows them. The same [nonce] again
  /// opens nothing twice. Throws an [ApiException].
  Future<void> openIncident(
    String serverId, {
    required String line,
    required String roleId,
    required String inCharge,
    required String nonce,
  }) async {
    final made = await api.incidents.open(
      serverId,
      line: line,
      roleId: roleId,
      inCharge: inCharge,
      nonce: nonce,
    );
    await _load(serverId);
    if (!_isDisposed && _serverId == serverId) goToChannel(made.channelId);
  }

  /// Says that something works again, which closes its text channel. [writeUpId] is the
  /// message that tells how it went. Null if that worked, or the name of someone else who
  /// was faster. Throws an [ApiException].
  Future<String?> endIncident(String id, {String? writeUpId}) async {
    String? other;
    try {
      await api.incidents.end(id, writeUpId: writeUpId);
    } on ApiException catch (error) {
      if (error.problem != ApiProblem.conflict) rethrow;
      // It may have worked the first time, and only the answer got lost.
      final timeline = await api.incidents.show(id);
      if (!timeline.incident.isOver) rethrow;
      other = endedByOther(timeline);
    }
    await _reloadIncident(id);
    return other;
  }

  /// The name of whoever said that it works again. Null while it is broken, or if this person
  /// did.
  String? endedByOther(IncidentTimeline timeline) {
    if (!timeline.incident.isOver) return null;
    final end = timeline.entries
        .where((entry) => entry.kind == EntryKind.ended)
        .lastOrNull;
    return end?.addedBy == account.id ? null : end?.addedByName ?? 'Someone';
  }

  /// Throws an [ApiException].
  Future<void> openAgain(String id) async {
    await api.incidents.openAgain(id);
    await _reloadIncident(id);
  }

  Future<void> _reloadIncident(String id) async {
    if (_isDisposed) return;
    incidents.changed(id);
    if (_serverOfIncident(id) case (final serverId, _)) await _load(serverId);
  }

  (String, Channel)? _serverOfIncident(String id) => [
    for (final MapEntry(key: serverId, value: server) in _details.entries)
      for (final channel in server.channels)
        if (channel.incident?.id == id) (serverId, channel),
  ].firstOrNull;

  /// The text channel for something that broke, on any server. Null if this person can't
  /// see it.
  Channel? channelOfIncident(String id) => _serverOfIncident(id)?.$2;

  /// Every one that this person was told of and has not seen, on all servers.
  List<(ServerDetails, Channel)> get newIncidents => [
    for (final server in _details.values)
      if (showsIncidentsOn(server.id))
        for (final channel in server.channels)
          if (channel.incident case final incident?
              when incident.isNew && !incident.isOver)
            (server, channel),
  ];

  /// Notes that the person knows of what broke in [channel].
  Future<void> seeIncident(Channel channel) async {
    final id = incidentOf(channel)?.id;
    final incident = id == null ? null : channelOfIncident(id)?.incident;
    if (incident == null || !incident.isNew) return;
    _wasSeen(incident.id);
    try {
      await api.incidents.seen(incident.id);
    } on ApiException {
      // It is new again after the next load, and then the app says so once more.
    }
  }

  void _wasSeen(String id) {
    final (serverId, channel) = _serverOfIncident(id) ?? (null, null);
    final incident = channel?.incident;
    if (serverId == null || incident == null || !incident.isNew) return;
    _replaceChannel(serverId, channel!.withIncident(incident.asSeen));
    notifyListeners();
  }

  /// Whether the person sees polls as polls. Apps show a text about them otherwise.
  bool get showsPolls => triesNext;

  /// Whether the person can make polls on this server.
  bool get hasPolls => showsPolls && (server?.hasPolls ?? false);

  /// Whether the person sees filled in forms as forms. Apps show the same as text otherwise.
  bool get showsForms => triesLater;

  /// Whether the person can fill in and make forms on this server.
  bool get hasForms => showsForms && (server?.hasForms ?? false);

  /// The forms that the person can fill in in [channel].
  List<FormTitle> formsOf(Channel channel) =>
      hasForms && channel.may('send_messages') ? channel.forms : const [];

  /// Whether nothing but a form starts something new in [channel].
  bool needsForm(Channel channel) =>
      hasForms && channel.isFormOnly && channel.forms.isNotEmpty;

  /// Chooses these answers in the poll of a message, and nothing else. Throws an
  /// [ApiException].
  Future<void> vote(String messageId, Set<int> answers) async {
    final changed = await api.vote(messageId, answers);
    if (!_isDisposed) _onMessage(changed);
  }

  /// Ends the poll of a message before its time. Throws an [ApiException].
  Future<void> endPoll(String messageId) async {
    final changed = await api.endPoll(messageId);
    if (!_isDisposed) _onMessage(changed);
  }

  /// Whether the person sees votes on a game night as such. Apps show a text about them
  /// otherwise.
  bool get showsGameVotes => triesLater;

  /// Whether the person can start one on this server. It ends in an event.
  bool get canPlanGameNights =>
      showsGameVotes && (server?.hasGameVotes ?? false) && canPlanEvents;

  /// What the person started to write for one, by server.
  final _gameVoteDrafts = <String, VoteDraft>{};

  /// The vote that the person started to make on the server on screen.
  VoteDraft get gameVoteDraft => _gameVoteDrafts[_serverId!] ??= VoteDraft();

  void dropGameVoteDraft(String serverId) => _gameVoteDrafts.remove(serverId);

  /// Sends [draft] and answers the message with the vote. Throws an [ApiException] if that
  /// fails, and then keeps the draft.
  Future<Message> startGameVote(
    String serverId,
    VoteDraft draft,
    DateTime now,
  ) async {
    final sent = await api.send(
      draft.askedIn!,
      body: '',
      nonce: draft.nonce,
      gameVote: draft.voteAt(now),
    );
    if (_gameVoteDrafts[serverId] == draft) dropGameVoteDraft(serverId);
    if (!_isDisposed) _onMessage(sent);
    return sent;
  }

  /// Chooses these games and times in the vote of a message, and nothing else. Throws an
  /// [ApiException], as the two below.
  Future<void> voteOnGames(String messageId, VoteChoice choice) async {
    final changed = await api.voteOnGames(messageId, choice);
    if (!_isDisposed) _onMessage(changed);
  }

  /// Ends the vote of a message before its time.
  Future<void> endGameVote(String messageId) async {
    final changed = await api.endGameVote(messageId);
    if (!_isDisposed) _onMessage(changed);
  }

  /// Decides the tie in the vote of a message, by the places of a game and a time.
  Future<void> decideGameVote(
    String messageId, {
    required int? game,
    required int? time,
  }) async {
    final changed = await api.decideGameVote(messageId, game: game, time: time);
    if (!_isDisposed) _onMessage(changed);
  }

  /// Gets the message that started a thread again. Its author may be gone.
  Future<void> _reloadRoot(Timeline open) async {
    try {
      final fresh = await api.message(open.root!.id);
      if (!_isDisposed && _open.contains(open)) open.apply(fresh);
    } on ApiException {
      // It is right again after the next load.
    }
  }

  /// Gets the count of replies again after [reply] was deleted.
  Future<void> _refreshRoot(Message reply) async {
    final timelines = [?_timelines[reply.channelId], ?thread];
    final root = [
      for (final timeline in timelines) ...[
        ?timeline.root,
        ...timeline.messages,
      ],
    ].where((message) => message.id == reply.threadRootId).firstOrNull;
    if (root == null) return;
    try {
      final page = await api.messages(
        root.channelId,
        after: root.seq - 1,
        limit: 1,
      );
      for (final fresh in page.messages) {
        if (fresh.id != root.id) continue;
        for (final timeline in timelines) {
          timeline.apply(fresh);
        }
      }
    } on ApiException {
      // The count is right again after the next load.
    }
  }

  static const _mostCounted = 100;

  void _count(String serverId, Message message) {
    final channel = _channel(_details[serverId], message.channelId);
    if (channel == null ||
        message.authorId == account.id ||
        message.threadRootId != null ||
        message.isStream ||
        message.isDeleted ||
        message.seq <= channel.readSeq ||
        message.seq <= _details[serverId]!.seq) {
      return;
    }
    final mentions = message.mentions(account.id) ? 1 : 0;
    _replaceChannel(
      serverId,
      channel.withRead(
        unread: min(channel.unreadMessages + 1, _mostCounted),
        mentions: min(channel.mentions + mentions, _mostCounted),
      ),
    );
    notifyListeners();
  }

  void _replaceChannel(String serverId, Channel changed) {
    final old = _details[serverId]!;
    _details[serverId] = old.withChannels([
      for (final channel in old.channels)
        channel.id == changed.id ? changed : channel,
    ]);
  }

  /// The person has seen the newest message of [timeline].
  void markRead(Timeline timeline) {
    if (_isDisposed) return;
    final message = timeline.messages.lastOrNull?.seq ?? 0;
    if (timeline.root case final root?) {
      if (message <= (_threadReads[root.id] ?? 0)) return;
      _threadReads[root.id] = message;
      _reads.add(ReadMark(root.id, message));
      _ignoreProblems(api.markThreadRead(root.id, message));
      return;
    }
    final post = eventsPostedIn(timeline.channelId).lastOrNull?.post?.seq ?? 0;
    final newest = max(message, post);
    if (newest == 0) return;
    final open = channelHere(timeline.channelId);
    if (open == null) return;
    if (newest <= open.readSeq && open.unread == 0) return;
    _replaceChannel(
      _serverId!,
      open.withRead(readSeq: max(newest, open.readSeq)),
    );
    _countPosts(_serverId!);
    _reads.add(ReadMark(open.id, newest));
    _ignoreProblems(api.markRead(open.id, newest));
    notifyListeners();
  }

  /// The newest reply that was marked as read in each thread.
  final Map<String, int> _threadReads = {};

  void _ignoreProblems(Future<void> request) =>
      unawaited(request.catchError((_) {}, test: (e) => e is ApiException));

  Future<void> _join(String serverId, int seq) {
    _cursors[serverId] = max(_cursors[serverId] ?? 0, seq);
    return _load(serverId);
  }

  void _forget(String serverId) {
    final gone = _details.remove(serverId);
    servers = [
      for (final server in servers)
        if (server.id != serverId) server,
    ];
    _cursors.remove(serverId);
    _loadLater.remove(serverId)?.cancel();
    _loadMembersLater.remove(serverId)?.cancel();
    _loadEmojiLater.remove(serverId)?.cancel();
    _emoji.remove(serverId);
    _placeRoles.remove(serverId);
    welcomes.forget(serverId);
    _timeouts.remove(serverId)?.cancel();
    _calls.remove(serverId);
    _liveStreams.remove(serverId);
    _boards.remove(serverId);
    _lines.remove(serverId);
    _online.remove(serverId);
    _activities.remove(serverId);
    _idle.remove(serverId);
    _guests.remove(serverId);
    _timers.remove(serverId);
    streams.forget(serverId);
    events.forget(serverId);
    shelves.forget(serverId);
    _shelfEditors.remove(serverId);
    sectionWorks.drop(serverId);
    unawaited(sectionDrafts.drop(serverId));
    gameNews.forget(serverId);
    gameServers.forget(serverId);
    _talking.hear(serverId, const {});
    _connections.hear(serverId, const {});
    reports.forget(serverId);
    teams.forget(serverId);
    _loadingSoon.remove(serverId)?.cancel();
    _threads.remove(serverId);
    _members.remove(serverId);
    _channelIds.remove(serverId);
    if (_serverId == serverId) {
      _closeThread();
      _serverId = servers.firstOrNull?.id;
      _openTimeline();
    }
    if (_callServerId == serverId) _loseCall();
    _dropChannels({
      for (final channel in gone?.channels ?? const <Channel>[]) channel.id,
    });
    notifyListeners();
  }

  /// The id of someone's picture. Null if they have none, or share no server any more.
  String? pictureOf(String userId) {
    if (userId == account.id) return account.picture;
    for (final members in _members.values) {
      if (members[userId] case final member?) return member.picture;
    }
    return null;
  }

  /// The words for how someone's name and picture look. Both are null if they chose
  /// nothing, or share no server any more.
  ({String? effect, String? frame}) lookOf(String userId) {
    if (userId == account.id) {
      return (effect: account.nameEffect, frame: account.frame);
    }
    for (final members in _members.values) {
      if (members[userId] case final member?) {
        return (effect: member.nameEffect, frame: member.frame);
      }
    }
    return (effect: null, frame: null);
  }

  /// The id of someone's banner on the server on screen. Their profile belongs to no server,
  /// and does not say that a moderator turned the banner off here.
  String? bannerOf(String userId) => memberOf(userId)?.banner;

  /// The servers where a moderator turned off this person's own banner.
  List<ServerSummary> get serversWithoutMyBanner => [
    for (final server in servers)
      if (_members[server.id]?[account.id]?.isBannerOff ?? false) server,
  ];

  /// Loads the sound that someone in the call chose for joining. Null if they have none, or
  /// a moderator of the server that the call is on turned it off.
  LoadJoinSound? joinSoundOf(String userId) =>
      switch (_members[_callServerId]?[userId]?.joinSound) {
        null => null,
        final id => () => _joinSounds.load(id),
      };

  /// The servers where a moderator turned off this person's own join sound.
  List<ServerSummary> get serversWithoutMyJoinSound => [
    for (final server in servers)
      if (_members[server.id]?[account.id]?.isJoinSoundOff ?? false) server,
  ];

  /// Changes what others see of the person, and answers once the server has it. Throws an
  /// [ApiException] if that did not work out.
  Future<void> changeProfile(Future<Account> Function(Null9Api api) how) async {
    _setAccount(await how(api));
    // A server without a live connection would not say.
    await Future.wait([for (final id in _members.keys) _loadMembers(id)]);
  }

  void _setAccount(Account changed) {
    if (_isDisposed || changed.id != account.id) return;
    account = changed;
    notifyListeners();
  }

  /// Something else than [changeProfile] may have changed it, such as another device or a newer
  /// server.
  Future<void> loadAccount() async {
    if (_isDisposed) return;
    try {
      _setAccount(await api.me());
    } on ApiException {
      // It loads again with the next connection.
    }
  }

  /// The servers that the person has to hand over or delete before their account can go.
  List<ServerDetails> get ownServers => [
    for (final server in servers)
      if (_details[server.id] case final details?
          when details.ownerId == account.id)
        details,
  ];

  /// Whether every server has loaded, so that none is missing in [ownServers].
  bool get knowsOwnServers =>
      isLoaded && servers.every((server) => _details.containsKey(server.id));

  /// Everyone else on a server, by name.
  Future<List<Member>> othersOn(String serverId) async {
    final others = [
      for (final member in await api.members(serverId))
        if (member.id != account.id) member,
    ];
    String name(Member member) => member.displayName.toLowerCase();
    return others..sort((a, b) => name(a).compareTo(name(b)));
  }

  Future<void> handOver(
    String serverId,
    String userId,
    Identity who, {
    Proof? proof,
  }) async {
    await api.handOver(serverId, userId, who, proof: proof);
    if (!_isDisposed) await _load(serverId);
  }

  Future<void> deleteServer(
    String serverId,
    Identity who, {
    Proof? proof,
  }) async {
    await api.deleteServer(serverId, who, proof: proof);
    if (!_isDisposed) _forget(serverId);
  }

  bool _isDeletingAccount = false;

  /// Whether the server never said how deleting the account went.
  bool _isPerhapsDeleted = false;

  /// How the session ended while the account was being deleted.
  SessionEnd? _endedMeanwhile;

  /// Deletes the account. Throws an [ApiException] if that did not work out, or if
  /// nobody can tell.
  Future<void> deleteAccount(Identity who, {Proof? proof}) async {
    _isDeletingAccount = true;
    try {
      await api.deleteAccount(who, proof: proof);
      _onEnded(SessionEnd.deleted);
    } on ApiException catch (error) {
      if (_endedMeanwhile == SessionEnd.deletedElsewhere) {
        // Only the answer got lost.
        return _onEnded(SessionEnd.deleted);
      }
      if (error.problem case ApiProblem.offline || ApiProblem.notNull9) {
        _isPerhapsDeleted = true;
      }
      _isDeletingAccount = false;
      if (_endedMeanwhile case final end?) _end(end);
      rethrow;
    }
  }

  /// The server refused the token.
  void _onRefused(ApiProblem why) {
    if (_isDisposed) return;
    if (_isTying) {
      // The old token ends before the server answers with the new one.
      _wasRefusedMeanwhile = true;
    } else if (why == ApiProblem.resting) {
      _rest();
    } else {
      _end(switch (why) {
        ApiProblem.loginEnded => SessionEnd.loginEnded,
        ApiProblem.accountTied => SessionEnd.accountTied,
        ApiProblem.loginChanged => SessionEnd.loginChanged,
        _ => SessionEnd.signedOut,
      });
    }
  }

  /// Finds out why the live connection ended, which can't say so itself. Answers whether the
  /// session is over.
  Future<bool> askWhyEnded() async {
    if (_isTying) {
      _wasRefusedMeanwhile = true;
      return false;
    }
    if (_isDeletingAccount) {
      _end(SessionEnd.signedOut);
      return true;
    }
    try {
      await api.me();
    } on ApiException catch (error) {
      // The server already told [_onRefused].
      if (error.isSignedOut) return true;
      // Without an answer, it may only be a pause. The next connection asks again.
      if (error.problem != ApiProblem.resting && !_isDisposed && !_isPaused) {
        _live.tryLater();
      }
      return false;
    }
    // It goes on already. Not at once, in case the server doesn't know what it wants.
    if (!_isDisposed && !_isPaused) {
      _startAgain?.cancel();
      _startAgain = Timer(const Duration(seconds: 2), resume);
    }
    return false;
  }

  bool _isTied;

  /// Whether the person signs in at the login service of the server. Such an account has no
  /// password.
  bool get isTied => _isTied;

  bool _isResting = false;

  /// Whether the server pauses for this person, because the login service can't confirm the
  /// sign-in. It goes on by itself.
  bool get isResting => _isResting;

  DateTime? _restsAt;

  /// When that begins, in the last hour before it.
  DateTime? get restsAt => _restsAt;
  Timer? _askAgain;

  void _rest() {
    if (_isResting) return;
    _isResting = true;
    _restsAt = null;
    _startAgain?.cancel();
    _live.stop();
    _callDisconnections.add(null);
    if (_isCallOpen) unawaited(leaveCall());
    _askLater();
    notifyListeners();
  }

  void _askLater() {
    _askAgain?.cancel();
    if (_isDisposed) return;
    _askAgain = Timer(const Duration(seconds: 30), () {
      // The phone asks by itself then, when it is awake.
      if (!_isPaused) unawaited(askToGoOn());
    });
  }

  /// Asks whether the server goes on for this person.
  Future<void> askToGoOn() async {
    if (!_isResting) return;
    try {
      await api.me();
    } on ApiException {
      return _askLater();
    }
    _goOn();
  }

  void _goOn() {
    if (!_isResting || _isDisposed) return;
    _isResting = false;
    _askAgain?.cancel();
    if (isLoaded) {
      if (!_isPaused) _live.start();
    } else {
      start();
    }
    notifyListeners();
  }

  /// The server doesn't say when the login service answers again before the pause.
  void _lookWhetherItRests() {
    _askAgain?.cancel();
    if (_isDisposed || _restsAt == null) return;
    _askAgain = Timer(const Duration(minutes: 1), () async {
      try {
        final at = (await api.ownLogin())?.restsAt;
        if (_isDisposed || _isResting) return;
        if (at != _restsAt) {
          _restsAt = at;
          notifyListeners();
        }
      } on ApiException {
        if (_isResting) return;
      }
      _lookWhetherItRests();
    });
  }

  /// Goes on with a session that rests, after the person signed in again at the login service.
  Future<void> signInAgain(FinishedLogin login, {Proof? proof}) async {
    final old = api.token;
    final SignedIn(:account, :token) = await api.signInWithLogin(
      login,
      proof: proof,
    );
    if (account.id != this.account.id) {
      // That is a session of someone else, which this app has no place for.
      api.token = token;
      try {
        await api.signOut();
      } on ApiException {
        // Nobody keeps its token.
      } finally {
        api.token = old;
      }
      throw const ApiException(
        ApiProblem.someoneElse,
        'That was the login of another account.',
      );
    }
    await _useToken(token);
    _goOn();
  }

  Future<void> _useToken(String token) async {
    api.token = token;
    await _onNewToken?.call(token);
  }

  bool _isTying = false;
  bool _wasRefusedMeanwhile = false;

  /// Ties the account to [login]. The [password] is gone then, and so is every other session.
  Future<void> tieAccount(
    FinishedLogin login, {
    required String password,
    Proof? proof,
  }) async {
    _isTying = true;
    _wasRefusedMeanwhile = false;
    try {
      final token = await api.tieAccount(
        login,
        password: password,
        proof: proof,
      );
      _isTied = true;
      await _useToken(token);
    } on ApiException catch (error) {
      _isTying = false;
      // It may have worked without its answer, and then the token is dead.
      if (_wasRefusedMeanwhile || error.mayHaveWorked) unawaited(askWhyEnded());
      rethrow;
    }
    _isTying = false;
    if (_isDisposed) return;
    if (_isCallOpen) unawaited(leaveCall());
    _live
      ..stop()
      ..start();
    notifyListeners();
  }

  /// The server says that the account is gone.
  void onAccountDeleted() => _end(SessionEnd.deletedElsewhere);

  void _end(SessionEnd end) {
    // The server ends the session before it answers that the account is gone.
    if (_isDeletingAccount) {
      if (_endedMeanwhile != SessionEnd.deletedElsewhere) _endedMeanwhile = end;
      return;
    }
    final isUnsure = end == SessionEnd.signedOut && _isPerhapsDeleted;
    _onEnded(isUnsure ? SessionEnd.perhapsDeleted : end);
  }

  Future<void> createServer(String name) async =>
      openMade(await api.createServer(name));

  /// Opens a server that was just made.
  Future<void> openMade(ServerSummary made) async {
    await _join(made.id, made.seq);
    selectServer(made.id);
  }

  /// Opens a server that was made without an answer reaching this device, if there is one.
  Future<void> findNewServer() async {
    for (final server in await api.servers()) {
      if (_cursors.containsKey(server.id)) continue;
      await _join(server.id, server.seq);
      selectServer(server.id);
    }
  }

  Future<void> acceptInvite(String code) async {
    final serverId = await api.acceptInvite(code);
    await _join(serverId, 0);
    selectServer(serverId);
  }

  String? _callServerId;
  String? _callChannelId;
  ScreenLimits _screenLimits = const ScreenLimits();

  /// Whether the server of the call knows raised hands and breaks.
  bool get callHasSigns => _callHasSigns;
  bool _callHasSigns = false;

  /// Whether it knows the line of what is going on there.
  bool _callHasLine = false;

  /// The call that the server took this person out of last. It can end before
  /// the news of a move arrives. Holds good for one [_callAttempt].
  ({String channelId, int attempt})? _lostCall;

  /// Set while the call on screen is being joined.
  Object? _runningJoin;

  /// Asks the call service too, so that no call goes on unseen.
  bool get _isCallOpen =>
      _callChannelId != null ||
      !_isCallElsewhere() && calls.state.value.phase != CallPhase.idle;

  /// Whether this device is in a call, or on its way into one.
  bool get hasCall => _isCallOpen || _askedChannelId != null;

  /// Changes whenever a call is joined or left.
  int _callAttempt = 0;

  /// The channel whose call the server is being asked for.
  String? _askedChannelId;

  /// What this person had closed in the call that they are moving away from.
  /// Kept until they are in the next one, however often they change their mind.
  _Closed? _closed;

  /// The same as of the last news from a call, for joining it again after it broke down.
  _Closed? _lastClosed;

  /// Whether this device is on its way into the call in [channel].
  bool isJoining(Channel channel) =>
      _askedChannelId == channel.id ||
      _runningJoin != null && _callChannelId == channel.id;

  /// Whether choosing [channel] would bring this person into its call. Not if
  /// they are there, or on their way.
  bool canJoin(Channel channel) =>
      mayTalkIn(channel) &&
      // A full one, where the page offers to knock.
      knocks.reasonAt(channel) == null &&
      _callChannelId != channel.id &&
      !isJoining(channel);

  /// Whether this person may join the call in [channel].
  bool mayTalkIn(Channel channel) =>
      channel.kind == ChannelKind.voice &&
      channel.may('connect') &&
      !channel.isTakenOut &&
      _details[_serverOf(channel.id)]?.timedOutUntil == null;

  String? get callServerId => _callServerId;

  /// The voice channel that this device is in.
  /// Every voice channel of the server on screen, as far as this person sees.
  List<Channel> get voiceChannels => [
    for (final channel in server?.channels ?? const <Channel>[])
      if (channel.kind == ChannelKind.voice) channel,
  ];

  /// The name of a channel on the server that the call is on.
  String? nameInCallOf(String channelId) =>
      _channel(_details[_callServerId], channelId)?.name;

  /// Whether `/roll` rolls dice in the channels of the server on screen.
  bool get rollsInText => triesLater && (server?.hasDice ?? false);

  /// The server of that call.
  ServerDetails? get callServer => _details[_callServerId];

  Channel? get callChannel => _channel(_details[_callServerId], _callChannelId);

  /// Whether someone let this person into a call that their roles don't open. They can't
  /// share or watch a screen there, or let others in.
  bool get isVisiting => callChannel?.may('connect') == false;

  /// Whether the server of the call lets people record it.
  bool get mayRecordCall =>
      (_details[_callServerId]?.isRecordingAllowed ?? false) &&
      (callChannel?.may('record_calls') ?? false);

  /// Whether anything about cameras shows on the server on screen.
  bool get showsCameras => triesNext && server?.cameraLimits != null;

  /// What the server of the call allows for cameras. Null where nothing about them shows.
  CameraLimits? get callCameraLimits =>
      triesNext ? _details[_callServerId]?.cameraLimits : null;

  /// The cameras in the call, as long as anything about them shows.
  List<CallCamera> get camerasOfCall =>
      callCameraLimits == null ? const [] : calls.cameras.all;

  /// Those that this person wants to see something of.
  Iterable<CallCamera> get shownCamerasOfCall => camerasOfCall.where(
    (camera) => camera.isMine || !calls.cameras.areHidden,
  );

  bool get isCameraOn => callCameraLimits != null && calls.cameras.isOn;

  /// What the call panel and the buttons show of the cameras.
  Object _newsOfCameras() {
    final cameras = calls.cameras;
    return (
      cameras.isOn,
      cameras.mayUse,
      cameras.ended,
      cameras.background,
      cameras.all
          .where((camera) => camera.sign == CameraSign.problem)
          .map((camera) => camera.personId)
          .join(' '),
    );
  }

  late Object _cameraNews = _newsOfCameras();

  void _onCameras() {
    final news = _newsOfCameras();
    if (news == _cameraNews) return;
    _cameraNews = news;
    notifyListeners();
  }

  /// Why this person may not turn on a camera in their call. Null if they may, as long as
  /// there is room for one more.
  String? get cameraRefusal => switch (callChannel) {
    null => 'You are not in a call',
    Channel(isCameraStoppedHere: true) => 'A moderator stopped your camera',
    final channel when !channel.may('use_camera') =>
      'You may not use a camera here',
    _ when callCameraLimits?.maxCameras == 0 =>
      'This server allows no cameras in calls',
    _ => null,
  };

  /// The most that the server of the call lets people share a screen with.
  ScreenLimits get screenLimits => _screenLimits;

  /// The same, as the call wants it.
  ShareLimits get shareLimits => shareLimitsOf(_screenLimits);

  static ShareLimits shareLimitsOf(ScreenLimits limits) => ShareLimits(
    maxHeight: limits.maxHeight,
    maxFrameRate: limits.maxFps,
    maxKbps: limits.maxKbps,
  );

  void _limitShare(ScreenLimits limits) {
    _screenLimits = limits;
    unawaited(calls.limitShare(shareLimits));
  }

  /// The same for the stream of this device, which can be on another server.
  void _limitStream() {
    final channelId = calls.streaming.state.value.channelId;
    if (_details[_serverOf(channelId ?? '')]?.myScreenLimits
        case final limits?) {
      unawaited(calls.streaming.limit(shareLimitsOf(limits)));
    }
  }

  /// Why the last call ended or could not be joined, for the person to read.
  String? callNotice;

  void dismissCallNotice() => _sayOfCall(null);

  void _sayOfCall(
    String? notice, {
    FailedCall? failed,
    _LeftCall? left,
    bool isArrival = false,
  }) {
    callNotice = notice;
    homeCall = null;
    _lookForNetworks();
    this.isArrival = isArrival;
    failedCall = failed;
    _left = left;
    notifyListeners();
  }

  /// Whether [callNotice] is about someone else moving this person, who is muted now.
  bool isArrival = false;

  /// The call that [callNotice] is about, if it went wrong and not because someone wanted
  /// that.
  FailedCall? failedCall;

  /// The channel to join again after something went wrong, or null.
  Channel? get callToRetry {
    final failed = failedCall;
    if (failed == null || _callChannelId != null) return null;
    if (homeCall == HomeCall.away) return null;
    final channel = _channel(_details[failed.serverId], failed.channelId);
    return channel != null && channel.may('connect') ? channel : null;
  }

  /// Joins the call that went wrong again, as muted or deafened as they were.
  Future<void> retryCall() async {
    final channel = callToRetry;
    if (channel == null) return;
    final failed = failedCall!;
    _closed = failed.closed;
    await _enter(failed.serverId, channel, left: _left);
  }

  /// Leaves the call and joins it again, so that every check starts anew. Whoever was muted
  /// stays muted.
  Future<void> rejoinCall() async {
    final channel = callChannel;
    if (channel != null) await _enter(_callServerId, channel);
  }

  /// The call that this person left for the one that [callNotice] is about.
  _LeftCall? _left;

  /// The channel that they can go back to, or null.
  Channel? get channelBefore {
    final left = _left;
    if (left == null || _callChannelId != null) return null;
    final channel = _channel(_details[left.serverId], left.channelId);
    return channel != null && channel.may('connect') ? channel : null;
  }

  /// Joins the call in [channelBefore] again, as muted or deafened as they were.
  Future<void> goBack() async {
    final channel = channelBefore;
    if (channel == null) return;
    final left = _left!;
    _closed = left.closed;
    if (_serverId != left.serverId) selectServer(left.serverId);
    selectChannel(channel.id);
    await _enter(left.serverId, channel);
  }

  /// Joins the call in [channel]. If that does not work out, [callNotice] says
  /// why, because the person may have gone elsewhere in the meantime.
  ///
  /// Someone who moves here from another call stays as muted or deafened as they
  /// were. The server can refuse before they have left that call. With [isMuted] they are
  /// muted in any case.
  Future<void> joinCall(Channel channel, {bool isMuted = false}) =>
      _enter(_serverOf(channel.id) ?? _serverId, channel, isMuted: isMuted);

  /// The voice channels called [name] that this person may join. Those of the server on
  /// screen, or of all others if it has none.
  List<Channel> joinableNamed(String name) {
    final wanted = name.trim().toLowerCase();
    List<Channel> on(Iterable<ServerDetails> servers) => [
      for (final server in servers)
        if (server.timedOutUntil == null)
          for (final channel in server.channels)
            if (channel.kind == ChannelKind.voice &&
                channel.may('connect') &&
                !channel.isTakenOut &&
                channel.name.trim().toLowerCase() == wanted)
              channel,
    ];
    final here = on([?server]);
    return here.isNotEmpty ? here : on(_details.values);
  }

  /// Whether this person is in a timeout on the server of a channel.
  bool isTimedOutAt(String channelId) =>
      _details[_serverOf(channelId)]?.timedOutUntil != null;

  /// The server of a channel, if it is loaded.
  String? serverIdOf(String channelId) => _serverOf(channelId);

  /// Joins the call in [channel] for someone who did not ask for it just now. They are muted
  /// until they unmute themselves, whatever they chose for their microphone.
  ///
  /// Throws the [ApiException] if the server lets them not in. [callNotice] says what went
  /// wrong after that. Says nothing if they did something else meanwhile.
  Future<void> joinMuted(Channel channel) async {
    if (_isCallElsewhere() && !await _hasCallsToItself()) return;
    _sayOfCall(null);
    _sinceAsking = null;
    final joining = _joinCall(_serverOf(channel.id), channel, isMuted: true);
    final attempt = _callAttempt;
    void fail(String message, [CallTrouble? trouble]) {
      if (attempt != _callAttempt) return;
      _sayOfCall(
        message,
        failed: (
          serverId: _serverOf(channel.id) ?? '',
          channelId: channel.id,
          wasIn: false,
          trouble: trouble,
          closed: (isMuted: true, isDeafened: false),
        ),
      );
    }

    try {
      await joining;
    } on ApiException {
      if (attempt == _callAttempt) rethrow;
    } on CallAccessException catch (error) {
      fail(error.message);
    } on CallException catch (error) {
      fail(error.message, error.trouble);
    }
  }

  /// Waits for the call of a guest that is ending. False if one goes on, and then
  /// [callNotice] says so.
  Future<bool> _hasCallsToItself() async {
    if (_isCallElsewhere()) await _untilCallIsFree?.call();
    if (_isDisposed) return false;
    if (!_isCallElsewhere()) return true;
    _sayOfCall('You are a guest in another call. Leave that one first.');
    return false;
  }

  /// The channels for writing on a server that this person can see. Empty until it is loaded.
  Iterable<Channel> textChannelsOf(String serverId) =>
      (_details[serverId]?.channels ?? const <Channel>[]).where(
        (channel) => channel.kind == ChannelKind.text,
      );

  /// A channel of any server that is loaded.
  Channel? loadedChannel(String id) => _channel(_details[_serverOf(id)], id);

  /// Starts a stream in the voice channel [channel]. As for [Streams.start].
  Future<Message?> startStream(
    Channel channel, {
    required String title,
    required ShareSource source,
    required int frameRate,
    int? width,
    int? height,
    int? maxKbps,
    EncoderChoice encoder = const EncoderChoice(),
    bool withSound = false,
    bool tellFollowers = false,
    bool isPlanned = true,
    PickPart? pickPart,
  }) async {
    final serverId = _serverOf(channel.id);
    if (serverId == null) return null;
    if (_isCallElsewhere()) {
      throw const CallException(
        'You are a guest in another call. Leave that one first.',
      );
    }
    await calls.streaming.limit(
      shareLimitsOf(_details[serverId]!.myScreenLimits),
    );
    return streams.start(
      serverId,
      channel.id,
      title: title,
      source: source,
      frameRate: frameRate,
      width: width,
      height: height,
      maxKbps: maxKbps,
      encoder: encoder,
      withSound: withSound,
      tellFollowers: tellFollowers,
      isPlanned: isPlanned,
      pickPart: pickPart,
    );
  }

  /// Whether this person may open what others share in [channel], in the call or not.
  bool mayWatchIn(Channel channel) =>
      channel.may('connect') &&
      !channel.isTakenOut &&
      _details[_serverOf(channel.id)]?.timedOutUntil == null;

  /// [left] is the call to go back to if this fails, unless they leave another one for it.
  Future<void> _enter(
    String? serverId,
    Channel channel, {
    _LeftCall? left,
    bool isSecondTry = false,
    bool isMuted = false,
  }) async {
    if (serverId == null) return;
    if (_isCallElsewhere() && !await _hasCallsToItself()) return;
    _sayOfCall(null);
    _sinceAsking = isSecondTry ? null : (Stopwatch()..start());
    final before = calls.state.value;
    final joining = _tryJoin(
      serverId,
      channel,
      isMuted: isMuted || channel.isMutedHere,
      onLeft: (call) => left = call,
    );
    final attempt = _callAttempt;
    final problem = await joining;
    // They left, or asked for another call since. That one speaks for itself.
    if (problem == null || attempt != _callAttempt) return;
    final last = _isCallOpen ? null : _closed ?? _lastClosed;
    // Trying again must not open a microphone that was to stay closed.
    final closed = isMuted
        ? (isMuted: true, isDeafened: last?.isDeafened ?? false)
        : last;
    if (!_isCallOpen) _closed = null;
    // Joining the same one again is another button.
    final back = left?.channelId == channel.id ? null : left;
    // Otherwise the state still tells how an older call ended.
    final isNews = !identical(calls.state.value, before);
    if (isNews &&
        _askOnceMore(serverId, channel, closed, left: back, isMuted: isMuted)) {
      return;
    }
    final (message, trouble) = problem;
    _sayOfCall(
      message,
      // Trying again would not make room.
      failed: message == _fullText(channel)
          ? null
          : (
              serverId: serverId,
              channelId: channel.id,
              wasIn: false,
              trouble: trouble,
              closed: closed,
            ),
      left: back,
    );
  }

  /// Runs from asking to join a call. Null on the second try.
  Stopwatch? _sinceAsking;
  Timer? _secondTry;

  static String _fullText(Channel channel) => '${channel.name} is full.';

  /// Joins a channel with a limit once more after the server took this person out of it at
  /// once. Two people can get the last place at the same moment, and only asking again tells
  /// whether that was the reason. False if it was not that.
  bool _askOnceMore(
    String serverId,
    Channel channel,
    _Closed? closed, {
    _LeftCall? left,
    bool isMuted = false,
  }) {
    final sinceAsking = _sinceAsking;
    if (!calls.state.value.wasTakenOut ||
        channel.temporary?.maxPeople == null ||
        sinceAsking == null ||
        sinceAsking.elapsed > const Duration(seconds: 15)) {
      return false;
    }
    _sinceAsking = null;
    final attempt = _callAttempt;
    final text =
        'There may be no room left in ${channel.name}. Asking once more…';
    _sayOfCall(text, left: left);
    // A moderator can also have done it, and that news may be on its way.
    _secondTry?.cancel();
    _secondTry = Timer(const Duration(seconds: 1), () {
      if (attempt != _callAttempt) return;
      final now = _channel(_details[serverId], channel.id);
      if (now != null && !now.isTakenOut && now.may('connect')) {
        _closed = closed;
        unawaited(
          _enter(
            serverId,
            now,
            left: left,
            isSecondTry: true,
            isMuted: isMuted,
          ),
        );
      } else if (callNotice == text) {
        _sayOfCall(
          'You were taken out of the call in ${channel.name}.',
          left: left,
        );
      }
    });
    return true;
  }

  /// Answers with what went wrong, if anything did.
  Future<(String, CallTrouble?)?> _tryJoin(
    String? serverId,
    Channel channel, {
    bool isMuted = false,
    void Function(_LeftCall call)? onLeft,
  }) async {
    try {
      await _joinCall(serverId, channel, isMuted: isMuted, onLeft: onLeft);
      return null;
    } on ApiException catch (error) {
      return (error.message, null);
    } on CallAccessException catch (error) {
      return (error.message, null);
    } on CallException catch (error) {
      return (error.message, error.trouble);
    }
  }

  Future<void> _joinCall(
    String? serverId,
    Channel channel, {
    required bool isMuted,
    void Function(_LeftCall call)? onLeft,
  }) async {
    _lostCall = null;
    if (!_isCallOpen) _lastClosed = _closed;
    final attempt = ++_callAttempt;
    // Signing out, leaving or losing the channel can happen during any wait.
    // The microphone must not go live after that.
    bool isOff() =>
        _isDisposed ||
        attempt != _callAttempt ||
        _channel(_details[serverId], channel.id) == null;

    final CallGrant grant;
    _askedChannelId = channel.id;
    notifyListeners();
    try {
      grant = await api.joinCall(channel.id);
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.conflict && channel.temporary != null) {
        throw ApiException(ApiProblem.conflict, _fullText(channel));
      }
      rethrow;
    } finally {
      if (attempt == _callAttempt) {
        _askedChannelId = null;
        notifyListeners();
      }
    }
    if (isOff()) return;
    final access = CallAccess.withCallKeys(
      server: grant.url,
      token: grant.token,
      keys: _CallKeyChannel(this, serverId!, channel.id),
      askToShare: ({required withSound}) =>
          _askForPlace(() => api.shareInCall(channel.id, withSound: withSound)),
      beginStream: () => streams.beginInCall(serverId, channel.id),
    );
    // Everyone would see us under the name that it holds.
    if (access.identity.split(':').first != account.id) {
      throw const CallAccessException('The server gave a broken call token.');
    }
    if (_isCallOpen) {
      final before = calls.state.value;
      final now = _closedByPerson(before);
      // The next call may not have begun yet, and then only this has it.
      final closed = _closed = before.phase == CallPhase.idle
          ? _closed ?? now
          : now;
      if ((_callServerId, _callChannelId) case (final from?, final id?)) {
        onLeft?.call((serverId: from, channelId: id, closed: closed));
      }
      _endCall();
      final hadNightVoice = calls.nightVoice.isOn;
      await calls.leave();
      if (isOff()) return;
      // Moving to another channel is not leaving.
      if (hadNightVoice) calls.nightVoice.turnOn();
    }
    final closed = _closed;
    _callServerId = serverId;
    _callChannelId = channel.id;
    _callRounds = grant.rounds;
    _callHasTimer = grant.hasTimer;
    _limitShare(grant.screenLimits);
    _callHasSigns = grant.hasSigns;
    _callHasLine = grant.hasLine;
    teams.isKnown = grant.hasTeams;
    // It can have changed since the person saw it.
    unawaited(calls.setSound(callChannel!.sound));
    final join = _runningJoin = Object();
    _leftNetwork = false;
    notifyListeners();
    try {
      await voice.join(
        access,
        isMuted: isMuted || (closed?.isMuted ?? false),
        isDeafened: closed?.isDeafened ?? false,
        isCancelled: () => _runningJoin != join,
      );
    } on CallException {
      if (_runningJoin != join) return;
      calls.nightVoice.turnOff();
      _endCall();
      if (isOff()) return;
      rethrow;
    }
    // Leaving cancelled it. Leaving again could end a call joined since.
    if (_runningJoin != join) return;
    _runningJoin = null;
    // From here on the state of the call has it.
    _closed = null;
    // It can also end before this gets to know of it.
    _onCallState();
  }

  /// Where being quiet for [Away.minutes] moves this device from its call. Null if it stays
  /// where it is.
  ({Channel to, int minutes})? get awayPlan {
    final server = _details[_callServerId];
    final away = server?.away;
    final to = _channel(server, away?.channelId);
    if (away == null ||
        to == null ||
        to.id == _callChannelId ||
        to.isTakenOut ||
        !to.may('connect') ||
        calls.state.value.shares.any((share) => share.isMine) ||
        calls.streaming.state.value.isOn) {
      return null;
    }
    return (to: to, minutes: max(Away.leastMinutes, away.minutes));
  }

  /// The move that brought this device to the away channel, until it leaves.
  ({Channel from, Channel to, int minutes})? get movedAway => _movedAway;
  ({Channel from, Channel to, int minutes})? _movedAway;

  /// The channel before that, if the person may still join it.
  Channel? get wayBack {
    final from = _channel(_details[_callServerId], _movedAway?.from.id);
    return from != null && from.may('connect') && !from.isTakenOut
        ? from
        : null;
  }

  void stayAway() {
    _movedAway = null;
    notifyListeners();
  }

  /// Joins the away channel with the microphone off. To the server this is like any other
  /// call that someone joins.
  Future<void> moveAway() async {
    final plan = awayPlan;
    final serverId = _callServerId;
    final from = callChannel;
    if (plan == null || serverId == null || from == null) return;
    final (:to, :minutes) = plan;
    final wasOnScreen =
        _serverId == serverId && _channelIds[serverId] == from.id;
    // Being taken out again is not about a last place here.
    _sinceAsking = null;
    final joining = _tryJoin(serverId, to, isMuted: true);
    final attempt = _callAttempt;
    final problem = await joining;
    // Still in the old call, or the person did something else meanwhile.
    if (_isDisposed || attempt != _callAttempt || _callChannelId == from.id) {
      return;
    }
    if (problem case (final message, final trouble)) {
      final closed = _closed ?? _lastClosed;
      _closed = null;
      return _sayOfCall(
        'You were quiet for ${minutesText(minutes)}, so Null9 left '
        '${from.name}. $message',
        failed: (
          serverId: serverId,
          channelId: from.id,
          wasIn: true,
          trouble: trouble,
          closed: closed,
        ),
      );
    }
    if (_callChannelId != to.id) return;
    _movedAway = (from: from, to: to, minutes: minutes);
    if (wasOnScreen) selectChannel(to.id);
    notifyListeners();
  }

  /// Goes back to the channel before the away channel, as muted or deafened as they are now.
  Future<void> leaveAway() async {
    final serverId = _callServerId;
    final from = wayBack;
    if (serverId == null || from == null) return;
    final wasOnScreen =
        _serverId == serverId && _channelIds[serverId] == _callChannelId;
    await _enter(serverId, from);
    if (wasOnScreen && _callChannelId == from.id) selectChannel(from.id);
  }

  /// The server that a channel is in.
  String? _serverOf(String channelId) => _details.values
      .where((server) => _channel(server, channelId) != null)
      .firstOrNull
      ?.id;

  /// Null if a later try may work out.
  Future<SharePlace?> _askForPlace(Future<ShareGrant> Function() ask) async {
    try {
      final grant = await ask();
      return (server: grant.url, token: grant.token);
    } on ApiException catch (error) {
      switch (error.problem) {
        case ApiProblem.forbidden ||
            ApiProblem.notFound ||
            ApiProblem.signedOut:
          throw CallException(error.message);
        default:
          return null;
      }
    }
  }

  /// Brings the call's channel on screen.
  void showCall() {
    final channelId = _callChannelId;
    if (channelId == null) return;
    if (_serverId != _callServerId) selectServer(_callServerId!);
    selectChannel(channelId);
  }

  Future<void> leaveCall() => _leaveCall();

  Future<void> _leaveCall() async {
    _callAttempt++;
    _askedChannelId = null;
    _closed = null;
    _lostCall = null;
    _endCall();
    await calls.leave();
  }

  void _loseCall() {
    failedCall = null;
    callNotice =
        'You left the call, because its channel is gone or you may no longer '
        'use it.';
    unawaited(leaveCall());
  }

  void _endCall() {
    _runningJoin = null;
    _callServerId = _callChannelId = null;
    _movedAway = null;
    _followPredictions();
    _sayWhetherTalking();
    _sayWhatIsClosed();
    notifyListeners();
  }

  /// What [CallState.shareNotice] was when we last looked.
  String? _shareNotice;

  void _onCallState() {
    _ownCall.value = _ownCallNow;
    if (_isCallElsewhere()) return;
    _onMicrophone();
    _followPredictions();
    _sayWhetherTalking();
    _sayWhatIsClosed();
    final state = calls.state.value;
    if (state.people.any((one) => one.isMe && one.isTalking)) _idleNews?.used();
    if (state.phase != CallPhase.idle) {
      _lastClosed = _closedByPerson(state);
    }
    // An older call can report its end while the next one is being joined.
    if (_runningJoin != null) return;
    if (state.shareNotice != _shareNotice) {
      _shareNotice = state.shareNotice;
      if (_shareNotice case final notice?) _sayOfCall(notice);
    }
    if (state.phase != CallPhase.idle || _callChannelId == null) return;
    final serverId = _callServerId!;
    final channel = callChannel;
    if (state.notice case final notice?) {
      callNotice = notice;
      homeCall = null;
      failedCall = (
        serverId: _callServerId!,
        channelId: _callChannelId!,
        wasIn: true,
        trouble: state.trouble,
        closed: _lastClosed,
      );
      if (state.wasLost && _leftNetwork) unawaited(_lookWhetherAtHome());
    }
    _lostCall = (channelId: _callChannelId!, attempt: _callAttempt);
    _endCall();
    if (channel != null) _askOnceMore(serverId, channel, _lastClosed);
  }

  /// Whether someone who moves to another call now is still muted or deafened there.
  bool get staysClosed {
    final state = calls.state.value;
    final closed = state.phase == CallPhase.idle
        ? _closed
        : _closedByPerson(state);
    return closed != null && (closed.isMuted || closed.isDeafened);
  }

  /// What goes along to the next call. A phone call deafens them only for as long as it
  /// lasts, and the microphone stays closed after it.
  static _Closed _closedByPerson(CallState state) => (
    isMuted: state.isMuted,
    isDeafened: state.phone.isBusy ? state.phone.wasDeafened : state.isDeafened,
  );

  MicrophoneProblem? _microphoneProblem;

  /// Nobody's microphone opens by itself, so say when it can be opened.
  void _onMicrophone() {
    final state = calls.state.value;
    final before = _microphoneProblem;
    final now = _microphoneProblem = state.microphoneProblem;
    if (before == null || now != null) return;
    if (state.phase == CallPhase.inCall && state.isMuted && state.maySpeak) {
      _sayOfCall('Your microphone works now. Unmute when you are ready.');
    }
  }

  /// Who muted this person, by channel. Nobody says so after starting again.
  final Map<String, String> _mutedBy = {};

  /// Whether nothing would ever let this person speak in their call.
  bool get isHereToListen => false;

  /// Why this person may not speak in the call in [channel].
  String muteReason(Channel channel) => channel.isMutedHere
      ? 'Muted by ${_mutedBy[channel.id] ?? 'a moderator'}'
      : 'You may not speak here';

  /// Says who did it. Nothing here may ever turn the microphone on.
  Future<void> _onModerated(LiveCallModeration news) async {
    final channelId = news.channelId;
    final serverId = _serverOf(channelId);
    if (serverId == null) return;
    // Whoever splits a call into teams can be in one of them.
    final by = news.by == account.id
        ? 'You'
        : nameOf(news.by, serverId: serverId);
    final name = _channel(_details[serverId], channelId)!.name;
    final isInIt = _callChannelId == channelId;
    switch (news.what) {
      case CallModeration.muted:
        _mutedBy[channelId] = by;
        _sayOfCall('$by muted you in $name.');
        // At once, though the media server does the same within a second.
        if (isInIt) unawaited(_mute());
      case CallModeration.unmuted:
        _mutedBy.remove(channelId);
        _sayOfCall('$by ended your mute in $name. Unmute when you are ready.');
        if (isInIt) unawaited(_mute());
      case CallModeration.cameraStopped:
        if (isInIt) await calls.cameras.turnOff();
        if (triesNext) _sayOfCall('$by stopped your camera in $name.');
      case CallModeration.cameraAllowed:
        if (triesNext) {
          _sayOfCall(
            '$by allowed your camera again in $name. It stays off until you '
            'turn it on.',
          );
        }
      case CallModeration.takenOut:
        if (isInIt) unawaited(leaveCall());
        _sayOfCall(
          '$by took you out of the call in $name. You can come back when a '
          'moderator lets you in, or after that call has ended.',
        );
      case CallModeration.letIn:
        _sayOfCall('$by let you back into the call in $name.');
      case CallModeration.moved:
        final toChannelId = news.toChannelId;
        if (toChannelId != null) {
          await _follow(serverId, channelId, toChannelId, by: by);
        }
        return;
    }
    await _load(serverId);
  }

  Future<void> _mute() async {
    try {
      await calls.setMuted(true);
    } on CallException {
      // The call is ending.
    }
  }

  /// Joins the call that a moderator moved this person to, muted. Only a device
  /// that was in the old call does.
  Future<void> _follow(
    String serverId,
    String fromId,
    String toId, {
    required String by,
  }) async {
    final lost = _lostCall;
    final wasInIt =
        _callChannelId == fromId ||
        (lost?.channelId == fromId && lost?.attempt == _callAttempt);
    if (!wasInIt) return;
    final attempt = _callAttempt;
    final from = _channel(_details[serverId], fromId);
    if (_channel(_details[serverId], toId) == null) await _load(serverId);
    final channel = _channel(_details[serverId], toId);
    // They may have left or joined another call in the meantime.
    if (_isDisposed || attempt != _callAttempt) return;
    if (channel == null) {
      if (_callChannelId == fromId) await leaveCall();
      return _sayOfCall('$by moved you to a call that you cannot open.');
    }
    final why = CallTeams.whyMoved(by, from, channel);
    _sayOfCall(
      why == null
          ? '$by moved you to ${channel.name}. Joining, muted.'
          : '$why Joining ${channel.name}, muted.',
    );
    final wasOnScreen =
        _serverId == serverId && _channelIds[serverId] == fromId;
    final joining = _tryJoin(serverId, channel, isMuted: true);
    if (wasOnScreen) selectChannel(toId);
    final problem = await joining;
    if (!_isCallOpen) _closed = null;
    if (_callChannelId != toId && problem == null) return;
    _sayOfCall(switch (problem) {
      null when why != null =>
        '$why You are in ${channel.name}, and muted until you unmute.',
      null =>
        '$by moved you to ${channel.name}. You are muted until you unmute.',
      (final text, _) when why != null =>
        '$why You belong in ${channel.name}. $text',
      (final text, _) => '$by moved you to ${channel.name}. $text',
    }, isArrival: problem == null);
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  @override
  void dispose() {
    if (_isDisposed) return;
    if (_isCallOpen) unawaited(_leaveCall());
    // While it can still say so.
    _activity?.dispose();
    _idleNews?.dispose();
    if (voice.onTalkKey == signs.onTalkKey) voice.onTalkKey = null;
    signs.dispose();
    knocks.dispose();
    streamLog?.removeListener(notifyListeners);
    streams
      ..removeListener(notifyListeners)
      ..dispose();
    tasks
      ..removeListener(notifyListeners)
      ..dispose();
    unawaited(_moves?.cancel());
    _needsNetwork.removeListener(_lookForNetworks);
    _networks?.isUrgent = false;
    shelves
      ..removeListener(_onShelves)
      ..dispose();
    sectionWorks.dispose();
    calls.watching.state.removeListener(_followPredictions);
    teams
      ..removeListener(notifyListeners)
      ..dispose();
    if (!_isCallElsewhere()) calls.watching.use(null);
    _isDisposed = true;
    calls.state.removeListener(_onCallState);
    calls.cameras.removeListener(_onCameras);
    calls.connection.removeListener(_sayHowConnectionDoes);
    _live.status.removeListener(_onLiveStatus);
    rounds.dispose();
    timer.dispose();
    codeChecks.dispose();
    shareFrame.dispose();
    appCover.dispose();
    _ownCall.dispose();
    _secondTry?.cancel();
    channelPeople.dispose();
    counters.dispose();
    ownTimes.dispose();
    tournaments.dispose();
    decisions.dispose();
    incidents.dispose();
    aiLine.dispose();
    _talking.dispose();
    _connections.dispose();
    reports.dispose();
    pictures.dispose();
    events.dispose();
    gameNews.dispose();
    gameServers.dispose();
    emojiPictures.dispose();
    shelfPictures.dispose();
    banners.dispose();
    welcomes.dispose();
    typing.dispose();
    streamReactions.dispose();
    videos.dispose();
    predictions.dispose();
    _friends.dispose();
    _startAgain?.cancel();
    _askAgain?.cancel();
    _healthIsOver?.cancel();
    healthWarnings.dispose();
    _live.stop();
    for (final timer in [
      ..._loadLater.values,
      ..._loadMembersLater.values,
      ..._loadEmojiLater.values,
      ..._loadingSoon.values,
      ..._timeouts.values,
    ]) {
      timer.cancel();
    }
    for (final timeline in _open) {
      timeline.dispose();
    }
    unawaited(closeDirect(erases: false));
    for (final wait in _slowWaits.values) {
      wait.dispose();
    }
    for (final stream in [
      _arrivals,
      _chatRequests,
      _directNews,
      _pokes,
      _badgeChanges,
      _serverChanges,
      _reportUpdates,
      _liveStarts,
      _readyMatches,
      _eventNotices,
      _voteNotices,
      _reads,
      _taskNews,
      _deletions,
      _messageChanges,
      _lostChannels,
      _callMessages,
      _callConnections,
      _tableNews,
      _tableMisses,
      _callDisconnections,
      _watchMessages,
      _watchConnections,
      _presences,
      _notificationChanges,
      _settingsChanges,
      _whisperChanges,
      _nameChanges,
      _profileChanges,
      _reconnections,
    ]) {
      unawaited(stream.close());
    }
    _callDevices.dispose();
    _ended.complete();
    api.close();
    super.dispose();
  }
}

/// Carries the key messages of the call in one channel over the live connection.
class _CallKeyChannel implements KeyChannel {
  _CallKeyChannel(this._session, this._serverId, this.channelId);

  final Session _session;
  final String _serverId;

  @override
  final String channelId;

  @override
  Stream<Json> get messages => _session._callMessages.stream;

  @override
  Stream<void> get reconnections => _session._callConnections.stream;

  @override
  Stream<void> get disconnections => _session._callDisconnections.stream;

  @override
  bool get isConnected =>
      !_session._isPaused && _session.liveStatus.value.isConnected;

  @override
  void send(Json message) => _session._live.send(message);

  @override
  CallDevices get devices => _session._callDevices;

  @override
  String nameOf(String userId) => _session.nameOf(userId, serverId: _serverId);

  @override
  Stream<void> get nameChanges => _session._nameChanges.stream;

  @override
  DeviceTrust trustOf(String userId, String deviceKey) =>
      _session.knownDevices.trustOf(userId, deviceKey);

  @override
  WhisperAnswers get whisperAnswers => _session._whisperAnswers;

  @override
  bool acceptsWhispersFrom(String userId) =>
      _session.showsWhispers &&
      // Before the server has said it, it leaves out whoever is blocked.
      (_session.whisperChoices?.accepts(userId) ?? true);

  @override
  Stream<void> get whisperChanges => _session._whisperChanges.stream;

  @override
  Future<({String server, String token})> whisperAccess(
    String channelId,
  ) async {
    final grant = await _session.api.whisperTo(channelId);
    return (server: grant.url, token: grant.token);
  }
}

/// Carries everything about watching over the same connection. A person can watch without
/// being in a call.
class _WatchServer implements WatchServer {
  _WatchServer(this._session);

  final Session _session;
  Future<String>? _sessionId;

  @override
  Stream<Json> get messages => _session._watchMessages.stream;
  @override
  Stream<void> get reconnections => _session._watchConnections.stream;
  @override
  Stream<void> get presences => _session._presences.stream;
  @override
  Listenable get trustChanges => _session.knownDevices;
  @override
  void send(Json message) => _session._live.send(message);
  @override
  CallDevices get devices => _session._callDevices;

  @override
  Future<String> identity() async {
    final asked = _sessionId ??= _session.api.sessionId();
    try {
      return '${_session.account.id}:${await asked}';
    } catch (_) {
      // The next one may work.
      if (_sessionId == asked) _sessionId = null;
      rethrow;
    }
  }

  Map<String, LiveStream> _streams(String channelId) =>
      _session._liveStreams[_session._serverOf(channelId)]?[channelId] ??
      const {};

  Caller? _caller(String channelId, String userId) =>
      _session._calls[_session._serverOf(channelId)]?[channelId]?[userId];

  @override
  List<String> sharesOf(String channelId, String userId) => [
    ...{
      ...?_caller(channelId, userId)?.watchGroups,
      for (final stream in _streams(channelId).values)
        if (stream.userId == userId) stream.watchGroup,
    },
  ];
  @override
  List<String> terminalsOf(String channelId, String userId) =>
      _caller(channelId, userId)?.terminals ?? const [];
  @override
  Future<TerminalSocket?> connectTerminal(String groupId) async =>
      _session._connectTerminal?.call(groupId);
  @override
  Map<String, String> streamsIn(String channelId) => {
    for (final MapEntry(key: id, value: stream) in _streams(channelId).entries)
      id: stream.watchGroup,
  };
  @override
  bool isInCall(String channelId, String userId) =>
      _caller(channelId, userId) != null;
  @override
  DeviceTrust trustOf(String userId, String deviceKey) =>
      _session.knownDevices.trustOf(userId, deviceKey);
  @override
  String nameOf(String channelId, String userId) =>
      _session.nameOf(userId, serverId: _session._serverOf(channelId));

  @override
  Future<SharePlace?> askToWatch(String channelId) =>
      _session._askForPlace(() => _session.api.watchCall(channelId));
  @override
  Future<SharePlace?> askToSpeak(String channelId) =>
      _session._askForPlace(() => _session.api.speakToViewers(channelId));
}
