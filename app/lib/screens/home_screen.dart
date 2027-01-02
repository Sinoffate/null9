import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../games_in_common/games_in_common_view.dart';
import '../ai/ai_signs.dart';
import '../api/live_updates.dart';
import '../api/models.dart';
import '../away/away_question.dart';
import '../away/away_watch.dart';
import '../api/null9_api.dart';
import '../big_screen/big_parts.dart';
import '../big_screen/big_screen.dart';
import '../big_screen/pick.dart';
import '../big_screen/big_watch.dart' show isPlaying;
import '../call/card_decoding.dart';
import '../call/call_service.dart';
import '../call/watching.dart';
import '../files/attach_files.dart' show ScreenshotTaker;
import '../channel_copy/channel_copies.dart';
import '../channel_copy/save_copy_dialog.dart';
import '../call_signs/call_signs.dart';
import '../call_signs/knocks.dart';
import '../control/commands.dart';
import '../control/program_news.dart';
import '../control/programs.dart';
import '../direct/chat_view.dart';
import '../direct/direct_list.dart';
import '../direct/direct_messages.dart';
import '../direct/direct_parts.dart';
import '../direct/new_chat.dart';
import '../direct/own_devices.dart';
import '../events/event_page.dart';
import '../game_shelf/games_page.dart';
import '../game_shelf/shelves.dart' show GamesTab, ShelfPlace;
import '../events/event_parts.dart';
import '../events/events_view.dart';
import '../events/planned_event.dart';
import '../game_votes/vote_notice.dart';
import '../events/stream_plans.dart';
import '../files/file_list.dart';
import '../files/file_source.dart';
import '../files/line_link.dart';
import '../files/text_files.dart';
import '../files/text_page.dart';
import '../friends/friends_view.dart';
import '../guests/other_call.dart';
import '../headset/headset_buttons.dart';
import '../hotkeys/hotkey_choices.dart';
import '../counters/counters_scope.dart';
import '../hotkeys/hotkeys.dart';
import '../incidents/incident.dart';
import '../incidents/incident_card.dart';
import '../incidents/incidents_scope.dart';
import '../interfaces/app_interface.dart';
import '../interfaces/interface_frame.dart';
import '../interfaces/interface_host.dart';
import '../interfaces/scene_theme.dart';
import '../live_alerts/live_card.dart';
import '../notifications/app_notifications.dart';
import '../notifications/level_picker.dart';
import '../notifications/notice_text.dart';
import '../permissions/lockdown.dart';
import '../own_login/paused_cover.dart';
import '../permissions/ranks.dart';
import '../permissions/navigation.dart';
import '../permissions/server_settings.dart';
import '../badges/offer_notice.dart';
import '../badges/offer_window.dart';
import '../badges/offered_badges.dart';
import '../pokes/poked_window.dart';
import '../pokes/received_pokes.dart';
import '../profiles/profile_window.dart';
import '../quick_switcher/call_spots.dart';
import '../quick_switcher/places.dart';
import '../quick_switcher/quick_switcher.dart';
import '../quick_switcher/visited.dart';
import '../recording/recording_parts.dart';
import '../recording/recordings.dart';
import '../rounds/call_rounds.dart';
import '../rounds/ready_card.dart';
import '../screenshots/screenshots.dart';
import '../sleep_timer/sleep_parts.dart';
import '../sleep_timer/sleep_timer.dart';
import '../soundboard/soundboard.dart';
import '../soundboard/soundboard_card.dart';
import '../soundboard/soundboard_scope.dart';
import '../tasks/given_card.dart';
import '../tasks/task_news.dart';
import '../tasks/tasks_view.dart';
import '../status/own_menu.dart';
import '../sounds/tones.dart';
import '../start/start_parts.dart';
import '../start/starter.dart';
import '../state/app_model.dart';
import '../places/people_places.dart';
import '../state/call_volumes.dart';
import '../state/line_writer.dart';
import '../state/priority_speakers.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../state/timeline.dart';
import '../streamer_mode/streamer_mode.dart';
import '../stream_windows/stream_windows.dart';
import '../tabletop/call_table.dart';
import '../whiteboard/board_page.dart';
import '../whiteboard/call_board.dart';
import '../whiteboard/kept_board_list.dart';
import '../whiteboard/turned_board.dart';
import '../tabletop/dice.dart';
import '../tabletop/table_panel.dart';
import '../tabletop/table_parts.dart';
import '../teams/move_question.dart';
import '../teams/team_notes.dart';
import '../theme/backdrop.dart';
import '../theme/look.dart';
import '../terminal/terminals.dart';
import '../terminal/watched_terminal_view.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import '../tour/tour.dart';
import '../tour/tour_layer.dart';
import '../tournaments/events_tabs.dart';
import '../tournaments/match_notices.dart';
import '../stream_log/stream_summary.dart';
import '../stream_log/summary_page.dart';
import '../tournaments/tournaments.dart';
import '../ui/raise_window.dart';
import '../ui/phone_sheet.dart';
import '../ui/tray.dart';
import '../ui/tv.dart';
import '../call/cameras.dart';
import '../cameras/camera_choices.dart';
import '../cameras/camera_signs.dart';
import '../updates/update_checks.dart';
import '../voice_input/voice_settings.dart';
import '../type_to_talk/type_to_talk.dart';
import '../type_to_talk/type_to_talk_card.dart';
import '../voice_messages/voice_player.dart';
import '../voice_messages/voice_message_scope.dart';
import '../welcome/daily_message.dart';
import '../welcome/server_menu.dart';
import '../whispers/whisper_parts.dart';
import '../whispers/whispers.dart';
import '../guests/guest_mark.dart';
import 'bar_tab.dart';
import '../permissions/timeouts.dart' show minutesText;
import '../timer/call_timers.dart';
import '../timer/timer_sign.dart';
import 'beside.dart';
import 'call_bar.dart';
import '../voice_widgets/voice_widgets.dart';
import 'call_errors.dart';
import 'call_places.dart';
import 'channel_list.dart';
import 'channel_settings.dart';
import '../requests/requests_view.dart';
import 'join_call.dart';
import 'message_tile.dart' show timeOf;
import 'more_below.dart';
import 'page_header.dart';
import 'parts.dart';
import 'people_dialog.dart';
import 'people_sidebar.dart';
import 'kept_here.dart';
import 'pins_view.dart';
import '../decisions/decisions_scope.dart';
import '../decisions/decisions_view.dart';
import '../watch_together/start_video.dart';
import 'priority_parts.dart';
import 'server_dialogs.dart';
import 'search_view.dart';
import 'settings_view.dart';
import 'slow_mode.dart';
import 'temporary_channel.dart';
import 'stream_view.dart';
import 'streams_view.dart';
import 'watched_share_source.dart';
import 'threads_view.dart';
import 'timeline_view.dart';
import 'voice_pages.dart';
import 'verified_page.dart';
import 'voice_view.dart';
import 'watched_tiles.dart';
import 'watching_view.dart';
import 'share_viewers.dart';
import 'who_is_here.dart';

/// What takes the place of the channel.
enum _Pane {
  channel,
  streams,
  requests,
  threads,
  events,
  games,
  search,
  settings,
  server,
  watching,
  terminal,
  direct,
  friends,
  board,
}

/// Servers, channels and what is open in them.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.app,
    required this.session,
    required this.settings,
    required this.updates,
    required this.notifications,
    this.voiceWidgets,
  });

  final AppModel app;
  final Session session;
  final Settings settings;
  final UpdateChecks updates;
  final AppNotifications notifications;

  /// Null on a computer.
  final VoiceWidgets? voiceWidgets;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  /// On a phone, whether a channel is open instead of the list.
  bool _isChannelOpen = false;

  _Pane _pane = _Pane.channel;

  /// The page of the settings on screen. On a phone, null shows the list.
  SettingsPage? _settingsPage;

  /// What is open in the server's settings. On a phone, null shows the list.
  ServerPlace? _serverPlace;

  /// Whether it was opened from the list of channels, which stays then.
  bool _isTool = false;

  /// The stream on screen, as it was when it was opened. Null for the list of them.
  Message? _openedStream;

  /// The event that was opened, and its server. Null for the list of them.
  (String, String)? _openedEvent;

  /// How a stream of this person went, over the list of streams.
  StreamSummary? _openedSummary;

  /// The share that is large, of those that this person watches. Null for none of them.
  int? _watchedId;

  /// The private conversation on screen. Null for the list of all of them.
  DirectChat? _chat;

  /// The message to show in it, in place of the newest one.
  String? _chatTarget;

  /// Whether [_chat] was opened from the list of all of them.
  bool _isChatFromAll = false;

  /// Who can read [_chat], beside it or on a phone in its place.
  ChatSide _chatSide = ChatSide.none;

  Session get _session => widget.session;
  Watching get _watching => _session.calls.watching;

  var _keepsOn = false;

  /// A TV stays on for a stream, in every view. A call alone lets it go dark, because nobody
  /// looks at it.
  void _keepScreenOn() {
    final settings = widget.settings;
    if (!settings.isTv || !settings.triesLater) return;
    final isOn = _watching.state.value.watched.any(isPlaying);
    if (isOn == _keepsOn) return;
    _keepsOn = isOn;
    unawaited(keepScreenOn(isOn));
  }

  Hotkeys? get _hotkeys => widget.app.hotkeys;
  late final Starter _starter = widget.app.starter;

  late final StreamSubscription<Message> _fromNotifications;
  late final StreamSubscription<EventNotice> _fromEventNotices;
  late final StreamSubscription<VoteNotice> _fromVoteNotices;
  late final StreamSubscription<void> _fromHealth;
  late final StreamSubscription<DirectChat> _fromWindows;
  late final StreamSubscription<DirectChat> _fromChatNotices;
  late final StreamSubscription<ReadyMatch> _fromMatches;
  late final StreamSubscription<String> _fromLostChannels;
  late final StreamSubscription<ReadyMatch> _fromMatchNotices;

  /// A match that the person could play while others saw their screen.
  ReadyMatch? _heldMatch;

  /// The one that a note tells of now.
  ReadyMatch? _shownMatch;
  Timer? _matchGoes;
  late final StreamSubscription<LivePoke> _fromPokes;
  late final StreamSubscription<DiceRoll> _fromDice;
  late final StreamSubscription<void> _fromTurns;
  late final StreamSubscription<SignNews> _fromSigns;
  late final StreamSubscription<LiveUpdate> _fromReports;
  late final StreamSubscription<GivenTask> _fromTasks;
  late final StreamSubscription<RoundNews> _fromRounds;
  late final StreamSubscription<ToldIncident> _fromIncidents;
  late final StreamSubscription<TimerNews> _fromTimer;
  late final StreamSubscription<KnockNews> _fromKnocks;
  late final StreamSubscription<String> _toChannels;
  final _pokes = ReceivedPokes();
  bool _isPokedOpen = false;
  late final OfferedBadges _offers;

  /// The last one that came while the app ran.
  BadgeOffer? _newOffer;
  late final StreamSubscription<void> _fromOffers;
  late final StreamSubscription<HotkeyUse>? _fromHotkeys;
  late final StreamSubscription<void>? _fromHeldKeys;
  late final CallVolumes _volumes;
  late final PeoplePlaces _people;
  late final CallCameraChoices _cameraChoices;
  late final PrioritySpeakers _priority;
  late final Recordings _recordings;

  /// Null where copies of channels can't be saved.
  ChannelCopies? _copies;
  late final StreamSubscription<String> _fromCopies;
  late final Beside _beside;
  late final CallTable _table;

  late final CallBoard _callBoard;
  late final KeptBoardList _keptBoards;

  /// Whether the dice and turns are open. They show with the call only.
  bool _isTableOpen = false;

  /// Whether this person was told that it is their turn.
  bool _isMyTurn = false;

  late final VisitedPlaces _visited;
  late final _callSpots = OtherCall.maybeOf(context)?.home.spots ?? CallSpots();

  /// The quick switcher while it is open.
  QuickSwitcherRoute? _switcher;

  /// What the search looks for from the start, and how often that was set.
  var _searchWords = '';
  var _searches = 0;

  /// Null on a phone, which has no keys to hold.
  Whispers? _whispers;

  /// Null where Null9 can't play sounds into a call.
  Soundboard? _board;

  /// Null on a phone.
  Programs? get _programs => widget.app.programs;
  CommandRunner? _runner;
  StreamSubscription<ProgramDeed>? _fromPrograms;
  late final VoicePlayer _voicePlayer;
  late final _tour = Tour(widget.settings);
  bool _isBoardOpen = false;

  /// Null where typed lines can't go into a call.
  TypeToTalk? _talk;

  /// Only one of the two is open.
  bool _isTalkOpen = false;
  final _talkField = FocusNode(debugLabel: 'type to talk');
  late final SleepTimer _sleepTimer;
  late final StreamSubscription<SleepAnswer> _fromSleepNotice;

  /// Null where the system never says how long nobody has used it.
  AwayWatch? _away;
  var _isAsking = false;

  /// Whether the normal view is open for a moment, over the interface that the person chose.
  bool _isNormalForNow = false;

  /// The pause that the person knows of already.
  DateTime? _seenRest;

  /// The interface that could not be drawn. It is tried again once it is chosen again, and
  /// at the next start.
  AppInterface? _broken;

  /// Whether an edge bar was the last to be shown, so that the window may still be as narrow.
  bool _isEdgeBack = false;
  String _whyBroken = '';

  /// The channel whose pins, decisions, tasks or files were opened, and the thread that they
  /// cover.
  ({String channelId, Timeline? covers})? _pins;

  /// The tab that was used last in each channel.
  final Map<String, KeptTab> _keptTabs = {};

  /// The channels whose timeline someone closed. It is open at first, where there is room.
  final Set<String> _closedTimelines = {};

  /// The decision that someone went to.
  DecisionSpot? _decision;

  /// The task that is open in the list of tasks.
  String? _task;

  /// Whether what is kept in a channel has the room of the channel too.
  bool _isKeptWide = false;

  /// The text channel that was open last, by server.
  final Map<String, String> _lastText = {};

  /// Whether the window to pick a share is open.
  var _isPicking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _interfaceBefore = widget.settings.interface;
    widget.settings.addListener(_onSettings);
    _watchScreenshotKey();
    _fromNotifications = widget.notifications.opened.listen((message) {
      if (!mounted) return;
      // A dialog would cover it.
      Navigator.of(context).popUntil((route) => route.isFirst);
      _normally(() => unawaited(_openMessage(message)));
    });
    if (widget.voiceWidgets case final widgets?) {
      widgets.addListener(_onWidgetPress);
      _session.addListener(_onWidgetPress);
      WidgetsBinding.instance.addPostFrameCallback((_) => _onWidgetPress());
    }
    _fromHealth = widget.notifications.healthOpened.listen((_) {
      if (!mounted || !_session.mayOpen(const HealthPlace())) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      _openServer(const HealthPlace());
    });
    void showChat(DirectChat chat) {
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      _normally(() => _openChat(chat));
    }

    _fromWindows = _session.chatRequests.listen(showChat);
    _fromChatNotices = widget.notifications.openedChats.listen(showChat);
    _fromEventNotices = widget.notifications.openedEvents.listen(
      (notice) => _normally(() => _openNews(notice)),
    );
    _fromVoteNotices = widget.notifications.openedVotes.listen(
      (notice) => _normally(() => unawaited(_openVote(notice))),
    );
    _fromMatches = _session.readyMatches.listen(_onMatch);
    _fromLostChannels = _session.lostChannels.listen(_onLostChannel);
    _fromMatchNotices = widget.notifications.openedMatches.listen(
      (match) => _normally(() => _openMatch(match)),
    );
    _fromTasks = widget.notifications.openedTasks.listen((task) {
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      _normally(() => _openGiven(task));
    });
    _fromIncidents = widget.notifications.openedIncidents.listen((one) {
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      _normally(() => _openIncident(one));
    });
    _fromPokes = _session.pokes.listen(_onPoke);
    _fromReports = _session.reportUpdates.listen(_onReport);
    widget.notifications.liveNews.addListener(_onLiveNews);
    _fromRounds = _session.rounds.news.listen(_onRound);
    _fromTimer = _session.timer.news.listen(_onTimer);
    _pokes.isHeldBack = widget.app.streamerMode.holdsBack;
    _offers = OfferedBadges(_session, widget.settings, onNew: _onOffer)
      ..isHeldBack = widget.app.streamerMode.holdsBack
      ..addListener(_onOffers);
    _fromOffers = widget.notifications.badgeOpened.listen(_onOfferOpened);
    widget.app.streamerMode.addListener(_onStreamerMode);
    widget.app.headset?.actions = _headsetActions;
    _isChannelOpen = _starter.takeShow();
    _starter.addListener(_onStarter);
    _fromHotkeys = _hotkeys?.presses.listen(_onHotkey);
    _fromHeldKeys = _hotkeys?.holds.listen(
      (change) => _session.shareZoom.onKey(
        change,
        mayStart: widget.settings.triesLater,
      ),
    );
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
    _watching.state.addListener(_onWatching);
    _keepScreenOn();
    _watching.terminals.addListener(_onTerminals);
    _volumes = CallVolumes(
      _session.calls,
      widget.settings,
      state: _session.callState,
      canKeep: _session.canRemember,
    );
    _people = PeoplePlaces(
      _session.calls,
      widget.settings,
      server: () => _session.callServerId,
      state: _session.callState,
      canKeep: _session.canRemember,
    );
    _cameraChoices = CallCameraChoices(_session, widget.settings);
    _session.addListener(_onSession);
    _priority = PrioritySpeakers(_session, widget.settings);
    _recordings = Recordings(
      _session,
      widget.settings,
      files: widget.app.recordingFiles,
      playSound: widget.app.playRecordingSound,
      isInFront: () {
        final state = WidgetsBinding.instance.lifecycleState;
        return mounted &&
            _isInFront &&
            (state == null || state == AppLifecycleState.resumed);
      },
    );
    _recordings.stops.listen(_say);
    if (widget.app.copyPlaces case final places?) {
      _copies = ChannelCopies(
        api: _session.api,
        owner: '${_session.address} ${_session.account.id}',
        myName: () => _session.account.displayName,
        nameOf: (id, serverId) => _session.nameOf(id, serverId: serverId),
        places: places,
      )..ended.listen(_onCopyEnded);
    }
    _fromCopies = widget.notifications.copiesOpened.listen(_showCopy);
    _fromSigns = _session.signs.news.listen((news) {
      _say(news.words);
      if (news.hasSound) widget.app.sayHandUp?.call();
    });
    _fromKnocks = _session.knocks.news.listen(_onKnock);
    _toChannels = widget.notifications.openedChannels.listen(_showVoice);
    if (_hotkeys case final hotkeys?) {
      _whispers = Whispers(
        _session,
        widget.settings,
        hotkeys: hotkeys,
        playSound: _playNews,
      )..news.listen(_say);
    }
    if (_session.calls.canPlaySounds) {
      _board = Soundboard(
        calls: _session.calls,
        settings: widget.settings,
        player: widget.app.soundPlayer,
        speakerId: () => _session.voice.speakerForStreams,
        files: widget.app.soundFiles,
      );
      if (widget.app.speechMaker case final maker?) {
        _talk = TypeToTalk(
          calls: _session.calls,
          settings: widget.settings,
          maker: maker,
          player: widget.app.soundPlayer,
          speakerId: () => _session.voice.settings.speakerId,
          isSoundNext: () => _board?.playing != null,
        );
      }
    }
    _programs?.runner = _runner = CommandRunner(
      _session,
      _board,
      widget.settings,
    );
    _fromPrograms = _programs?.deeds.listen(_onDeed);
    _voicePlayer = VoicePlayer(
      calls: _session.calls,
      speakerId: () => _session.voice.settings.speakerId,
      settings: widget.settings,
      output: widget.app.voiceOutput,
    );
    _beside = Beside(_session, widget.settings);
    _table = CallTable(_session, switches: widget.settings)
      ..addListener(() {
        // The next call starts without it.
        if (!_table.isOn) _isTableOpen = false;
        if (_isMyTurn && !_table.isMyTurn) {
          _isMyTurn = false;
          unawaited(widget.notifications.myTurn(isIt: false));
        }
      });
    _callBoard = CallBoard(_session, widget.settings)..addListener(_onBoard);
    _keptBoards = KeptBoardList(_session, widget.settings);
    _fromDice = _table.fell.listen(_onDice);
    _fromTurns = _table.myTurns.listen((_) => _onMyTurn());
    _sleepTimer = SleepTimer(
      _session,
      widget.settings,
      clock: widget.app.now,
      keepAwake: widget.notifications.keepAwake,
    )..addListener(_onSleepTimer);
    _fromSleepNotice = widget.notifications.sleepAnswers.listen(
      (answer) => switch (answer) {
        SleepAnswer.stay => _sleepTimer.stay(),
        SleepAnswer.leave => _sleepTimer.leaveNow(),
      },
    );
    _session.addListener(_onTeams);
    _visited = VisitedPlaces(_session, widget.settings);
    if (widget.app.idleTime case final idleTime?) {
      _away = AwayWatch(
        session: _session,
        idleTime: idleTime,
        askStillThere: widget.app.askStillThere,
      )..addListener(_onAway);
    }
  }

  BigScreen? _bigBefore;

  /// Shows where the person wanted to start, unless they opened something else by now.
  void _onStarter() {
    if (!_starter.takeShow() || !mounted || _pane != _Pane.channel) return;
    _showChannel();
  }

  /// Shows the event that a notification was about.
  void _openNews(EventNotice notice) {
    if (!_goToServer(notice.serverId)) return;
    if (notice.streamId case final id?) {
      unawaited(_openStarted(id));
    } else if (notice.isOfStreaming) {
      _showStreams();
    } else {
      _showEvents(notice.eventId);
    }
  }

  /// Shows the message with the vote that a notification was about.
  Future<void> _openVote(VoteNotice notice) async {
    if (!_goToServer(notice.serverId)) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final message = await _session.api.message(notice.messageId);
      if (mounted) await _openMessage(message);
    } on ApiException catch (error) {
      if (messenger.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  /// Shows a stream that has started, or the others if it is gone.
  Future<void> _openStarted(String id) async {
    Message? stream;
    try {
      stream = await _session.streamWith(id);
    } on ApiException {
      // As above.
    }
    if (!mounted) return;
    stream == null ? _showStreams() : _openStream(stream);
  }

  /// Shows a server, and nothing in front of it. False if the person is no longer on it.
  bool _goToServer(String serverId) {
    if (!mounted || !_session.servers.any((server) => server.id == serverId)) {
      return false;
    }
    // A dialog would cover it.
    Navigator.of(context).popUntil((route) => route.isFirst);
    if (_session.serverId != serverId) _session.selectServer(serverId);
    return true;
  }

  /// Tells the person that they can play, unless they see it already.
  void _onMatch(ReadyMatch match) {
    if (!mounted) return;
    if (widget.app.streamerMode.holdsBack) {
      _heldMatch = match;
      return;
    }
    if (widget.notifications.store.settings.value.doNotDisturb) return;
    final isOpen =
        _pane == _Pane.events &&
        _session.serverId == match.serverId &&
        _session.tournaments.isOnTab &&
        _session.tournaments.openOn(match.serverId) == match.id;
    if (isOpen) return;
    _matchGoes?.cancel();
    _matchGoes = Timer(const Duration(seconds: 30), _hideMatch);
    setState(() => _shownMatch = match);
  }

  void _hideMatch() {
    _matchGoes?.cancel();
    if (mounted && _shownMatch != null) setState(() => _shownMatch = null);
  }

  /// It can be over by now.
  Future<void> _showHeld(ReadyMatch match) async {
    final now = await _session.stillReady(match);
    if (now != null) _onMatch(now);
  }

  void _onLostChannel(String channelId) {
    if (_heldMatch?.channelId == channelId) _heldMatch = null;
    if (_shownMatch?.channelId == channelId) _hideMatch();
  }

  /// Shows the tournament of a match.
  void _openMatch(ReadyMatch match) {
    _hideMatch();
    if (!_goToServer(match.serverId)) return;
    _session.tournaments.open(match.serverId, match.id);
    _showEvents();
  }

  /// Whether this person's camera was on when we last looked.
  bool _wasSeen = false;

  void _onSession() {
    // It stands in the same place.
    if (_session.thread != null) _isTableOpen = false;
    final isSeen = _session.isCameraOn;
    if (isSeen == _wasSeen) return;
    _wasSeen = isSeen;
    _say(isSeen ? 'Your camera is on' : 'Your camera is off');
  }

  void _onReport(LiveUpdate update) {
    if (update is! LiveReportHandled || !mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Your report was looked at.')));
  }

  /// For a screen reader.
  void _say(String words) {
    if (!mounted) return;
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        words,
        TextDirection.ltr,
      ),
    );
  }

  /// The sound plays by itself, and the call panel has the words.
  void _onDeed(ProgramDeed deed) {
    final words = deedInWords(deed, hidesName: widget.app.streamerMode.isOn);
    _say(words);
    // The panel is gone with the call, or there was none beside a stream.
    if (_session.callChannel != null && deed.command != Command.leave) return;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(words)));
  }

  /// Says it to a screen reader, as the cards themselves take no focus.
  void _onLiveNews() {
    final before = _liveCards;
    _liveCards = widget.notifications.liveNews.value;
    final news = _liveCards.lastOrNull;
    // The one before is the last again when a newer one closes.
    if (news == null || before.contains(news)) return;
    final LiveNews(:stream, :isNamed) = news;
    _say(isNamed ? '${news.title}. ${liveText(stream)}' : news.title);
  }

  List<LiveNews> _liveCards = const [];

  void _closeLive(LiveNews news, {required bool isSeen}) {
    widget.notifications.closeLive(news);
    if (isSeen) _session.sawStream(news.stream.message);
  }

  void _watchLive(LiveNews news) {
    widget.notifications.closeLive(news);
    Navigator.of(context).popUntil((route) => route.isFirst);
    final stream = news.stream.message;
    if (_isBig && _session.mayWatchIn(news.stream.channel)) {
      return _watchHere(stream.channelId, stream.authorId, streamId: stream.id);
    }
    // It may have ended since, and the person may only read its chat.
    final running = _session.streams.find(stream.id) ?? stream;
    if (running.streamEndedAt == null &&
        _session.mayWatchIn(news.stream.channel)) {
      _watchStream(running);
    }
    _normally(() => _openStream(running));
  }

  void _onKnock(KnockNews news) {
    if (!mounted) return;
    final telling = widget.app.streamerMode.knocks;
    final isNamed = telling == KnockTelling.everything;
    switch (news) {
      case SomeoneKnocks(:final knock):
        // Others may hear the sound and a screen reader too.
        if (telling == KnockTelling.nothing) return;
        _say(isNamed ? '${knock.name} knocks' : 'Someone knocks');
        widget.app.sayKnock?.call();
      case WasLetIn(:final channel, :final by):
        if (_session.channel?.id == channel.id && _isChannelOpen) {
          return _say('$by let you in');
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isNamed ? '$by let you in to ${channel.name}' : 'You were let in',
            ),
            action: SnackBarAction(
              label: 'Show',
              onPressed: () => _showVoice(channel.id),
            ),
          ),
        );
    }
  }

  /// Shows a voice channel of any server, and joins nothing.
  void _showVoice(String channelId) {
    final channel = _session.loadedChannel(channelId);
    final serverId = _session.serverIdOf(channelId);
    if (!mounted || channel == null || serverId == null) return;
    if (serverId != _session.serverId) _session.selectServer(serverId);
    _isNormalForNow = true;
    _open(channel);
  }

  void _onTimer(TimerNews news) {
    final timers = _session.timer;
    final plan = timers.timer!.plan;
    final mode = widget.app.streamerMode;
    // Others may hear a screen reader too.
    String safe(String text) =>
        mode.hidesDetails ? mode.withoutInvites(text) : text;
    _say(switch (news) {
      TimerNews.started =>
        '${timers.starter} started a timer, ${minutesText(plan.round.inMinutes)}'
            '${plan.rounds == 1 ? '' : ', ${plan.rounds} rounds'}',
      TimerNews.tenSecondsLeft => '10 seconds left',
      TimerNews.roundOver when plan.pause > Duration.zero => 'Break',
      TimerNews.roundOver ||
      TimerNews.pauseOver => safe(plan.titleOf(timers.moment.value!.number)),
      TimerNews.timeUp => 'Time is up',
      TimerNews.stopped => '${timers.stopper} stopped the timer',
    });
    final tone = switch (news) {
      TimerNews.roundOver || TimerNews.timeUp => Tone.timeUp,
      TimerNews.pauseOver => Tone.breakOver,
      _ => null,
    };
    if (tone != null && playsTimerSound(widget.settings)) {
      widget.app.playTimerSound?.call(tone);
    }
  }

  void _onRound(RoundNews news) {
    final rounds = _session.rounds;
    final key = _hotkeys?.labelOf(HotkeyAction.ready);
    _say(
      news == RoundNews.asked
          ? '${rounds.starter} asks if you are ready'
                '${key == null ? '' : '. Press $key to answer'}'
          : rounds.endInWords!,
    );
    final tone = switch (news) {
      RoundNews.asked => Tone.readyCheck,
      RoundNews.everyoneReady => Tone.everyoneReady,
      RoundNews.timeUp || RoundNews.stopped => null,
    };
    if (tone != null && playsReadySound(widget.settings)) {
      widget.app.playRoundSound?.call(tone);
    }
  }

  void _onPoke(LivePoke poke) {
    if (!mounted) return;
    _pokes.add(poke);
    // Others may hear a screen reader too.
    if (_pokes.isHeldBack) return;
    _say(
      [
        '${poke.name} poked you',
        if (poke.message.isNotEmpty) poke.message,
      ].join(': '),
    );
    _showPokes();
  }

  /// The window closes by itself when streamer mode turns on, and comes back after it.
  void _onStreamerMode() {
    _pokes.isHeldBack = widget.app.streamerMode.holdsBack;
    _offers.isHeldBack = widget.app.streamerMode.holdsBack;
    if (mounted) _showPokes();
    if (_shownMatch case final match? when _pokes.isHeldBack) {
      _heldMatch = match;
      _hideMatch();
    }
    if (_heldMatch case final match? when !_pokes.isHeldBack) {
      _heldMatch = null;
      unawaited(_showHeld(match));
    }
  }

  void _onOffer(BadgeOffer offer) {
    if (!mounted || _offers.isHeldBack) return;
    final title = offerTitle(_session, offer);
    _say(title);
    _newOffer = offer;
    unawaited(
      widget.notifications.badgeOffered(
        '$title on ${serverOfOffer(_session, offer)}',
      ),
    );
  }

  /// Takes the notification away once there is nothing left to say.
  void _onOffers() {
    final offer = _newOffer;
    if (offer == null || (_offers.isWaiting(offer) && !_offers.isSeen(offer))) {
      return;
    }
    _newOffer = null;
    widget.notifications.badgeSeen();
  }

  /// The person clicked the notification of a badge.
  void _onOfferOpened(void _) {
    final offer = _newOffer;
    if (!mounted || offer == null || _offers.isHeldBack) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    _openOffer(offer);
  }

  void _openOffer(BadgeOffer offer) {
    _offers.see(offer);
    unawaited(showOffer(context, _session, _offers, offer));
  }

  void _showPokes() {
    if (_isPokedOpen || _pokes.people.isEmpty) return;
    _isPokedOpen = true;
    unawaited(
      showPokedWindow(context, _session, _pokes).whenComplete(() {
        _isPokedOpen = false;
        if (!mounted || _pokes.isHeldBack) return;
        _pokes.clear();
        widget.notifications.pokesSeen();
      }),
    );
  }

  Future<void> _playNews(WhisperNews news) async {
    final choices = _session.voice.settings;
    if (!choices.sounds) return;
    await widget.app.soundPlayer?.play(switch (news) {
      WhisperNews.heard => whisperSound(),
      WhisperNews.nobodyHears => nobodyHearsSound(),
    }, speakerId: _session.voice.speakerForSounds);
  }

  /// Tells someone who does not look at Null9.
  void _onSleepTimer() {
    final left = _sleepTimer.left;
    widget.notifications.sleepTimer(
      secondsLeft: _sleepTimer.secondsLeft,
      leftAt: left == null || !mounted ? null : timeOf(context, left.at),
    );
  }

  void _onDice(DiceRoll roll) {
    _say(rollInWords(roll, _table.nameOf(roll.userId)));
    unawaited(_playAtTable(diceSound));
  }

  void _onMyTurn() {
    _isMyTurn = true;
    unawaited(widget.notifications.myTurn(isIt: true));
    unawaited(_playAtTable(yourTurnSound));
  }

  Future<void> _playAtTable(Int16List Function() sound) async {
    final choices = _session.voice.settings;
    if (!choices.sounds) return;
    await widget.app.soundPlayer?.play(
      sound(),
      speakerId: _session.voice.speakerForSounds,
    );
  }

  bool get _isTableShown => _isTableOpen && _table.isOn;

  void _openTable() {
    // A thread and what is kept stand in the same place.
    _session.closeThread();
    _showChannel();
    setState(() => _isTableOpen = true);
  }

  /// Shows the whiteboard of the call: on the call's page, or on a phone on its own.
  void _openBoard() {
    _callBoard.enlarge();
    _openCall();
    if (MediaQuery.sizeOf(context).width < phoneWidth) _show(_Pane.board);
  }

  void _onBoard() {
    if (_pane == _Pane.board && _callBoard.room == null) {
      _closePane();
    }
  }

  void _closeTable() => setState(() => _isTableOpen = false);

  Widget _tableView({required bool isPhone}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PageHeader(
        title: 'Dice and turns',
        detail: '',
        inset: context.palette.threadInset,
        onBack: isPhone ? _back : null,
        onClose: isPhone ? null : _closeTable,
        closeTooltip: 'Close dice and turns',
      ),
      Expanded(
        child: TablePanel(
          session: _session,
          table: _table,
          settings: widget.settings,
          isPhone: isPhone,
        ),
      ),
    ],
  );

  void _onAway() {
    final isAsking = _away!.secondsLeft != null;
    widget.notifications.stillThere(
      isAsking: isAsking,
      // Whoever holds a button to talk can't reach it on a dark phone.
      isHeard:
          _away!.maySpeak &&
          (_session.voice.settings.mode == VoiceMode.voiceActivation ||
              _session.calls.state.value.isMicrophoneOpen),
    );
    if (_isAsking || !isAsking) return;
    _isAsking = true;
    unawaited(
      showAwayQuestion(
        _inside.currentContext!,
        _away!,
      ).whenComplete(() => _isAsking = false),
    );
  }

  var _isAskedToMove = false;

  void _onTeams() {
    if (_isAskedToMove || _session.teams.question == null) return;
    _isAskedToMove = true;
    // Not in the middle of a build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _inside.currentContext;
      if (!mounted || context == null || _session.teams.question == null) {
        _isAskedToMove = false;
        return;
      }
      unawaited(
        showMoveQuestion(context, _session).whenComplete(() {
          _isAskedToMove = false;
          // There can be another question by now.
          if (mounted) _onTeams();
        }),
      );
    });
  }

  /// Below [CallPlaces], which the windows about a call need.
  final _inside = GlobalKey();

  final _sheet = PhoneSheet();

  @override
  void dispose() {
    if (_bigBefore?.home == _bigHome) _bigBefore!.home = null;
    if (_otherCall?.home.bar == _callBelowPass) _otherCall?.home.bar = null;
    WidgetsBinding.instance.removeObserver(this);
    widget.settings.removeListener(_onSettings);
    _session.removeListener(_onTeams);
    _watching.state.removeListener(_onWatching);
    if (_keepsOn) unawaited(keepScreenOn(false));
    _watching.terminals.removeListener(_onTerminals);
    _sheet.dispose();
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    if (widget.app.headset case final headset?
        when identical(headset.actions, _headsetActions)) {
      headset.actions = null;
    }
    unawaited(_fromHotkeys?.cancel());
    unawaited(_fromHeldKeys?.cancel());
    unawaited(_fromNotifications.cancel());
    unawaited(_fromEventNotices.cancel());
    unawaited(_fromVoteNotices.cancel());
    unawaited(_fromHealth.cancel());
    unawaited(_fromWindows.cancel());
    unawaited(_fromChatNotices.cancel());
    unawaited(_fromMatches.cancel());
    unawaited(_fromLostChannels.cancel());
    unawaited(_fromMatchNotices.cancel());
    _matchGoes?.cancel();
    unawaited(_fromPokes.cancel());
    unawaited(_fromDice.cancel());
    unawaited(_fromTurns.cancel());
    unawaited(_fromReports.cancel());
    unawaited(_fromTasks.cancel());
    unawaited(_fromIncidents.cancel());
    widget.notifications.liveNews.removeListener(_onLiveNews);
    unawaited(_fromSigns.cancel());
    unawaited(_fromRounds.cancel());
    unawaited(_fromTimer.cancel());
    unawaited(_fromKnocks.cancel());
    unawaited(_toChannels.cancel());
    widget.app.streamerMode.removeListener(_onStreamerMode);
    _starter.removeListener(_onStarter);
    _pokes.dispose();
    unawaited(_fromOffers.cancel());
    _offers.dispose();
    _away?.dispose();
    unawaited(_fromSleepNotice.cancel());
    _sleepTimer.dispose();
    _volumes.dispose();
    _people.dispose();
    _session
      ..removeListener(_onSession)
      ..removeListener(_onWidgetPress);
    widget.voiceWidgets?.removeListener(_onWidgetPress);
    _cameraChoices.dispose();
    _priority.dispose();
    _recordings.dispose();
    _hotkeys?.takesScreenshots = false;
    _screenshots?.dispose();
    unawaited(_fromCopies.cancel());
    _copies?.dispose();
    _whispers?.dispose();
    _talk?.dispose();
    _talkField.dispose();
    // Another session may have put its own there.
    if (_programs?.runner == _runner) _programs?.runner = null;
    unawaited(_fromPrograms?.cancel());
    _board?.dispose();
    _voicePlayer.dispose();
    _tour.dispose();
    _beside.dispose();
    _table.dispose();
    _callBoard.dispose();
    _keptBoards.dispose();
    _visited.dispose();
    // Nobody who signed out may still look through it. The navigator can't change right now.
    if (_switcher case final switcher?) {
      scheduleMicrotask(() {
        if (switcher.isActive) switcher.navigator?.removeRoute(switcher);
      });
    }
    super.dispose();
  }

  void _onCopyEnded(ChannelCopy copy) {
    final state = WidgetsBinding.instance.lifecycleState;
    final isSeen =
        _copies!.shown.contains(copy.channelId) &&
        (state == null || state == AppLifecycleState.resumed);
    if (!isSeen) {
      unawaited(widget.notifications.copyEnded(copy));
    }
  }

  void _showCopy(String channelId) {
    final copies = _copies;
    final channel = _session.channelOf(channelId);
    if (!mounted ||
        copies?.of(channelId) == null ||
        copies!.shown.contains(channelId) ||
        channel == null) {
      return;
    }
    Navigator.of(context).popUntil((route) => route.isFirst);
    unawaited(showSaveCopy(context, _session, copies, channel));
  }

  String? _interfaceBefore;

  /// Its key does something only for those who try what comes later.
  void _watchScreenshotKey() => _hotkeys?.takesScreenshots =
      widget.settings.triesLater && widget.app.screenCamera != null;

  Screenshots? _screenshots;

  /// How long the system may need to take a closed menu off the screen.
  static const _menuGone = Duration(milliseconds: 200);

  /// The same without a key, from the menu beside a message. Null where nothing can be taken.
  VoidCallback? get _screenshotFromMenu =>
      widget.settings.triesLater &&
          widget.app.screenCamera != null &&
          (StreamWindows.maybeOf(context)?.isSupported ?? false)
      ? _afterMenu
      : null;

  void _afterMenu() => unawaited(
    Future<void>.delayed(_menuGone).then((_) {
      if (mounted) return _takeScreenshot();
    }),
  );

  Future<void> _takeScreenshot() async {
    final camera = widget.app.screenCamera;
    final windows = StreamWindows.maybeOf(context);
    if (!widget.settings.triesLater ||
        camera == null ||
        windows == null ||
        !windows.isSupported) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    try {
      await (_screenshots ??= Screenshots(
        session: _session,
        settings: widget.settings,
        windows: windows,
        camera: camera,
        isInChat: () => _pane == _Pane.direct,
      )).take();
    } on PlatformException {
      messenger.showSnackBar(
        const SnackBar(content: Text("The window couldn't be opened")),
      );
    }
  }

  void _onSettings() {
    _watchScreenshotKey();
    _session.lookForEvents();
    if (_pane == _Pane.events && !_session.hasEventsPage ||
        _pane == _Pane.games && _session.gamesPage == null) {
      setState(() => _pane = _Pane.channel);
    }
    // The switch for it can change at any time.
    _session.rounds.refresh();
    _session.timer.refresh();
    final chosen = widget.settings.interface;
    if (chosen == _interfaceBefore) return;
    _interfaceBefore = chosen;
    _broken = null;
    _isNormalForNow = false;
  }

  /// The last share is closed, so there is something else to look at again.
  void _onWatching() {
    if (_session.isCallElsewhere) return;
    _keepScreenOn();
    final hasSome = _watching.state.value.watched.isNotEmpty;
    if (_pane == _Pane.watching) {
      setState(() => _pane = hasSome ? _Pane.watching : _Pane.channel);
    } else if (_shownStream case final stream?) {
      _watching.prefer(watchedStream(_session, stream.id));
    }
  }

  late final BigHome _bigHome = _BigHome(this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bigBefore = _big?..home = _bigHome;
    _otherCall = OtherCall.maybeOf(context);
    _otherCall?.home.bar = _callBelowPass;
    // Also when a dialog in front of this closes.
    unawaited(_recordings.confirmSeen());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _onSleepTimer();
    if (state != AppLifecycleState.resumed) return;
    _session.tryNow();
    unawaited(_recordings.confirmSeen());
  }

  /// Before the text field that has the focus, or it would take the key.
  KeyEventResult _onKey(KeyEvent event) {
    final held = HardwareKeyboard.instance.physicalKeysPressed;
    final onlyInCall = _watching.terminals.own?.hasKeyboard ?? false;
    return _hotkeys?.pressInWindow(event, held, onlyInCall: onlyInCall) ?? false
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  static const _worksWithoutCall = <HotkeyUse>{
    // For a stream of this session, which needs no call.
    HotkeyAction.cover,
    HotkeyAction.skipMessage,
    HotkeyAction.readAloud,
    HotkeyAction.nextChannel,
    HotkeyAction.previousChannel,
    HotkeyAction.search,
  };

  /// Kept, so that a newer screen's are not taken away.
  late final HeadsetActions _headsetActions = (
    mute: () => _callActions.mute,
    leave: () => _callActions.leave(),
  );

  CallActions get _callActions =>
      CallActions(context, _session, widget.settings, _priority);

  /// Does what the button for [action] does, with the same limits.
  void _onHotkey(HotkeyUse use) {
    // Has nothing to do with a call.
    if (use case final CounterHotkey hotkey) {
      unawaited(_count(hotkey));
      return;
    }
    // The call is on the page for guests, which has the buttons for it.
    if (_session.isCallElsewhere && !_worksWithoutCall.contains(use)) return;
    final call = CallActions(
      _inside.currentContext ?? context,
      _session,
      widget.settings,
      _priority,
    );
    if (use case SoundHotkey(:final soundId)) {
      final sound = _board?.find(soundId);
      if (sound != null) unawaited(call.playOn(_board!)?.call(sound));
      return;
    }
    // The run timer hears about its own.
    if (use is RunHotkey) return;
    switch (use as HotkeyAction) {
      case HotkeyAction.talk:
        // Held, so the microphone choices watch it.
        break;
      case HotkeyAction.mute:
        unawaited(call.mute?.call());
      case HotkeyAction.deafen:
        unawaited(call.deafen?.call());
      case HotkeyAction.leave:
        unawaited(call.leave());
      case HotkeyAction.share:
        if (call.stopSharing case final stop?) {
          unawaited(stop());
        } else if (call.share case final share?) {
          unawaited(_pick(share));
        }
      case HotkeyAction.cover:
        unawaited(call.toggleCover?.call());
      case HotkeyAction.zoom:
        // Held too.
        break;
      case HotkeyAction.camera:
        if (call.stopCamera case final stop?) {
          unawaited(stop());
        } else if (call.camera case final camera?) {
          unawaited(_pick(camera));
        }
      case HotkeyAction.terminal:
        // It never goes on with it, because that takes a look at what others would see.
        _watching.terminals.own?.pause();
      case HotkeyAction.priority:
        unawaited(call.priority?.call());
      case HotkeyAction.screenshot:
        unawaited(_takeScreenshot());
      case HotkeyAction.hand:
        unawaited(call.hand?.call());
      case HotkeyAction.rest:
        unawaited(call.rest?.call());
      case HotkeyAction.stopSound:
        unawaited(_board?.stop());
      case HotkeyAction.typeToTalk:
        if (!_isBig && _isInFront && _session.callChannel != null) {
          _typeToTalk?.call(toggles: false);
        }
      case HotkeyAction.skipMessage:
        widget.notifications.readAloud?.skip();
      case HotkeyAction.readAloud:
        widget.notifications.readAloud?.toggle();
      case HotkeyAction.ready:
        // It never takes the answer back, because nobody sees that behind a game.
        if (_session.rounds.isWaitingForMe) {
          unawaited(
            doInRound(context, () => _session.rounds.say(isReady: true)),
          );
        }
      case HotkeyAction.soundboard:
        if (!_isBig && _isInFront && _session.callChannel != null) {
          _toggleBoard();
        }
      case HotkeyAction.nextChannel:
        _openNeighbour(1);
      case HotkeyAction.previousChannel:
        _openNeighbour(-1);
      case HotkeyAction.search:
        if (_switcher case final switcher?) {
          if (switcher.isCurrent) Navigator.of(context).pop();
        } else if (_isInFront && _session.servers.isNotEmpty) {
          _normally(() => _search(isQuick: true));
        }
    }
  }

  /// Says by ear what came of it, because the person may be in a game.
  Future<void> _count(CounterHotkey hotkey) async {
    var worked = _session.liveStatus.value.isConnected;
    if (worked) {
      try {
        await _session.counters.count(hotkey.counterId, hotkey.step);
      } on ApiException {
        worked = false;
      }
    }
    widget.app.counted?.call(worked: worked);
  }

  /// Not behind a dialog, where nobody would see what changed.
  bool get _isInFront => ModalRoute.of(context)!.isCurrent;

  Future<void> _pick(Future<void> Function() share) async {
    unawaited(raiseWindow());
    if (_isPicking) return;
    _isPicking = true;
    try {
      await share();
    } finally {
      _isPicking = false;
    }
  }

  /// Opens the channel [step] places further down the list, and goes round at its ends.
  void _openNeighbour(int step) {
    final server = _session.server;
    if (!_isInFront || server == null || _isBig) return;
    // The list of channels is not there, and changes in progress would be lost.
    if (_pane == _Pane.settings || _pane == _Pane.server) return;
    final channels = [
      for (final section in channelSections(_session, server))
        ...section.channels,
    ];
    if (channels.isEmpty) return;
    final open = channels.indexWhere(
      (channel) => channel.id == _session.channel?.id,
    );
    _open(channels[open < 0 ? 0 : (open + step) % channels.length]);
  }

  void _show(_Pane pane) => setState(() => _pane = pane);

  /// Opens the quick switcher if [isQuick], for those who have it, and else the search for
  /// messages.
  void _search({required bool isQuick}) {
    if (isQuick && widget.settings.triesLater) {
      unawaited(_openSwitcher());
    } else if (_session.server != null) {
      _searchFor('');
    }
  }

  void _searchFor(String words) => setState(() {
    if (words.isNotEmpty || _searchWords.isNotEmpty) _searches++;
    _searchWords = words;
    _pane = _Pane.search;
  });

  /// Null without a switcher, and for someone who took its key away.
  String? get _switcherKey => widget.settings.triesLater
      ? _hotkeys?.choices[HotkeyAction.search]?.label
      : null;

  Future<void> _openSwitcher() async {
    if (_switcher != null || _session.servers.isEmpty) return;
    // An edge bar has no room for it.
    final leavesBar =
        !_isNormalForNow &&
        (chosenInterface(widget.settings)?.isEdgeBar ?? false);
    if (leavesBar) setState(() => _isNormalForNow = true);
    final switcher = _switcher = QuickSwitcherRoute(
      session: _session,
      visited: _visited,
      levels: () => widget.notifications.store.settings.value,
      spots: _callSpots,
      openChat: _pane == _Pane.direct ? _chat : null,
    );
    final choice = await Navigator.of(context).push(switcher);
    _switcher = null;
    if (!mounted) return;
    switch (choice) {
      case null:
        if (leavesBar) setState(() => _isNormalForNow = false);
      case SearchFor(:final words):
        if (_session.server != null) _searchFor(words);
      case JoinPlace(:final place):
        await _goToChannel(place, joins: true);
      case OpenPlace(:final ChannelPlace place):
        await _goToChannel(place, joins: false);
      case OpenPlace(place: final StreamPlace place):
        _goToStream(place.stream);
      case OpenPlace(place: final PersonPlace place):
        _visited.add(place.key);
        if (opensChat(_session, place.person.id, place.chat)) {
          _openChat(_session.readyDirect!.chatWith(place.person.id));
          return;
        }
        if (!_goToServer(place.serverId)) return;
        await showProfile(context, place.person.id);
      case OpenPlace(place: final ChatPlace place):
        _visited.add(place.key);
        _openChat(place.chat);
    }
  }

  /// Joins only if the person may, and always asks before that ends a share.
  Future<void> _goToChannel(ChannelPlace place, {required bool joins}) async {
    final channel = _session.loadedChannel(place.channel.id);
    if (channel == null) return;
    final joinsNow = joins && _session.canJoin(channel);
    if (joinsNow) {
      if (!await joinCall(context, _session, channel) || !mounted) return;
    }
    if (!_goToServer(place.serverId)) return;
    // The interfaces show who is in a call, but no channel that nobody joined and no button
    // to hold.
    final voice = _session.voice;
    if (channel.kind == ChannelKind.voice &&
        (!joinsNow ||
            voice.usesButton && voice.settings.mode == VoiceMode.pushToTalk)) {
      _isNormalForNow = true;
    }
    _open(channel);
  }

  /// Watches it if the person may. That opens no microphone.
  void _goToStream(Message stream) {
    final channel = _session.loadedChannel(stream.channelId);
    if (channel == null) return;
    if (stream.authorId != _session.account.id &&
        _session.mayWatchIn(channel) &&
        _watching.canWatchStream(channel.id, stream.id)) {
      _watchStream(stream);
    }
    _openStream(stream);
  }

  void _showChannel({bool keepsPins = false}) => setState(() {
    _isChannelOpen = true;
    _pane = _Pane.channel;
    _isTableOpen = false;
    if (!keepsPins) _pins = null;
  });

  bool get _hasPins =>
      widget.settings.triesNext && (_session.server?.hasPins ?? false);

  bool _keeps(Channel channel) => _tabsOf(channel).isNotEmpty;

  bool get _hasFiles =>
      widget.settings.triesLater && (_session.server?.hasSharedList ?? false);

  /// The tabs of what is kept in [channel], as far as this person can see it.
  List<KeptTab> _tabsOf(Channel channel) => [
    ..._tabsWithoutCounters(channel),
    if (_session.hasCountersIn(channel.id) &&
        // While it is open, it stays although the last one was removed.
        (_pins?.channelId == channel.id &&
                _keptTabs[channel.id] == KeptTab.counters ||
            _hasCounters(channel)))
      KeptTab.counters,
  ];

  List<KeptTab> _tabsWithoutCounters(Channel channel) =>
      channel.kind == ChannelKind.voice
      ? [if (_keptBoards.of(channel.id).isNotEmpty) KeptTab.boards]
      : [
          if (_session.incidentOf(channel) != null) KeptTab.timeline,
          if (_hasPins) KeptTab.pins,
          // It stays while it is open, although the last one was taken off.
          if (_session.showsDecisions &&
              (!(_hasPins || _hasFiles) ||
                  _keptTabs[channel.id] == KeptTab.decisions ||
                  _hasDecisions(channel)))
            KeptTab.decisions,
          if (_session.hasTasks(channel) &&
              (_keptTabs[channel.id] == KeptTab.tasks || _hasTasks(channel)))
            KeptTab.tasks,
          if (_hasFiles) KeptTab.files,
        ];

  /// As far as the app knows.
  bool _hasDecisions(Channel channel) =>
      _session.decisions.lists[channel.id]?.decisions.isNotEmpty ?? false;

  bool _hasTasks(Channel channel) =>
      _session.tasks.of(channel.id)?.isUsed ?? false;

  /// The timeline of what is broken stands beside its channel until someone closes it.
  ({String channelId, Timeline? covers})? get _openTimeline {
    final channel = _session.channel;
    if (channel == null ||
        !_session.hasRoomForThread ||
        _isTableShown ||
        _closedTimelines.contains(channel.id)) {
      return null;
    }
    final incident = _session.incidentOf(channel);
    return incident == null || incident.isOver
        ? null
        : (channelId: channel.id, covers: null);
  }

  bool _hasCounters(Channel channel) =>
      _session.counters.of(channel.id)?.isNotEmpty ?? false;

  /// The channel whose pins, decisions, tasks, files or counters are on screen. A thread that was
  /// opened after them comes first.
  Channel? get _pinsChannel {
    if (_pane != _Pane.channel) return null;
    final thread = _session.thread;
    final pins = _pins ?? (thread == null ? _openTimeline : null);
    if (pins == null) return null;
    if (thread != null && thread != pins.covers) return null;
    return [
      ?_session.channel,
      ?_beside.channel,
    ].where((one) => one.id == pins.channelId && _keeps(one)).firstOrNull;
  }

  /// Whether pins, a thread or the dice stand beside the channel, or in its place.
  bool get _hasSide =>
      _session.thread != null || _pinsChannel != null || _isTableShown;

  void _closePins() => setState(() {
    if (_pinsChannel?.id case final id?) _closedTimelines.add(id);
    _pins = null;
    _isKeptWide = false;
  });

  /// Opens what is kept in [channel], at [tab] or at the one that was used last.
  void _showKept(Channel channel, {KeptTab? tab}) => setState(() {
    final isGone = switch (_keptTabs[channel.id]) {
      KeptTab.decisions =>
        !_hasDecisions(channel) && _session.decisions.lists[channel.id] != null,
      KeptTab.tasks => !_hasTasks(channel),
      KeptTab.counters => !_hasCounters(channel),
      _ => false,
    };
    if (tab != null) {
      _keptTabs[channel.id] = tab;
    } else if (isGone) {
      _keptTabs.remove(channel.id);
    }
    if (channel.kind == ChannelKind.voice) unawaited(_keptBoards.load());
    _task = null;
    _isTableOpen = false;
    _closedTimelines.remove(channel.id);
    _pins = (channelId: channel.id, covers: _session.thread);
    // Otherwise the tab would be gone once the last thing in it is.
    if (_tabsOf(channel).firstOrNull case final first?) {
      _keptTabs[channel.id] ??= first;
    }
  });

  void _showTimeline(Channel channel) {
    if (![_session.channel?.id, _beside.channel?.id].contains(channel.id)) {
      _open(channel);
    }
    _showKept(channel, tab: KeptTab.timeline);
  }

  void _showPins(Channel channel) => _showKept(channel, tab: KeptTab.pins);

  void _showDecisions(Channel channel, {String? id}) {
    _decision = id == null ? null : DecisionSpot(id);
    _showKept(channel, tab: KeptTab.decisions);
  }

  void _showTasks(Channel channel, {String? taskId}) {
    if (![_session.channel?.id, _beside.channel?.id].contains(channel.id)) {
      _open(channel);
    }
    _showKept(channel, tab: KeptTab.tasks);
    _showTask(taskId);
  }

  void _showCounters(Channel channel) {
    if (![_session.channel?.id, _beside.channel?.id].contains(channel.id)) {
      _open(channel);
    }
    _showKept(channel, tab: KeptTab.counters);
  }

  /// Shows a task that someone gave this person, on whichever server it is.
  void _openGiven(GivenTask task) {
    widget.notifications.taskNews?.opened(task.id);
    if (!_session.goToChannel(task.channelId)) return;
    _showChannel();
    _showTasks(_session.channel!, taskId: task.id);
  }

  /// Shows the channel for something that broke, on whichever server it is.
  void _openIncident(ToldIncident incident) {
    widget.notifications.incidentNews?.opened(incident.id);
    if (_session.goToChannel(incident.channelId)) _showChannel();
  }

  /// The call about something that broke, if this person can join it.
  Channel? _callAbout(ToldIncident incident) {
    final text = _session.loadedChannel(incident.channelId);
    final id = text?.incident?.voiceChannelId;
    final voice = id == null ? null : _session.loadedChannel(id);
    return voice != null && _session.mayTalkIn(voice) ? voice : null;
  }

  /// Joins the call, and shows the channel where people write about it.
  Future<void> _joinIncident(ToldIncident incident) async {
    final voice = _callAbout(incident);
    if (voice == null) return;
    if (voice.id != _session.callChannel?.id &&
        !await joinCall(context, _session, voice)) {
      return;
    }
    if (mounted) _normally(() => _openIncident(incident));
  }

  void _showTask(String? taskId) => setState(() => _task = taskId);

  void _openPinned(Message message) {
    final staysBeside = _session.hasRoomForThread && !_isKeptWide;
    _isKeptWide = false;
    // The thread of a reply comes in front of the pins.
    _pins = staysBeside ? (channelId: message.channelId, covers: null) : null;
    unawaited(_openMessage(message, keepsPins: staysBeside));
  }

  /// What a click on [channel] in the list does.
  Future<void> _choose(Channel channel) async {
    if (_session.canJoin(channel)) {
      if (!await joinCall(context, _session, channel) || !mounted) return;
    }
    _open(channel);
  }

  /// Does what someone pressed on the home screen of their phone. It waits until the app
  /// knows what is going on, so this looks again with every change.
  void _onWidgetPress() {
    final widgets = widget.voiceWidgets!;
    final press = widgets.press;
    if (press == null || !mounted) return;
    final channel = switch (press) {
      OpenNotifications() => null,
      JoinFromWidget(:final serverId, :final channelId) => () {
        if (!_session.isLive || _session.loadedServer(serverId) == null) {
          return null;
        }
        return _session.loadedChannel(channelId);
      }(),
    };
    if (press is JoinFromWidget && channel == null) return;
    widgets.pressDone();
    // A dialog would cover it.
    Navigator.of(context).popUntil((route) => route.isFirst);
    if (press is JoinFromWidget) {
      if (_session.serverId != press.serverId) {
        _session.selectServer(press.serverId);
      }
      unawaited(_choose(channel!));
    } else {
      _showSettings(notificationsPage);
    }
  }

  void _goBackToCall() {
    unawaited(_session.goBack());
    _showChannel();
  }

  /// Shows [channel], and joins nothing.
  void _open(Channel channel) {
    _session.selectChannel(channel.id);
    _showChannel();
  }

  void _openCall() {
    if (_big?.view case final view?) return view.openCall();
    _isNormalForNow = true;
    _session.showCall();
    _showChannel();
  }

  void _watch(String channelId, String userId) {
    _watchHere(channelId, userId);
    _show(_Pane.watching);
  }

  /// Watches without going to the page for it.
  void _watchHere(String channelId, String userId, {String? streamId}) {
    bool isIt(WatchedShare one) =>
        one.channelId == channelId &&
        one.userId == userId &&
        (streamId == null || one.streamId == streamId) &&
        one.phase != WatchPhase.ended;
    if (_big?.view case final view?) return view.watch(channelId, userId);
    // Another one comes beside those that are open.
    if (_watching.state.value.watched.where(isIt).firstOrNull
        case final share?) {
      _enlarge(share);
    } else {
      _watching.watch(channelId, userId, streamId: streamId);
    }
  }

  /// Whose terminal is on screen, by the ids of the channel and the person.
  (String, String)? _terminalOf;

  /// Also one that ended, until the person puts it away.
  OpenTerminal? get _shownTerminal => _watching.terminals.watched
      .where((one) => (one.channelId, one.userId) == _terminalOf)
      .firstOrNull;

  void _watchTerminal(String channelId, String userId) {
    _watching.terminals.watch(channelId, userId);
    _terminalOf = (channelId, userId);
    _show(_Pane.terminal);
  }

  void _onTerminals() {
    if (_pane != _Pane.terminal) return;
    setState(() {
      if (_shownTerminal == null) _pane = _Pane.channel;
    });
  }

  void _openWatched() {
    if (_big?.view case final view?) return view.openWatching();
    _enlarge(null);
    _show(_Pane.watching);
  }

  /// Makes [share] large, or shows all at the same size.
  void _enlarge(WatchedShare? share) {
    setState(() => _watchedId = share?.id);
    _watching.prefer(share);
  }

  /// The only share on screen, or the large one. Null while it shows something else, or
  /// all of them.
  WatchedShare? get _shownShare {
    if (_pane != _Pane.watching) return null;
    final all = _watching.state.value.watched;
    return all.where((one) => one.id == _watchedId).firstOrNull ??
        all.singleOrNull;
  }

  /// Shows which games the person has in common with [people].
  void _findGame(Iterable<String> people) => setState(() {
    _pane = _Pane.games;
    _players = [...people];
    _session.shelves.tab = GamesTab.inCommon;
  });

  /// Shows the page "Games", with [gameId] open on the shelf if there is one.
  void _showGames([String? gameId, String? sectionId]) {
    // The line for the page also leads back from a game to the list.
    if (gameId == null && _isGameOpen) {
      return unawaited(_session.shelves.back(_session.serverId!));
    }
    setState(() {
      _pane = _Pane.games;
      _players = [
        if (_session.callChannel case final channel?)
          ..._session.callers(channel.id).keys,
      ];
    });
    if (gameId == null) return;
    _session.shelves.open(
      _session.serverId!,
      ShelfPlace(gameId, sectionId: sectionId),
    );
  }

  /// Whether a game is open on the page "Games", which then has a way back to the list.
  bool get _isGameOpen =>
      _pane == _Pane.games &&
      _session.serverId != null &&
      _session.shelves.openOn(_session.serverId) != null &&
      _session.gamesTab == GamesTab.shelf;

  /// Whom the page of games in common starts with.
  List<String> _players = const [];

  /// Whether there is anything to show about private conversations.
  bool get _hasDirect => switch (_session.direct?.access) {
    null || DirectAccess.loading || DirectAccess.notOnServer => false,
    _ => true,
  };

  void _openChat(DirectChat chat, {String? target, bool isFromAll = false}) =>
      setState(() {
        if (chat != _chat) _chatSide = ChatSide.none;
        _pane = _Pane.direct;
        _chat = chat;
        _chatTarget = target;
        _isChatFromAll = isFromAll;
      });

  void _openAllChats() => setState(() {
    _pane = _Pane.direct;
    _chat = null;
  });

  void _newChat() => unawaited(showNewChat(context, _session));

  void _openFriends() => _show(_Pane.friends);

  /// Friends and private conversations, above the channels.
  Widget? _privateSection() {
    final friends = _session.friends;
    final direct = _directSection();
    if (friends == null) return direct;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FriendsRow(
          friends: friends,
          isOpen: _pane == _Pane.friends,
          onTap: _openFriends,
        ),
        ?direct,
      ],
    );
  }

  Widget? _directSection() => switch (_session.direct) {
    final direct? => DirectSection(
      session: _session,
      settings: widget.settings,
      direct: direct,
      open: _pane == _Pane.direct ? _chat : null,
      isAllOpen: _pane == _Pane.direct && _chat == null,
      onChat: _openChat,
      onAll: _openAllChats,
      onNew: _newChat,
    ),
    null => null,
  };

  /// A private conversation, or the list of all of them.
  Widget _directView(DirectMessages direct, {required bool isPhone}) =>
      ListenableBuilder(
        listenable: direct,
        builder: (context, _) {
          final chat = _chat;
          final isReady = direct.access == DirectAccess.ready;
          if (chat != null && isReady) {
            return ChatView(
              key: ValueKey(chat.key),
              session: _session,
              chat: chat,
              target: _chatTarget,
              side: _chatSide,
              onSide: (side) => setState(() => _chatSide = side),
              onBack: isPhone ? _back : null,
              onGone: _openAllChats,
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PageHeader(
                title: isReady ? 'All conversations' : 'Direct messages',
                detail: '',
                onBack: isPhone ? _back : null,
                onClose: isPhone ? null : _closePane,
                closeTooltip: 'Close direct messages',
                actions: [
                  // The other interfaces have no row for them.
                  if (_session.friends?.isKnown ?? false)
                    TextButton(
                      onPressed: _openFriends,
                      child: const Text('Friends'),
                    ),
                ],
              ),
              Expanded(
                child: isReady
                    ? AllChats(
                        session: _session,
                        direct: direct,
                        onChat: (chat) => _openChat(chat, isFromAll: true),
                        onNew: _newChat,
                      )
                    : AddThisDevice(session: _session, direct: direct),
              ),
            ],
          );
        },
      );

  void _showStreams() => setState(() {
    _pane = _Pane.streams;
    _openedStream = null;
    _openedSummary = null;
  });

  /// Null once it is deleted.
  StreamSummary? get _shownSummary =>
      _pane == _Pane.streams &&
          _openedStream == null &&
          (_session.streamLog?.summaries.contains(_openedSummary) ?? false)
      ? _openedSummary
      : null;

  void _openSummary(StreamSummary summary) {
    setState(() {
      _pane = _Pane.streams;
      _openedStream = null;
      _openedSummary = summary;
    });
    _session.streamLog?.look(summary);
  }

  /// The event on screen. Null for none, and once another server is on screen.
  String? get _shownEventId => switch (_openedEvent) {
    (final serverId, final eventId)
        when _pane == _Pane.events && serverId == _session.serverId =>
      eventId,
    _ => null,
  };

  /// The tournament on the page "Events". Null for the list, and for the events.
  String? get _shownTournament => _session.tournaments.isOnTab
      ? _session.tournaments.openOn(_session.serverId ?? '')
      : null;

  void _showEvents([String? eventId]) => setState(() {
    _pane = _Pane.events;
    _openedEvent = eventId == null ? null : (_session.serverId!, eventId);
  });

  void _openStream(Message stream) {
    setState(() {
      _pane = _Pane.streams;
      _openedStream = stream;
    });
    _watching.prefer(watchedStream(_session, stream.id));
  }

  void _watchStream(Message stream) {
    if (stream.isVideo) {
      if (_session.videos.watchedId != stream.id) {
        _session.videos.watch(stream.id);
      }
      return;
    }
    final share = watchedStream(_session, stream.id);
    if (share == null || share.phase == WatchPhase.ended) {
      _watching.watch(stream.channelId, stream.authorId, streamId: stream.id);
    }
  }

  /// Opens a window as soon as there is a picture. Until then the stream is on screen, with
  /// what it waits for.
  void _openStreamWindow(Message stream) {
    _watchStream(stream);
    _openStream(stream);
    late final VoidCallback look;
    void stop() => _watching.state.removeListener(look);
    look = () {
      // They may have gone elsewhere since.
      if (!mounted || _openedStream?.id != stream.id) return stop();
      final share = watchedStream(_session, stream.id);
      if (share?.phase == WatchPhase.ended) return stop();
      if (share == null || !share.hasPicture) return;
      stop();
      unawaited(_openWindow(share));
    };
    _watching.state.addListener(look);
    look();
  }

  Future<void> _openWindow(WatchedShare share) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await StreamWindows.maybeOf(context)
          ?.open(WatchedShareSource(_session, share));
    } on PlatformException {
      messenger.showSnackBar(
        const SnackBar(content: Text("The window couldn't be opened")),
      );
    }
  }

  /// Whether a button fits beside the title of a page, also in large text.
  bool get _hasWideHeader =>
      MediaQuery.sizeOf(context).width >= ReadingScope.room(context, 1000);

  Widget _startButton() => canShare(_session.calls, widget.settings)
      ? ValueListenableBuilder(
          valueListenable: _session.calls.streaming.state,
          builder: (context, state, _) => FilledButton(
            onPressed:
                state.isOn ||
                    _session.isCallElsewhere ||
                    channelsToStreamIn(_session).isEmpty
                ? null
                : _startStream,
            child: const Text('Start a stream'),
          ),
        )
      : const SizedBox.shrink();

  /// Nothing while this person can't start one.
  Widget _videoButton() {
    final channels = channelsForVideos(_session);
    return channels.isEmpty
        ? const SizedBox.shrink()
        : Builder(
            builder: (context) => OutlinedButton.icon(
              onPressed: () async {
                final video = await showStartVideo(
                  context,
                  _session,
                  channels: channels,
                  first: _session.callChannel,
                );
                if (video != null && mounted) _openStream(video);
              },
              icon: const Icon(Icons.ondemand_video, size: 20),
              label: const Text('Watch a video'),
            ),
          );
  }

  Future<void> _startStream([PlannedEvent? plan]) async {
    final stream = await startStream(
      context,
      _session,
      widget.settings,
      plan: plan,
    );
    if (stream != null && mounted) _openStream(stream);
  }

  void _openSettings({required bool isPhone}) => setState(() {
    _pane = _Pane.settings;
    _settingsPage = isPhone ? null : settingsPages.first;
  });

  /// The stream on screen, watched or not. A share can turn out to be one.
  Message? get _shownStream => _pane == _Pane.streams
      ? _openedStream
      : _session.streams.find(_shownShare?.streamId ?? '');

  void _openServer(ServerPlace? place) => _normally(
    () => setState(() {
      _isTool = _isTool && _pane == _Pane.server && place != null;
      _pane = _Pane.server;
      _serverPlace = place;
    }),
  );

  /// Opens a page of the settings beside the list of channels.
  void _openTool(ServerPlace place) => setState(() {
    _pane = _Pane.server;
    _serverPlace = place;
    _isTool = true;
  });

  void _openServerSettings({required bool isPhone}) {
    _isTool = false;
    _openServer(isPhone ? null : _session.serverPlaces.firstOrNull);
  }

  void _showUpdate() {
    widget.updates.dismiss();
    _showSettings(updatesPage);
  }

  void _openVerified() => _showSettings(verifiedPage);
  void _openSound() => _showSettings(soundPage);

  void _showSettings(SettingsPage page) => _normally(
    () => setState(() {
      _pane = _Pane.settings;
      _settingsPage = page;
    }),
  );

  BigScreen? get _big => BigScreen.maybeOf(context);

  /// Whether the big screen is shown now.
  bool get _isBig => _big?.isShown ?? false;

  /// Opens something that the big screen has no page for. Someone who sees that is asked
  /// first, because the normal view is hard to use with a gamepad.
  void _normally(VoidCallback open) {
    if (!_isBig) return open();
    unawaited(
      askForNormalView(context).then((opens) {
        if (!opens || !mounted) return;
        setState(() => _isNormalForNow = true);
        open();
      }),
    );
  }

  /// The channel whose people are listed. Null for everyone on the server.
  Channel? get _peopleChannel =>
      _pane == _Pane.channel ? _session.channel : null;

  void _showPeople({Channel? of}) => unawaited(
    showPeopleDialog(context, _session, widget.settings, channel: of),
  );

  bool get _hasControl => _programs != null && widget.settings.triesLater;

  void _closePane() => _show(_Pane.channel);

  void _toggleBoard() => setState(() {
    _isBoardOpen = !_isBoardOpen;
    _isTalkOpen = false;
  });

  void _closeBoard() => setState(() => _isBoardOpen = _isTalkOpen = false);

  /// Opens the box to type to talk. Null where there is none.
  void Function({bool toggles})? get _typeToTalk =>
      _talk == null || !widget.settings.triesLater ? null : _openTalk;

  void _openTalk({bool toggles = true}) {
    if (_isTalkOpen && toggles) return _closeBoard();
    setState(() {
      _isTalkOpen = true;
      _isBoardOpen = false;
    });
    if (toggles) return;
    // A key was pressed, perhaps in a game.
    unawaited(raiseWindow());
    _talkField.requestFocus();
  }

  /// The soundboard, while it is open during a call.
  Widget? _boardCard() => _isTalkOpen ? _talkCard() : _soundCard();

  Widget? _talkCard() {
    final talk = _talk;
    final channel = _session.callChannel;
    if (_typeToTalk == null || talk == null || channel == null) return null;
    return ValueListenableBuilder(
      valueListenable: _session.calls.state,
      builder: (context, state, _) {
        final call = CallActions(context, _session, widget.settings, _priority);
        return TypeToTalkCard(
          talk: talk,
          field: _talkField,
          channelName: channel.name,
          soundName: () => _board?.playing?.name,
          block: !call.maySpeak
              ? (
                  icon: Icons.mic_off_outlined,
                  title: channel.isMutedHere
                      ? 'A moderator muted you'
                      : 'You may not speak in ${channel.name}',
                  text: channel.isMutedHere
                      ? 'You can type to talk again when they unmute you.'
                      : 'That goes for typing to talk too.',
                  isTaken: channel.isMutedHere,
                )
              : state.phase != CallPhase.inCall
              ? (
                  icon: Icons.info_outline,
                  title: 'You are not connected yet',
                  text: 'You can type to talk once the call is connected.',
                  isTaken: false,
                )
              : null,
          onClose: _closeBoard,
        );
      },
    );
  }

  Widget? _soundCard() {
    final board = _board;
    final channel = _session.callChannel;
    if (!_isBoardOpen || board == null || channel == null) return null;
    return ValueListenableBuilder(
      valueListenable: _session.calls.state,
      builder: (context, _, _) {
        final call = CallActions(context, _session, widget.settings, _priority);
        final play = call.playOn(board);
        return SoundboardCard(
          board: board,
          hotkeys: _hotkeys,
          channelName: channel.name,
          whyNot: play != null
              ? null
              : call.maySpeak
              ? 'You can play sounds once the call is connected.'
              : _session.muteReason(channel),
          onPress: (sound) => unawaited(play?.call(sound)),
          onSettings: () {
            _isBoardOpen = false;
            _showSettings(soundboardPage);
          },
          onClose: _toggleBoard,
        );
      },
    );
  }

  /// The call at the bottom of the screen.
  Widget _callBar({
    bool isPhone = false,
    bool isTyping = false,
    bool isLow = false,
    bool isCallOpen = true,
    bool isCallPageOpen = false,
    bool isStreamOpen = false,
    bool hasButtons = true,
    bool hasActivities = true,
    bool hasShares = true,
  }) => CallSpot(
    child: CallBar(
      session: _session,
      settings: widget.settings,
      priority: _priority,
      recordings: _recordings,
      whispers: _whispers,
      starter: _starter,
      onOpen: _openCall,
      onWatch: _openWatched,
      onSoundboard: _board == null ? null : _toggleBoard,
      soundboardKey: _hotkeys?.choices[HotkeyAction.soundboard]?.label,
      talk: _typeToTalk == null || _isTalkOpen ? null : _talk,
      onTypeToTalk: _typeToTalk,
      typeToTalkKey: _hotkeys?.choices[HotkeyAction.typeToTalk]?.label,
      isPhone: isPhone,
      isTyping: isTyping,
      isLow: isLow,
      isCallOpen: isCallOpen,
      isCallPageOpen: isCallPageOpen,
      isStreamOpen: isStreamOpen,
      hasButtons: hasButtons,
      hasActivities: hasActivities,
      hasShares: hasShares,
    ),
  );

  /// [before] makes room for the place that opens.
  Widget _callPlaces({
    required Widget child,
    required PhoneSheet sheet,
    VoidCallback? before,
  }) {
    void open(VoidCallback place) {
      before?.call();
      place();
    }

    return CallPlaces(
      session: _session,
      priority: _priority,
      sleepTimer: _sleepTimer,
      table: _table,
      recordings: _recordings,
      whispers: _whispers,
      settings: widget.settings,
      people: _people,
      sheet: sheet,
      guestCall: _otherCall?.guest,
      openCall: () => open(_openCall),
      openVerified: () => open(_openVerified),
      openSound: () => open(_openSound),
      openTable: () => _normally(() => open(_openTable)),
      openBoard: () => _normally(() => open(_openBoard)),
      openEvent: (id) => _normally(() => open(() => _showEvents(id))),
      openSummary: (summary) =>
          _normally(() => open(() => _openSummary(summary))),
      watch: (channelId, userId) => open(() => _watch(channelId, userId)),
      openWatched: () => open(_openWatched),
      watchTerminal: (channelId, userId) =>
          open(() => _watchTerminal(channelId, userId)),
      openStream: (id) {
        if (_session.streams.find(id) case final stream?) {
          _normally(() => open(() => _openStream(stream)));
        }
      },
      child: IncidentsScope(
        show: (channel) => _normally(() => open(() => _showTimeline(channel))),
        open: (channel) => _normally(() => open(() => _open(channel))),
        child: child,
      ),
    );
  }

  OtherCall? _otherCall;

  /// The call, below a guest pass that this person looks at.
  Widget _callBelowPass(BuildContext context, {required bool isTyping}) {
    void before() => widget.app.showVisit(isOpen: false);
    return _callPlaces(
      sheet: _otherCall!.home.sheet,
      before: before,
      child: ListenableBuilder(
        listenable: _session,
        builder: (context, _) => CallBar(
          session: _session,
          settings: widget.settings,
          priority: _priority,
          recordings: _recordings,
          whispers: _whispers,
          onOpen: () {
            before();
            _openCall();
          },
          onWatch: () {
            before();
            _openWatched();
          },
          isPhone: MediaQuery.sizeOf(context).width < phoneWidth,
          isTyping: isTyping,
          isCallOpen: false,
        ),
      ),
    );
  }

  Future<void> _openMessage(Message message, {bool keepsPins = false}) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (await _session.streamOf(message) case final stream?) {
        if (!mounted) return;
        await _session.openAt(message.isStream ? stream : message);
        if (mounted) _openStream(stream);
        return;
      }
      if (!mounted) return;
      final opening = _session.openAt(message);
      _showChannel(keepsPins: keepsPins);
      await opening;
    } on ApiException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  /// Shows the message with a text file, and then a line of the file.
  Future<void> _openLine(LineLink link) async {
    final messenger = ScaffoldMessenger.of(context);
    void say(String words) =>
        messenger.showSnackBar(SnackBar(content: Text(words)));
    if (link.server != _session.address.authority) {
      return say('That file is on another server.');
    }
    if (link.chatId case final chatId?) return _openPrivateLine(link, chatId);
    try {
      final message = await _session.api.message(link.messageId);
      if (!mounted) return;
      await _openMessage(message);
      if (!mounted) return;
      _showLine(link, _session.api, message.files);
    } on ApiException catch (error) {
      say(error.message);
    }
  }

  Future<void> _openPrivateLine(LineLink link, String chatId) async {
    final chat = !_hasDirect
        ? null
        : _session.direct?.chats.where((chat) => chat.id == chatId).firstOrNull;
    if (chat == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('That private conversation is not on this device.'),
        ),
      );
      return;
    }
    _openChat(chat, target: link.messageId);
    // Files of someone new stay closed until the person accepts.
    if (chat.state == DirectState.request) return;
    await chat.open();
    await chat.loadTo(link.messageId);
    if (!mounted) return;
    final message = chat.entries
        .whereType<DirectMessage>()
        .where((message) => message.id == link.messageId)
        .firstOrNull;
    // The conversation says so.
    if (message == null) return;
    if (chat.isGroup && _session.hasBlocked(message.authorId)) return;
    _showLine(link, _session.direct!, message.files);
  }

  void _showLine(LineLink link, FileSource source, List<SharedFile> files) {
    final file = files.where((file) => file.id == link.fileId).firstOrNull;
    if (file == null || !mayBeText(source, file)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('That file is not there any more.')),
      );
      return;
    }
    unawaited(
      showTextPage(
        _inside.currentContext!,
        api: source,
        file: file,
        linkTo: (_, line) => link.at(line),
        save: SaveFileButton(source, file),
        line: link.line,
      ),
    );
  }

  Future<void> _openThread(Message root) async {
    if (root.isStream) return _openStream(root);
    _session
      ..selectChannel(root.channelId)
      ..openThread(root);
    _showChannel();
  }

  void _back() {
    if (_pane == _Pane.direct && _chat != null && _chatSide != ChatSide.none) {
      setState(
        () => _chatSide = _chatSide == ChatSide.files
            ? ChatSide.details
            : ChatSide.none,
      );
    } else if (_pane == _Pane.direct && _chat != null && _isChatFromAll) {
      _openAllChats();
    } else if (_pane == _Pane.settings && _settingsPage != null) {
      setState(() => _settingsPage = null);
    } else if (_pane == _Pane.server && _serverPlace != null && !_isTool) {
      _openServer(switch (_serverPlace) {
        HealthPlace(showsWeek: true) => const HealthPlace(),
        _ => null,
      });
    } else if (_pane == _Pane.streams &&
        (_openedStream != null || _shownSummary != null)) {
      _showStreams();
    } else if (_shownEventId != null) {
      _showEvents();
    } else if (_isGameOpen) {
      unawaited(_session.shelves.back(_session.serverId!));
    } else if (_shownTournament case final _? when _pane == _Pane.events) {
      _session.tournaments.close(_session.serverId!);
    } else if (_pane != _Pane.channel) {
      _closePane();
    } else if (_pinsChannel != null) {
      _task == null ? _closePins() : _showTask(null);
    } else if (_session.thread != null) {
      _session.closeThread();
    } else if (_isTableShown) {
      _closeTable();
    } else {
      setState(() => _isChannelOpen = false);
    }
  }

  /// Above everything about the server.
  Widget _lockdownLine() => LockdownLine(
    session: _session,
    isOnPage: _pane == _Pane.server && _serverPlace is LockdownPlace,
    onOpen: () => _openServer(const LockdownPlace()),
  );
  late final _noticeNews = Listenable.merge([
    _session.liveStatus,
    widget.app,
    widget.updates,
    _session.voice,
    _watching.state,
    widget.notifications.liveNews,
    _starter,
    ?_session.direct,
  ]);

  /// Every message and warning, the most serious first. Each of them is there also while it
  /// has nothing to say, so that it keeps its place and what it knows. Add new ones here, and
  /// the big screen has them too. `test/big_screen/big_notices_test.dart` tests them.
  ///
  /// Where the call has no panel that says it, [hasSleepNews] adds the end of the sleep timer.
  List<HostNotice> _noticeList({bool hasSleepNews = false}) {
    final palette = context.palette;
    Widget placed(Widget? note) => note == null
        ? const SizedBox.shrink()
        : Padding(padding: palette.notice, child: note);
    HostNotice closing(Widget child) =>
        (child: child, canClose: true, news: null);
    return [
      // The first one, so that no other message can push it out of sight.
      closing(
        RecordingNotes(
          recordings: _recordings,
          calls: _session.calls,
          onMute: () => _callActions.mute,
          onLeave: () => unawaited(_callActions.leave()),
        ),
      ),
      if (hasSleepNews)
        closing(
          SleepNews(
            timer: _sleepTimer,
            session: _session,
            padding: const EdgeInsets.fromLTRB(28, 12, 28, 0),
          ),
        ),
      if (_whispers case final whispers?)
        (
          child: WhisperNotes(whispers: whispers),
          canClose: false,
          news: whispers.newsId,
        ),
      closing(
        StartNote(
          starter: _starter,
          onChoose: () =>
              _showSettings(Tray.here == null ? startPage : startAndWindowPage),
        ),
      ),
      closing(switch (_shownMatch) {
        final match? => ReadyMatchNote(
          match,
          onShow: () => _normally(() => _openMatch(match)),
          onLater: _hideMatch,
        ),
        null => const SizedBox.shrink(),
      }),
      closing(
        placed(switch (_session.restsAt) {
          final at? when at != _seenRest => RestsSoon(
            at: at,
            isInCall: _session.callChannel != null,
            onDismiss: () => setState(() => _seenRest = at),
          ),
          _ => null,
        }),
      ),
      for (final (notice, onDismiss) in [
        (widget.app.notice, widget.app.dismissNotice),
        (_session.voice.notice, _session.voice.dismissNotice),
      ])
        closing(
          placed(
            notice == null
                ? null
                : Note(
                    text: notice,
                    action: Careful(
                      child: OutlinedButton(
                        onPressed: onDismiss,
                        child: const Text('OK'),
                      ),
                    ),
                  ),
          ),
        ),
      closing(
        placed(
          _session.callNotice == null
              ? null
              : CallEnded(session: _session, onGoBack: _goBackToCall),
        ),
      ),
      closing(
        CameraNote(
          session: _session,
          onAgain: () => unawaited(
            CallActions(
              _inside.currentContext!,
              _session,
              widget.settings,
              _priority,
            ).openCamera(),
          ),
        ),
      ),
      if (widget.notifications.taskNews case final news?)
        closing(
          GivenCard(
            news: news,
            onOpen: (task) => _normally(() => _openGiven(task)),
          ),
        ),
      if (widget.notifications.incidentNews case final news?)
        closing(
          IncidentCard(
            news: news,
            onOpen: (one) => _normally(() => _openIncident(one)),
            onJoin: (one) => unawaited(_joinIncident(one)),
            mayJoin: (one) => _callAbout(one) != null,
          ),
        ),
      closing(MovedAwayNote(session: _session)),
      closing(TeamNotes(session: _session)),
      closing(ViewerQuestion(session: _session)),
      closing(
        Column(
          children: [
            // Beside the picture it says so in place of it.
            if (_pane != _Pane.watching && !_isBig)
              for (final share in _watching.state.value.watched)
                if (share.phase == WatchPhase.ended &&
                    (share.streamId == null ||
                        share.streamId != _shownStream?.id))
                  if (noteOf(
                        share,
                        isInCall: _session.callChannel?.id == share.channelId,
                      )
                      case final note?)
                    placed(
                      Note(
                        icon: Icons.monitor,
                        text: ['${screenOf(share)}: ', note.title].join(),
                        action: Careful(
                          child: OutlinedButton(
                            onPressed: () => _watching.close(share),
                            child: const Text('Close'),
                          ),
                        ),
                      ),
                    ),
          ],
        ),
      ),
      closing(BlockedNotes(session: _session)),
      closing(TrustNote(checks: _session.codeChecks)),
      (
        child: DirectNotes(
          session: _session,
          open: _pane == _Pane.direct && !_isBig ? _chat : null,
          onChat: (chat) => _normally(() => _openChat(chat)),
        ),
        canClose: false,
        news: DirectNotes.newsOf(_session),
      ),
      closing(
        PriorityNote(
          priority: _priority,
          onSettings: () => _showSettings(soundPage),
        ),
      ),
      closing(
        placed(
          !widget.updates.hasNews
              ? null
              : Note(
                  icon: Icons.system_update_outlined,
                  text: 'Null9 ${widget.updates.found.first.version} is out.',
                  action: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      OutlinedButton(
                        onPressed: _showUpdate,
                        child: const Text('See'),
                      ),
                      CloseButtonOf(
                        tooltip: 'Not now',
                        word: 'Not now',
                        onPressed: widget.updates.dismiss,
                      ),
                    ],
                  ),
                ),
        ),
      ),
      // Elsewhere a card at the top says it.
      closing(switch (_isBig
          ? widget.notifications.liveNews.value.lastOrNull
          : null) {
        final news? => Padding(
          key: ObjectKey(news),
          padding: palette.notice,
          child: LiveCard(
            news: news,
            onWatch: () => _watchLive(news),
            onClose: ({required isSeen}) => _closeLive(news, isSeen: isSeen),
          ),
        ),
        null => const SizedBox.shrink(),
      }),
    ];
  }

  /// An edge bar shows the call only when asked, so [hasSleepNews] opens it for that.
  /// With [hasDaily], it has the message of the day too, where no channel can show it.
  Widget _notices({
    bool hasSleepNews = false,
    bool hasDaily = false,
  }) => ListenableBuilder(
    listenable: Listenable.merge([_noticeNews, if (hasSleepNews) _sleepTimer]),
    // With large text, several of them would push everything else off a phone.
    builder: (context, _) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.35,
      ),
      child: MoreBelow(
        background: context.palette.main,
        hasButton: true,
        builder: (scroll) => SingleChildScrollView(
          controller: scroll,
          child: Column(
            children: [
              for (final notice in _noticeList(hasSleepNews: hasSleepNews))
                notice.child,
              if (_session.liveStatus.value
                  case LiveStatus(isConnected: false, :final retryAt?)
                  when _session.problem == null)
                Padding(
                  padding: context.palette.notice,
                  child: _OfflineNote(session: _session, retryAt: retryAt),
                ),
              OfferNotice(
                session: _session,
                offers: _offers,
                onOpen: _openOffer,
              ),
              if (hasDaily) DailyMessageCard(session: _session),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _channelView({
    required bool isPhone,
    bool hasRoomBeside = false,
    bool hasDaily = false,
    LineWriter? writer,
  }) {
    final session = _session;
    final server = session.server;
    if (session.problem case final problem?) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Note(
            text: problem.message,
            action: OutlinedButton(
              onPressed: session.tryNow,
              child: const Text('Try again'),
            ),
          ),
        ),
      );
    }
    if (server == null) {
      if (session.serverId != null || !session.isLoaded) {
        return const Center(child: Text('Loading…'));
      }
      return _NoServers(session: session);
    }
    final channel = session.channel;
    if (channel == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(28),
          child: Text(
            'There is no text channel here that you can see. Ask someone who '
            'manages the server.',
            style: TextStyle(fontSize: 16),
          ),
        ),
      );
    }
    return _channelPart(
      server,
      channel,
      isPhone: isPhone,
      hasDaily: hasDaily,
      writer: writer,
      actions: [
        if (hasRoomBeside) BesideButton(session: session, beside: _beside),
      ],
    );
  }

  /// One of the channels on screen.
  Widget _channelPart(
    ServerDetails server,
    Channel channel, {
    bool isPhone = false,
    bool hasDaily = false,
    VoidCallback? onClose,
    List<Widget> actions = const [],
    LineWriter? writer,
    bool hasTopic = true,
  }) {
    final session = _session;
    void openSettings() => unawaited(
      showChannelSettings(
        _inside.currentContext!,
        session,
        channel,
        open: _openServer,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: channel.name,
          // The line of something that broke is its topic too, in case the name is cut.
          detail: hasTopic && channel.topic != channel.name
              ? channel.topic
              : '',
          sign: slowModeSign(session, channel, onPressed: openSettings),
          beside: switch (session.aiIn(channel)) {
            final ai? => AiSign(ai: ai, channel: channel),
            null => null,
          },
          onBack: isPhone ? _back : null,
          onClose: onClose,
          closeTooltip: 'Close ${channel.name}',
          actions: [
            ...actions,
            if (isPhone)
              IconButton(
                tooltip: 'People',
                onPressed: () => _showPeople(of: channel),
                icon: const Icon(Icons.people_outline),
              ),
            ListenableBuilder(
              listenable: session.counters,
              builder: (_, _) => _keeps(channel)
                  ? _pinsButton(channel)
                  : const SizedBox.shrink(),
            ),
            if (channel.id == session.callChannel?.id &&
                session.callCameraLimits != null)
              _CamerasButton(
                session: session,
                settings: widget.settings,
                onShow: _cameraChoices.show,
                isPhone: isPhone,
              ),
            if (channel.kind == ChannelKind.text)
              ChannelLevelPicker(
                store: widget.notifications.store,
                serverId: server.id,
                channelId: channel.id,
                channelName: channel.name,
              ),
            if (channel.temporary != null)
              TemporaryChannelMenu(session: session, channel: channel)
            else
              // The one of the whole screen knows nothing of what is around this.
              Builder(
                builder: (context) =>
                    session.mayEdit(channel) ||
                        copiesFor(context, session, channel) != null
                    ? IconButton(
                        tooltip: 'Channel settings',
                        onPressed: openSettings,
                        icon: const Icon(Icons.settings_outlined),
                      )
                    : const SizedBox.shrink(),
              ),
          ],
        ),
        if (hasDaily) DailyMessageCard(session: session),
        Expanded(
          child: CountersUpToDate(
            session: session,
            channelId: session.hasCountersIn(channel.id) ? channel.id : null,
            child: channel.kind == ChannelKind.voice
                ? _withDice(
                    channel,
                    VoiceView(
                      key: ValueKey(channel.id),
                      session: session,
                      channel: channel,
                      volumes: _volumes,
                      priority: _priority,
                      recordings: _recordings,
                      onShowCameras: _cameraChoices.show,
                      table: _table,
                      onTable: _openTable,
                      board: _callBoard,
                      onBoard: _openBoard,
                      isPhone: isPhone,
                    ),
                  )
                : TimelineView(
                    key: ValueKey(channel.id),
                    session: session,
                    timeline: session.timelineOf(channel),
                    channel: channel,
                    writer: writer,
                    onJoin: _choose,
                    whenEmpty:
                        session.memberCount == 1 &&
                            server.permissions.contains('create_invites')
                        ? _NewServer(session: session)
                        : null,
                  ),
          ),
        ),
      ],
    );
  }

  /// Has rolls fall over the page of the call that this person is in, unless the panel shows
  /// them. Always around it, because the page would start again without.
  Widget _withDice(Channel channel, Widget page) => FallenDice(
    session: _session,
    table: _table,
    shows: (roll) =>
        !_isTableShown &&
        channel.id == _session.callChannel?.id &&
        !(roll.isHidden && _isSeenByOthers),
    child: page,
  );

  /// Whether others may be watching this screen.
  bool get _isSeenByOthers =>
      widget.app.streamerMode.isOn || widget.app.streamerMode.isSharing;

  Widget _pinsButton(Channel channel) {
    final palette = context.palette;
    final isOpen = _pinsChannel?.id == channel.id;
    return IconButton(
      tooltip: 'Kept here',
      isSelected: isOpen,
      // The command line has a header in colours of its own.
      style: isOpen && !palette.hasLines
          ? IconButton.styleFrom(
              foregroundColor: palette.text,
              backgroundColor: palette.selection,
            )
          : null,
      onPressed: isOpen ? _closePins : () => _showKept(channel),
      icon: const Icon(Icons.push_pin_outlined),
      selectedIcon: const Icon(Icons.push_pin),
    );
  }

  /// What stands beside the channel, or in its place.
  ///
  /// [mayWiden] where it can take the room of the channel, although it fits beside it.
  Widget _sideView({required bool isPhone, bool mayWiden = false}) =>
      switch (_pinsChannel) {
        final channel? => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageHeader(
              title: 'Kept here',
              detail: 'in ${channel.name}',
              inset: context.palette.threadInset,
              onBack: isPhone ? _back : null,
              onClose: isPhone ? null : _closePins,
              closeTooltip: 'Close what is kept here',
              actions: [
                if (mayWiden)
                  IconButton(
                    tooltip: _isKeptWide ? 'Make narrower' : 'Make wider',
                    onPressed: () => setState(() => _isKeptWide = !_isKeptWide),
                    icon: Icon(
                      _isKeptWide ? Icons.close_fullscreen : Icons.open_in_full,
                    ),
                  ),
              ],
            ),
            Expanded(
              child: ListenableBuilder(
                key: ValueKey(channel.id),
                listenable: Listenable.merge([
                  _session.decisions,
                  _session.tasks,
                  _session.counters,
                ]),
                builder: (context, _) {
                  final tabs = _tabsOf(channel);
                  return KeptHere(
                    session: _session,
                    channel: channel,
                    tabs: tabs,
                    open: tabs.firstWhere(
                      (tab) => tab == _keptTabs[channel.id],
                      orElse: () => tabs.first,
                    ),
                    onTab: (tab) => setState(() {
                      _keptTabs[channel.id] = tab;
                      _decision = null;
                      _task = null;
                    }),
                    onOpen: _openPinned,
                    decision: _decision,
                    taskId: _task,
                    onTask: _showTask,
                    boards: _keptBoards,
                    onBoard: _openBoard,
                  );
                },
              ),
            ),
          ],
        ),
        null when _session.thread != null => _threadView(isPhone: isPhone),
        null => _tableView(isPhone: isPhone),
      };

  Widget _threadView({required bool isPhone}) {
    final session = _session;
    final thread = session.thread!;
    if (thread.root case final root? when root.isStream) {
      return StreamSide(
        session: session,
        stream: root,
        onClose: isPhone ? _back : session.closeThread,
      );
    }
    final channel = session.channelHere(thread.channelId) ?? session.channel!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: 'Thread',
          detail: 'in ${channel.name}',
          inset: context.palette.threadInset,
          onBack: isPhone ? _back : null,
          onClose: isPhone ? null : session.closeThread,
        ),
        Expanded(
          child: TimelineView(
            key: ObjectKey(thread),
            session: session,
            timeline: thread,
            channel: channel,
          ),
        ),
      ],
    );
  }

  bool get _canRequest =>
      _session.seerrAddress != null &&
      widget.app.seerr != null &&
      widget.app.plex != null;

  /// What is open instead of a channel. Null on a phone for the list of
  /// settings, which takes the place of the channels.
  Widget? _paneView({required bool isPhone}) {
    if (_shownStream case final stream?) {
      return StreamPage(
        key: ValueKey(stream.id),
        session: _session,
        settings: widget.settings,
        stream: stream,
        onList: _showStreams,
        onSelected: (share) {
          _enlarge(share);
          _show(_Pane.watching);
        },
        onShowAll: _openWatched,
        onBack: isPhone ? _back : null,
      );
    }
    if (_callBoard.room case final room? when _pane == _Pane.board) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: 'Whiteboard',
            detail: 'in ${room.channel?.name ?? ''}',
            onBack: isPhone ? _back : null,
            onClose: isPhone ? null : _closePane,
            closeTooltip: 'Back to the call',
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: BoardPage(
                room: room,
                buttons: [
                  if (isPhone)
                    IconButton(
                      tooltip: 'Turn and fill the screen',
                      icon: const Icon(Icons.fullscreen),
                      onPressed: () => unawaited(
                        turnBoard(_inside.currentContext!, _callBoard),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    }
    if (_shownShare case final share?) {
      return WatchingView(
        key: ValueKey(share.id),
        session: _session,
        settings: widget.settings,
        share: share,
        onSelected: _enlarge,
        onShowAll: () => _enlarge(null),
        onBack: isPhone ? _back : null,
      );
    }
    final watched = _watching.state.value.watched;
    if (_pane == _Pane.watching && watched.isNotEmpty) {
      return WatchedTiles(
        session: _session,
        shares: watched,
        onLarge: _enlarge,
        onBack: isPhone ? _back : null,
      );
    }
    if (_pane == _Pane.terminal) {
      if (_shownTerminal case final opened?) {
        return WatchedTerminalView(
          key: ObjectKey(opened),
          session: _session,
          opened: opened,
          onBack: isPhone ? _back : null,
        );
      }
    }
    if (_pane == _Pane.direct) {
      final direct = _session.direct;
      return direct == null ? null : _directView(direct, isPhone: isPhone);
    }
    if (_shownSummary case final summary?) {
      return SummaryPage(
        key: ObjectKey(summary),
        session: _session,
        log: _session.streamLog!,
        summary: summary,
        onOpen: _openSummary,
        onBack: _back,
        onClose: isPhone ? null : _closePane,
      );
    }
    if (_pane == _Pane.games && _session.server != null) {
      return GamesPage(
        key: ValueKey(_session.serverId),
        session: _session,
        inCommon: GamesInCommonView(
          // Other people make it start again.
          key: ValueKey(_players),
          session: _session,
          settings: widget.settings,
          people: _players,
        ),
        hasWideHeader: _hasWideHeader,
        onBack: isPhone ? _back : null,
        onClose: isPhone ? null : _closePane,
      );
    }
    final name = _session.server?.name ?? '';
    final page = _settingsPage ?? (isPhone ? null : settingsPages.first);
    final place = _session.server == null ? null : _serverPlace;
    final eventId = _shownEventId;
    final event = _session.events.find(_session.serverId, eventId);
    final (title, detail, body) = switch (_pane) {
      _Pane.server when place != null => (
        _session.titleOf(place),
        _session.detailOf(place),
        ServerSettingsView(session: _session, place: place),
      ),
      _Pane.streams => (
        'Streams',
        'Watch or stream without joining voice',
        StreamsView(
          session: _session,
          start: _hasWideHeader
              ? null
              : Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [_videoButton(), _startButton()],
                ),
          onOpen: _openStream,
          onWatch: (stream) {
            _watchStream(stream);
            _openStream(stream);
          },
          onWindow: _openStreamWindow,
          onStart: canShare(_session.calls, widget.settings)
              ? _startStream
              : null,
        ),
      ),
      _Pane.requests when _canRequest => (
        'Requests on Plex',
        'Films and series for the Plex server of $name',
        RequestsView(
          key: ValueKey((_session.serverId, _session.seerrAddress)),
          serverId: _session.serverId!,
          address: _session.seerrAddress!,
          accounts: widget.app.seerr!,
          plex: widget.app.plex!,
        ),
      ),
      _Pane.threads => (
        'Threads',
        'in $name',
        ThreadsView(session: _session, onOpen: _openThread),
      ),
      _Pane.events when eventId != null => (
        'Event',
        'in $name',
        EventPage(
          key: ValueKey(eventId),
          session: _session,
          eventId: eventId,
          onJoin: _choose,
        ),
      ),
      _Pane.events => (
        'Events',
        _session.showsTournaments && _session.tournaments.isOnTab
            ? 'in $name'
            : 'Times are in your time zone',
        EventsTabs(
          session: _session,
          events: EventsView(
            session: _session,
            onOpen: (event) => _showEvents(event.id),
            onJoin: _choose,
          ),
          hasButton: !_hasWideHeader,
        ),
      ),
      _Pane.friends when _session.friends != null => (
        'Friends',
        '',
        FriendsView(session: _session, friends: _session.friends!),
      ),
      _Pane.search => (
        'Search',
        'in $name',
        SearchView(
          key: ValueKey((_session.serverId, _searches)),
          session: _session,
          onOpen: _openMessage,
          words: _searchWords,
          onJump: widget.settings.triesLater ? _openSwitcher : null,
          jumpKey: _switcherKey,
          onOpenSection: (section) => _showGames(section.gameId, section.id),
          onOpenChat: (chat, message) => _openChat(chat, target: message.id),
        ),
      ),
      _Pane.settings when page != null => (
        page.title,
        '',
        VoiceScope(
          voice: _session.voice,
          hotkeys: _hotkeys,
          gameSwitcher: _session.triesLater ? widget.app.gameSwitcher : null,
          onSeeGames: () => setState(() => _settingsPage = gamesPage),
          headset: _session.triesLater ? widget.app.headset : null,
          makingWay: _session.triesLater ? widget.app.makingWay : null,
          onHotkeys: _hotkeys == null ? null : () => _showSettings(hotkeysPage),
          child: page.build(widget.settings, _session, widget.notifications),
        ),
      ),
      _ => (null, null, null),
    };
    if (title == null) return null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: title,
          detail: detail!,
          onBack: isPhone || eventId != null ? _back : null,
          actions: [
            if (_pane == _Pane.streams && _hasWideHeader) ...[
              PlanStreamButton(_session),
              const SizedBox(width: 10),
              if (channelsForVideos(_session).isNotEmpty) ...[
                _videoButton(),
                const SizedBox(width: 10),
              ],
              _startButton(),
            ],
            if (event != null)
              EventMenu(_session, event)
            else if (_pane == _Pane.events &&
                _hasWideHeader &&
                mayPlanAnything(_session))
              PlanButton(_session),
            if (_pane == _Pane.friends)
              TextButton.icon(
                onPressed: () => unawaited(showAddFriends(context, _session)),
                icon: const Icon(Icons.person_add_alt_outlined),
                label: const Text('Add a friend'),
              ),
          ],
          onClose: isPhone ? null : _closePane,
          closeTooltip: _pane == _Pane.server
              ? (_isTool ? 'Close this page' : 'Close server settings')
              : 'Close ${_pane.name}',
        ),
        Expanded(child: body!),
      ],
    );
  }

  /// Whether the keyboard of a phone takes a part of the screen. The [Scaffold] hides that
  /// from everything in it.
  bool _isKeyboardOpen = false;

  /// With [interface] in place of the list of channels, and in its colours. Null for the
  /// normal view.
  Widget _phone(Palette palette, [AppInterface? chosen]) {
    // A phone has no room for a scene with words of such a size.
    final isTooLarge = _roominess > 1.5;
    final interface = isTooLarge ? null : chosen;
    final strip = interface?.phone?.isStrip ?? false ? interface : null;
    // With a strip, every page is as in the normal view.
    final phone = strip == null ? interface?.phone : null;
    final hasStrip = strip != null && _session.server != null;
    final hasSide = _hasSide;
    final isList = !_isChannelOpen && _pane == _Pane.channel;
    final scene =
        phone != null &&
            (isList ||
                phone.showsText &&
                    _pane == _Pane.channel &&
                    !hasSide &&
                    _session.channel?.kind == ChannelKind.text) &&
            _session.server != null &&
            _session.problem == null
        ? phone
        : null;
    Widget page;
    if (_pane != _Pane.channel) {
      page =
          _paneView(isPhone: true) ??
          ColoredBox(
            color: palette.list,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconButton(
                  tooltip: 'Back',
                  color: palette.listText,
                  onPressed: _back,
                  icon: const Icon(Icons.arrow_back),
                ),
                Expanded(
                  child: _pane == _Pane.server
                      ? ServerSettingsList(session: _session)
                      : SettingsList(
                          hasHotkeys: _hotkeys != null,
                          hasSoundboard: _board != null,
                          hasWhispers: _whispers != null,
                          hasGames:
                              _session.games != null || _session.hasMyGames,
                          hasCardDecoding: CardDecoding.here != null,
                          hasPauseCard:
                              widget.settings.triesLater &&
                              canShare(_session.calls, widget.settings),
                          hasTray: Tray.here != null,
                          hasStart: _session.triesLater,
                          hasDirect: _hasDirect,
                          hasStatuses: _session.showsStatuses,
                          hasLooks: _session.triesLater,
                          hasControl: _hasControl,
                          hasShortCommands: _session.shortCommands != null,
                          onSelected: (page) =>
                              setState(() => _settingsPage = page),
                        ),
                ),
              ],
            ),
          );
    } else if (scene != null) {
      page = InterfaceGuard(
        key: ValueKey(interface!.id),
        onBroken: () => _isBroken(interface),
        child: Builder(
          builder: (context) =>
              scene.build(context, _hostFor(interface, isPhone: true)),
        ),
      );
    } else if (!_isChannelOpen) {
      page = ColoredBox(
        color: palette.list,
        child: _session.server == null
            ? ColoredBox(
                color: palette.main,
                child: _channelView(isPhone: true),
              )
            : _channels(hasRoomBeside: false, isPhone: true),
      );
    } else {
      page = hasSide ? _sideView(isPhone: true) : _channelView(isPhone: true);
      if (phone != null) {
        page = SceneTheme(
          palette: phone.page!(widget.settings),
          child: ColoredBox(
            color: phone.page!(widget.settings).main,
            child: page,
          ),
        );
      }
    }
    final isCallOpen =
        !isList &&
        _pane == _Pane.channel &&
        !hasSide &&
        _session.channel?.id == _session.callChannel?.id;
    final callBar = _callBar(
      isPhone: true,
      isTyping: _isKeyboardOpen,
      isLow: MediaQuery.sizeOf(context).height < 480,
      hasButtons: !hasStrip,
      isStreamOpen: !isList && _shownStream != null,
      isCallOpen: isCallOpen,
      isCallPageOpen: isCallOpen,
    );
    return ListenableBuilder(
      listenable: _sheet,
      builder: (context, child) => PopScope(
        canPop: isList && !_sheet.isOpen,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          _sheet.isOpen ? _sheet.close() : _back();
        },
        child: child!,
      ),
      child: Column(
        children: [
          if ((scene != null || hasStrip) && isList)
            BehindPhoneSheet(
              sheet: _sheet,
              child: InterfaceBar(
                session: _session,
                onSettings: () => _openSettings(isPhone: true),
                onNormal: () => widget.settings.interface = null,
                onDirect: _hasDirect ? _openAllChats : null,
                isPhone: true,
              ),
            )
          else if (isList)
            BehindPhoneSheet(
              sheet: _sheet,
              child: _TopBar(
                app: widget.app,
                session: _session,
                onSettings: () => _openSettings(isPhone: true),
                onStreamerMode: () => _showSettings(streamerPage),
                onSearch: () => _search(isQuick: true),
                onServerSettings: () => _openServerSettings(isPhone: true),
                isPhone: true,
              ),
            )
          else
            SizedBox(height: MediaQuery.paddingOf(context).top),
          _lockdownLine(),
          if (isList && phone == null && strip == null)
            if (chosenInterface(widget.settings) case final chosen?
                when chosen == _broken || isTooLarge && !_isKeyboardOpen)
              // Words of such a size leave the screen to the call.
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: isTooLarge
                      ? MediaQuery.sizeOf(context).height * 0.15
                      : double.infinity,
                ),
                child: SingleChildScrollView(
                  child: NormalForNow(
                    interface: chosen,
                    problem: chosen == _broken
                        ? _whyBroken
                        : 'Text this large has no room in ${chosen.name}.',
                    fits: true,
                    onBack: _backToInterface,
                  ),
                ),
              ),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Column(
                    children: [
                      Expanded(
                        child: PhoneSheetPlace(
                          sheet: _sheet,
                          child: LayoutBuilder(
                            builder: (context, box) => Column(
                              children: [
                                // They scroll rather than push the buttons of the call off the screen.
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    // Above the keyboard, the place to write needs some too.
                                    maxHeight: _isKeyboardOpen
                                        ? max(
                                            0,
                                            box.maxHeight -
                                                100 -
                                                MediaQuery.textScalerOf(context)
                                                    .scale(40),
                                          )
                                        : box.maxHeight,
                                  ),
                                  child: _notices(hasDaily: isList),
                                ),
                                Expanded(
                                  // The other pages have the look of the app's theme already.
                                  child: phone == null || _pane != _Pane.channel
                                      ? Backdrop(child: page)
                                      : page,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (_boardCard() case final card?)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: MediaQuery.sizeOf(context).height * 0.45,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: card,
                          ),
                        ),
                      // Not a part of the scene, so that nothing drawn there can hide it.
                      if (phone == null)
                        callBar
                      else
                        SceneTheme(
                          palette: phone.call!(widget.settings),
                          child: callBar,
                        ),
                    ],
                  ),
                ),
                if (hasStrip)
                  InterfaceGuard(
                    key: ValueKey(strip.id),
                    onBroken: () => _isBroken(strip),
                    child: CallSpot(
                      child: Builder(
                        builder: (context) => strip.phone!.build(
                          context,
                          _hostFor(strip, isPhone: true),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          ColoredBox(
            color: palette.main,
            child: SizedBox(height: MediaQuery.paddingOf(context).bottom),
          ),
        ],
      ),
    );
  }

  /// The interface to show in a window of [size], and the one that the person chose for
  /// this computer. The first is null while the normal view is on screen.
  (AppInterface?, AppInterface?) _interfaceFor(Size size) {
    final chosen = chosenInterface(widget.settings);
    // An edge bar makes its window as narrow as it likes.
    if (chosen == null || size.width < phoneWidth && !chosen.isEdgeBar) {
      return (null, null);
    }
    if (chosen.isBigScreen) {
      final isAway =
          chosen == _broken ||
          !_fits(chosen, size) ||
          _isNormalForNow ||
          _pane != _Pane.channel;
      return (isAway ? null : chosen, chosen);
    }
    final isNormalNow =
        chosen == _broken ||
        !_fits(chosen, size) ||
        _session.server == null ||
        _session.problem != null ||
        _pane == _Pane.settings ||
        _pane == _Pane.server ||
        !chosen.showsPages &&
            (_isNormalForNow || _pane != _Pane.channel || _hasSide);
    return (isNormalNow ? null : chosen, chosen);
  }

  bool _fits(AppInterface interface, Size size) {
    if (interface.isEdgeBar) return true;
    // The big screen draws its text larger itself. Counting that here would make it too large
    // for its own room, and have it come and go without end.
    final least = interface.isBigScreen
        ? interface.leastSize
        : interface.leastSize * max(1, _roominess / 1.25);
    return size.width >= least.width && size.height >= least.height;
  }

  /// How many times the usual room text needs, where the whole app has more space in text.
  double get _roominess =>
      !ReadingScope.isRoomy(context) ? 1 : ReadingScope.room(context);

  void _giveUp(AppInterface interface, String why) => setState(() {
    _broken = interface;
    _whyBroken = why;
  });

  void _isBroken(AppInterface interface) => _giveUp(
    interface,
    '${interface.name} could not be shown, so this is the normal view.',
  );

  /// Leaves whatever was open in the normal view.
  void _backToInterface() {
    if (_session.thread != null) _session.closeThread();
    setState(() {
      _isNormalForNow = false;
      _isTableOpen = false;
      _pane = _Pane.channel;
      _pins = null;
    });
  }

  /// The open text channel, or the one before if a voice channel is open.
  Channel? _textChannel() {
    final server = _session.server;
    if (server == null) return null;
    final open = _session.channel;
    if (open != null && open.kind == ChannelKind.text) {
      _lastText[server.id] = open.id;
      return open;
    }
    return _session.channelHere(_lastText[server.id]) ??
        server.channels
            .where((one) => one.kind == ChannelKind.text)
            .firstOrNull;
  }

  InterfaceHost _hostFor(AppInterface interface, {bool isPhone = false}) {
    void normally(VoidCallback open) {
      _isNormalForNow = !interface.showsPages;
      open();
    }

    Future<bool> join(Channel channel) async {
      if (!await joinCall(context, _session, channel)) return false;
      final voice = _session.voice;
      if (mounted &&
          !interface.isBigScreen &&
          voice.usesButton &&
          voice.settings.mode == VoiceMode.pushToTalk) {
        normally(() => _open(channel));
      }
      return true;
    }

    return InterfaceHost(
      session: _session,
      settings: widget.settings,
      volumes: _volumes,
      priority: _priority,
      recordings: _recordings,
      whispers: _whispers,
      beside: _beside,
      call: CallActions(
        _inside.currentContext!,
        _session,
        widget.settings,
        _priority,
      ),
      textChannel: _textChannel(),
      join: join,
      open: (channel) => channel.kind == ChannelKind.voice
          ? normally(() => _open(channel))
          : _open(channel),
      openCall: _openCall,
      openPage: (page) => switch (page) {
        InterfacePage.search => _search(isQuick: isPhone),
        InterfacePage.threads => _show(_Pane.threads),
        InterfacePage.streams => _showStreams(),
        InterfacePage.events => _showEvents(),
        InterfacePage.games => _showGames(),
        InterfacePage.requests => _show(_Pane.requests),
        InterfacePage.settings => _openSettings(isPhone: isPhone),
        InterfacePage.serverSettings => _openServerSettings(isPhone: isPhone),
        InterfacePage.people => _showPeople(of: _peopleChannel),
      },
      showDecisions: _session.showsDecisions ? _showDecisions : null,
      showCounters: _showCounters,
      signOut: () =>
          unawaited(signOutOf(context, widget.app, _session, alwaysAsks: true)),
      closePage: () {
        if (!_session.hasRoomForThread) _pins = null;
        _closePane();
      },
      toggleSoundboard: _board == null ? null : _toggleBoard,
      closeBoard: _closeBoard,
      pick: _pick,
      watch: _watchHere,
      isChannelOpen: !isPhone || _isChannelOpen,
      middle: ({writer}) =>
          _paneView(isPhone: isPhone) ??
          (_hasSide && !_session.hasRoomForThread
              ? _sideView(isPhone: isPhone)
              : _channelView(isPhone: isPhone, writer: writer)),
      threadBeside: () =>
          _hasSide &&
              _session.hasRoomForThread &&
              _paneView(isPhone: isPhone) == null
          ? _sideView(isPhone: isPhone)
          : null,
      channels: ({required onSelected, required hasRoomBeside}) => _channels(
        onSelected: onSelected,
        hasRoomBeside: hasRoomBeside,
        isPhone: isPhone,
      ),
      channelPart: (channel, {onClose, hasTopic = true}) => _channelPart(
        _session.server!,
        channel,
        onClose: onClose,
        hasTopic: hasTopic,
      ),
      callBar: _callBar,
      callShares: () => CallShares(
        session: _session,
        settings: widget.settings,
        priority: _priority,
        onWatch: _openWatched,
      ),
      notifications: widget.notifications.store,
      bar: InterfaceBar(
        session: _session,
        onSettings: () => _openSettings(isPhone: isPhone),
        onNormal: interface.isEdgeBar
            ? null
            : () => widget.settings.interface = null,
        onDirect: _hasDirect ? _openAllChats : null,
      ),
      notices: _notices(
        hasSleepNews: interface.isEdgeBar && !isPhone,
        hasDaily: !isPhone && !interface.isEdgeBar && !interface.isBigScreen,
      ),
      noticeList: () => _noticeList(
        hasSleepNews: interface.isBigScreen || interface.isEdgeBar,
      ),
      board: _boardCard(),
      giveUp: (why) => _giveUp(interface, why),
    );
  }

  Widget _interface(Palette palette, AppInterface interface, Size size) {
    final host = _hostFor(interface);
    final view = InterfaceGuard(
      key: ValueKey(interface.id),
      onBroken: () => _isBroken(interface),
      child: Builder(builder: (context) => interface.build(context, host)),
    );
    if (interface.isEdgeBar) return view;
    if (interface.isBigScreen) {
      return ListenableBuilder(
        listenable: _noticeNews,
        // It takes the messages from the list, which is as new as this.
        builder: (context, _) => InterfaceGuard(
          key: ValueKey(interface.id),
          onBroken: () => _isBroken(interface),
          child: Builder(
            builder: (context) => interface.build(context, _hostFor(interface)),
          ),
        ),
      );
    }
    return Column(
      children: [
        host.bar,
        _lockdownLine(),
        host.notices,
        Expanded(child: _withBoard(palette, size.width, view)),
      ],
    );
  }

  /// The list of channels beside everything else.
  Widget _channels({
    required bool hasRoomBeside,
    void Function(Channel channel)? onSelected,
    bool isPhone = false,
  }) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.notifications.store.settings,
      widget.notifications.store.isLoaded,
    ]),
    builder: (context, _) => ChannelList(
      session: _session,
      settings: widget.settings,
      recordings: _recordings,
      whispers: _whispers,
      volumes: _volumes,
      notifications: widget.notifications.store,
      onSelected: onSelected ?? _choose,
      onShown: _open,
      onThreads: () => _show(_Pane.threads),
      onBeside: hasRoomBeside ? _beside.show : null,
      isInThreads: _pane == _Pane.threads,
      onEvents: _showEvents,
      isInEvents: _pane == _Pane.events,
      onStreams: _showStreams,
      isInStreams: _pane == _Pane.streams || _shownStream != null,
      onRequests: _canRequest ? () => _show(_Pane.requests) : null,
      isInRequests: _pane == _Pane.requests,
      onGames: _showGames,
      onFindGame: (channel) => _findGame(_session.callers(channel.id).keys),
      isInGames: _pane == _Pane.games,
      onSettings: () => _openServerSettings(isPhone: isPhone),
      onTool: _openTool,
      openTool: _pane == _Pane.server && _isTool ? _serverPlace : null,
      onPeople: isPhone ? _showPeople : null,
      above: _privateSection(),
      isElsewhere: _pane == _Pane.direct || _pane == _Pane.friends,
      showSelection: !isPhone,
    ),
  );

  Widget _desktop(Palette palette, double width) {
    final pane = _paneView(isPhone: false);
    final hasSide = _hasSide && pane == null;
    final mayWiden = _session.hasRoomForThread;
    final isSideBeside = mayWiden && !(_isKeptWide && _pinsChannel != null);
    final listWidth = ReadingScope.listWidth(context);
    const sideWidth = 360.0, leastForMessages = 400.0;
    final hasRoomBeside =
        width >= Beside.leastWindow &&
        _session.server != null &&
        _pane != _Pane.settings &&
        _pane != _Pane.server;
    final beside = hasRoomBeside ? _beside.channel : null;
    final peopleRoom =
        width -
        listWidth -
        leastForMessages * (beside == null ? 1 : 2) -
        (hasSide && isSideBeside ? sideWidth : 0);
    final mayHavePeople =
        _session.server != null &&
        // The viewers stand there.
        !(_pane == _Pane.watching &&
            // The tiles need all the room.
            (_shownShare == null || areViewersShown(widget.settings))) &&
        _shownStream == null &&
        _pane != _Pane.direct &&
        _pane != _Pane.friends &&
        _pane != _Pane.settings &&
        _pane != _Pane.server &&
        peopleRoom >= PeopleSidebar.minWidth;
    final hasPeople = mayHavePeople && PeopleSidebar.isOpen(widget.settings);
    final people = PeopleSidebar(
      session: _session,
      settings: widget.settings,
      channel: _peopleChannel,
      room: peopleRoom,
    );
    final list = SizedBox(
      width: listWidth,
      child: ColoredBox(
        color: palette.list,
        child: Column(
          children: [
            Expanded(
              child: _pane == _Pane.server && !_isTool
                  ? ServerSettingsList(session: _session, open: _serverPlace)
                  : _pane == _Pane.settings
                  ? SettingsList(
                      hasHotkeys: _hotkeys != null,
                      hasSoundboard: _board != null,
                      hasWhispers: _whispers != null,
                      hasGames: _session.games != null || _session.hasMyGames,
                      hasCardDecoding: CardDecoding.here != null,
                      hasPauseCard:
                          widget.settings.triesLater &&
                          canShare(_session.calls, widget.settings),
                      hasTray: Tray.here != null,
                      hasStart: _session.triesLater,
                      hasDirect: _hasDirect,
                      hasStatuses: _session.showsStatuses,
                      hasLooks: _session.triesLater,
                      hasControl: _hasControl,
                      hasShortCommands: _session.shortCommands != null,
                      selected: _settingsPage ?? settingsPages.first,
                      onSelected: (page) =>
                          setState(() => _settingsPage = page),
                    )
                  : _channels(hasRoomBeside: hasRoomBeside),
            ),
            // The page of the call has a button for them.
            _callBar(
              hasActivities: false,
              isCallPageOpen:
                  pane == null &&
                  (!hasSide || isSideBeside) &&
                  _session.channel?.id == _session.callChannel?.id,
            ),
          ],
        ),
      ),
    );
    final main = Expanded(
      child: Column(
        children: [
          _notices(),
          Expanded(
            child: Backdrop(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child:
                        pane ??
                        (hasSide && !isSideBeside
                            ? _sideView(isPhone: false, mayWiden: mayWiden)
                            : _channelView(
                                isPhone: false,
                                hasRoomBeside: hasRoomBeside,
                                hasDaily: true,
                              )),
                  ),
                  if (beside != null)
                    Expanded(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border(left: BorderSide(color: palette.line)),
                        ),
                        child: _channelPart(
                          _session.server!,
                          beside,
                          onClose: _beside.close,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    return Column(
      children: [
        _TopBar(
          app: widget.app,
          session: _session,
          onSettings: _pane == _Pane.settings
              ? _closePane
              : () => _openSettings(isPhone: false),
          onStreamerMode: () => _showSettings(streamerPage),
          areSettingsOpen: _pane == _Pane.settings,
          onSearch: () => _search(isQuick: false),
          // The button looks for messages, and the key for places.
          switcherKey: _switcherKey,
          onServerSettings: () => _openServerSettings(isPhone: false),
          onServer: _closePane,
          onPeople: mayHavePeople
              ? () => PeopleSidebar.setOpen(widget.settings, isOpen: !hasPeople)
              : () => _showPeople(of: _peopleChannel),
          arePeopleOpen: hasPeople,
        ),
        _lockdownLine(),
        Expanded(
          child: _withBoard(
            palette,
            width,
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (palette.look.side == ListSide.left)
                  list
                else if (hasPeople)
                  people,
                main,
                if (hasSide && isSideBeside)
                  Container(
                    width: sideWidth,
                    decoration: BoxDecoration(
                      border: Border(left: BorderSide(color: palette.line)),
                    ),
                    child: _sideView(isPhone: false, mayWiden: mayWiden),
                  ),
                if (palette.look.side == ListSide.right)
                  list
                else if (hasPeople)
                  people,
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Lays the soundboard over [below], beside the call.
  Widget _withBoard(Palette palette, double width, Widget below) {
    final card = _boardCard();
    const beside = 312.0;
    final isLeft = palette.look.side == ListSide.left;
    return Stack(
      fit: StackFit.expand,
      children: [
        below,
        if (card != null)
          Positioned(
            top: 12,
            bottom: 96,
            left: isLeft ? beside : null,
            right: isLeft ? null : beside,
            width: min(560, width - beside - 12),
            child: Align(alignment: Alignment.bottomCenter, child: card),
          ),
      ],
    );
  }

  /// Whether nothing stands in front of the channels. Null while they load.
  bool? get _mayTour {
    if (_session.server == null || _session.problem != null) return null;
    final isPhone =
        MediaQuery.sizeOf(context).width < phoneWidth ||
        showsPhoneInterface(widget.settings);
    return _pane == _Pane.channel &&
        _session.callChannel == null &&
        !(isPhone && _isChannelOpen);
  }

  bool _hasForTour(TourStop stop) {
    final channels = _session.server?.channels ?? const <Channel>[];
    return switch (stop) {
      TourStop.talk => channels.any(_session.mayTalkIn),
      TourStop.write => channels.any(
        (one) => one.kind == ChannelKind.text && one.may('send_messages'),
      ),
      TourStop.share =>
        canShare(_session.calls, widget.settings) &&
            channelsToStreamIn(_session).isNotEmpty,
      TourStop.settings => true,
    };
  }

  void _tourAgain() {
    setState(() {
      _pane = _Pane.channel;
      _isChannelOpen = false;
    });
    _tour.again();
  }

  /// Notes that point at parts of [child].
  Widget _withTour(Widget child) => TourScope(
    tour: _tour,
    isInCall: _session.callChannel != null,
    onAgain: _session.server == null ? null : _tourAgain,
    child: TourLayer(
      tour: _tour,
      mayShow: _mayTour,
      isPhone: MediaQuery.sizeOf(context).width < phoneWidth,
      has: _hasForTour,
      onTestMicrophone: () => _showSettings(soundPage),
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) => LineLinks(
    open: widget.settings.triesLater ? _openLine : null,
    child: ListenableBuilder(
      listenable: Listenable.merge([_session, widget.settings]),
      builder: (context, child) => _withTour(child!),
      child: _page(context),
    ),
  );

  Widget _page(BuildContext context) {
    final palette = context.palette;
    _isKeyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Scaffold(
      body: CallSpotScope(
        spots: _callSpots,
        child: _LiveOver(
          big: _big,
          news: widget.notifications.liveNews,
          onWatch: _watchLive,
          onRoom: (hasRoom) => widget.notifications.hasRoomForCards = hasRoom,
          onClose: _closeLive,
          child: ListenableBuilder(
            listenable: Listenable.merge([
              _session,
              _session.tournaments,
              widget.settings,
              _table,
              _keptBoards,
            ]),
            builder: (context, _) => ServerNavigation(
              open: _openServer,
              openMessage: _openMessage,
              openShortCommands: () => _showSettings(shortCommandsPage),
              openOwnDays: () => _showSettings(profilePage),
              child: CountersScope(
                show: _showCounters,
                kept: usesPhoneInterfaces ? null : widget.app.keptCounters,
                hotkeys: _hotkeys,
                child: TasksScope(
                  show: _showTasks,
                  child: PinsScope(
                    show: _hasPins ? _showPins : null,
                    child: DecisionsScope(
                      show: _session.showsDecisions ? _showDecisions : null,
                      child: ChannelCopiesScope(
                        copies: widget.settings.triesLater ? _copies : null,
                        child: VoiceMessageScope(
                          isOn: widget.settings.triesNext,
                          voice: _session.voice,
                          player: _voicePlayer,
                          child: SoundboardScope(
                            board: _board,
                            hotkeys: _hotkeys,
                            child: ProgramsScope(
                              programs: _programs,
                              openPage: _hasControl
                                  ? () => _showSettings(controlPage)
                                  : null,
                              child: WhisperScope(
                                whispers: _whispers,
                                child: _callPlaces(
                                  sheet: _sheet,
                                  child: ScreenshotTaker(
                                    take: _screenshotFromMenu,
                                    child: LeftBehindQuestion(
                                      session: _session,
                                      child: LayoutBuilder(
                                        key: _inside,
                                        builder: (context, box) {
                                          _session.hasRoomForThread =
                                              box.maxWidth >= 1040;
                                          final isNarrow =
                                              box.maxWidth < phoneWidth;
                                          if (showsPhoneInterface(
                                            widget.settings,
                                          )) {
                                            final chosen = chosenInterface(
                                              widget.settings,
                                            )!;
                                            if (chosen != _broken) {
                                              final isInSettings =
                                                  _pane == _Pane.settings ||
                                                  _pane == _Pane.server;
                                              // On a tablet the settings stay as they are, also while someone
                                              // tries one interface after the other in them.
                                              return isInSettings && !isNarrow
                                                  ? _desktop(
                                                      palette,
                                                      box.maxWidth,
                                                    )
                                                  : _phone(palette, chosen);
                                            }
                                          }
                                          final (shown, chosen) = _interfaceFor(
                                            box.biggest,
                                          );
                                          if (shown != null) {
                                            _isEdgeBack = shown.isEdgeBar;
                                            return _interface(
                                              palette,
                                              shown,
                                              box.biggest,
                                            );
                                          }
                                          if (_isEdgeBack &&
                                              box.maxWidth < 300) {
                                            return _EdgeGoesBack(
                                              onLate: () => setState(
                                                () => _isEdgeBack = false,
                                              ),
                                            );
                                          }
                                          _isEdgeBack = false;
                                          if (isNarrow) return _phone(palette);
                                          final normal = _desktop(
                                            palette,
                                            box.maxWidth,
                                          );
                                          // While a server loads or can't be reached, it says so itself.
                                          if (chosen == null ||
                                              !chosen.isBigScreen &&
                                                  chosen != _broken &&
                                                  (_session.server == null ||
                                                      _session.problem !=
                                                          null)) {
                                            return normal;
                                          }
                                          final mayGoBack =
                                              widget.settings.isTv &&
                                              chosen.isBigScreen &&
                                              chosen != _broken;
                                          return PopScope(
                                            canPop: !mayGoBack,
                                            onPopInvokedWithResult:
                                                (didPop, _) {
                                                  if (!didPop) {
                                                    _backToInterface();
                                                  }
                                                },
                                            child: Column(
                                              children: [
                                                NormalForNow(
                                                  interface: chosen,
                                                  problem: chosen == _broken
                                                      ? _whyBroken
                                                      : null,
                                                  fits: _fits(
                                                    chosen,
                                                    box.biggest,
                                                  ),
                                                  onBack: _backToInterface,
                                                ),
                                                Expanded(child: normal),
                                              ],
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Hides the cameras of the others in the call, or shows them again. Nothing while there are
/// none.
class _CamerasButton extends StatelessWidget {
  const _CamerasButton({
    required this.session,
    required this.settings,
    required this.onShow,
    required this.isPhone,
  });

  final Session session;
  final Settings settings;
  final VoidCallback onShow;
  final bool isPhone;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.calls.cameras,
    builder: (context, _) {
      final others = session.camerasOfCall.where((camera) => !camera.isMine);
      if (others.isEmpty) return const SizedBox.shrink();
      final areAway =
          settings.hidesCameras ||
          others.every((camera) => camera.sign == CameraSign.notLoaded);
      final words = areAway ? 'Show cameras' : 'Hide cameras';
      final icon = Icon(
        areAway ? Icons.visibility_outlined : Icons.visibility_off_outlined,
      );
      final press = areAway ? onShow : () => settings.hidesCameras = true;
      return isPhone || hasLargeText(context)
          ? IconButton(tooltip: words, onPressed: press, icon: icon)
          : OutlinedButton.icon(
              onPressed: press,
              icon: icon,
              label: Text(words),
            );
    },
  );
}

/// The servers as tabs, the app's settings, and the person's own menu.
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.app,
    required this.session,
    required this.onSettings,
    required this.onStreamerMode,
    required this.onSearch,
    this.switcherKey,
    required this.onServerSettings,
    this.onServer,
    this.onPeople,
    this.arePeopleOpen = false,
    this.areSettingsOpen = false,
    this.isPhone = false,
  });

  final AppModel app;
  final Session session;
  final VoidCallback onSettings;

  /// Opens the page about streamer mode.
  final VoidCallback onStreamerMode;
  final VoidCallback onSearch;
  final VoidCallback onServerSettings;

  /// The key that opens the quick switcher. Null for people who don't have it.
  final String? switcherKey;

  /// Called when a server is chosen.
  final VoidCallback? onServer;

  /// Opens and closes the list of people. Null where it is somewhere else.
  final VoidCallback? onPeople;
  final bool arePeopleOpen;
  final bool areSettingsOpen;
  final bool isPhone;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final streamer = StreamerScope.maybeOf(context);
    return Material(
      color: palette.bar,
      child: Padding(
        padding: EdgeInsets.only(
          top: palette.barTop + MediaQuery.paddingOf(context).top,
          left: 18,
          right: 8,
        ),
        child: Row(
          children: [
            if (!isPhone) ...[const Mark(width: 44), const SizedBox(width: 20)],
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final server in session.servers)
                      () {
                        final isOpen = server.id == session.serverId;
                        final hasUnread =
                            !isOpen && session.hasUnread(server.id);
                        return BarTab(
                          text: server.name,
                          label:
                              '${server.name}, server'
                              '${hasUnread ? ', unread' : ''}',
                          isOpen: isOpen,
                          hasUnread: hasUnread,
                          menu: isOpen
                              ? serverMenu(
                                  context,
                                  session,
                                  onSettings: onServerSettings,
                                )
                              : const [],
                          menuButton: isPhone ? 'Menu of ${server.name}' : null,
                          onTap: () {
                            session.selectServer(server.id);
                            onServer?.call();
                          },
                        );
                      }(),
                    // The call that this person is in as a guest, on whatever server.
                    if (app.visit?.stay case final stay?
                        when !app.visit!.isOver)
                      BarTab(
                        icon: guestIcon,
                        text: stay.channelName,
                        label: '${stay.channelName}, as a guest',
                        onTap: app.showVisit,
                      ),
                    IconButton(
                      tooltip: 'Add a server',
                      color: palette.listMuted,
                      onPressed: () => showAddServerDialog(
                        context,
                        session,
                        onPass: app.openGuestLink,
                      ),
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
              ),
            ),
            if (streamer?.isOn ?? false)
              IconButton(
                tooltip: 'Streamer mode is on',
                color: palette.listText,
                onPressed: onStreamerMode,
                icon: const Icon(Icons.visibility_off_outlined),
              ),
            if (session.server != null) ...[
              IconButton(
                tooltip: switcherKey == null
                    ? 'Search'
                    : 'Search messages\n'
                          '$switcherKey jumps to a channel or person',
                color: palette.listText,
                onPressed: onSearch,
                icon: const Icon(Icons.search),
              ),
              if (onPeople case final onPeople?)
                IconButton(
                  tooltip: 'People',
                  isSelected: arePeopleOpen,
                  color: palette.listText,
                  style: IconButton.styleFrom(
                    backgroundColor: arePeopleOpen ? palette.selection : null,
                  ),
                  onPressed: onPeople,
                  icon: const Icon(Icons.people_outline),
                ),
            ],
            TourTarget(
              stop: TourStop.settings,
              child: _SettingsButton(
                onPressed: onSettings,
                isOpen: areSettingsOpen,
                hasWord: !isPhone && !hasLargeText(context),
              ),
            ),
            const SizedBox(width: 4),
            OwnMenu(
              session: session,
              onSignOut: () => unawaited(signOutOf(context, app, session)),
              isPhone: isPhone,
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens the settings of the app. The word beside the gear tells it apart from the
/// gears of a server and a channel.
class _SettingsButton extends StatelessWidget {
  const _SettingsButton({
    required this.onPressed,
    required this.isOpen,
    required this.hasWord,
  });

  final VoidCallback onPressed;
  final bool isOpen;
  final bool hasWord;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    const tip = 'Null9 settings';
    const icon = Icon(Icons.settings_outlined);
    final background = isOpen ? palette.selection : null;
    if (!hasWord) {
      return IconButton(
        tooltip: tip,
        isSelected: isOpen,
        color: palette.listText,
        style: IconButton.styleFrom(backgroundColor: background),
        onPressed: onPressed,
        icon: icon,
      );
    }
    return Semantics(
      selected: isOpen,
      child: Tooltip(
        message: tip,
        child: TextButton.icon(
          style: TextButton.styleFrom(
            foregroundColor: palette.listText,
            iconColor: palette.listText,
            iconSize: 24,
            backgroundColor: background,
          ),
          onPressed: onPressed,
          icon: icon,
          label: const Text('Settings'),
        ),
      ),
    );
  }
}

class _NoServers extends StatelessWidget {
  const _NoServers({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 448),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 20,
          children: [
            Text(
              'You are not in a server yet',
              style: context.palette.heading(26),
            ),
            ServerAdder(session: session),
          ],
        ),
      ),
    ),
  );
}

class _NewServer extends StatelessWidget {
  const _NewServer({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(28),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 20,
        children: [
          Text('Your server is ready', style: context.palette.heading(34)),
          Text(
            'All it needs now is people.',
            style: TextStyle(fontSize: 17, color: context.palette.muted),
          ),
          InviteMaker(session: session),
        ],
      ),
    ),
  );
}

/// What a gamepad does to the call, whichever view is shown.
class _BigHome implements BigHome {
  _BigHome(this._state);

  final _HomeScreenState _state;
  Session get _session => _state._session;

  @override
  Future<void> Function()? get mute => _state._callActions.mute;

  @override
  Future<void> Function()? get deafen => _state._callActions.deafen;

  @override
  bool get holdsToTalk =>
      _session.voice.settings.mode == VoiceMode.pushToTalk &&
      _session.calls.state.value.phase == CallPhase.inCall &&
      !_session.calls.state.value.isMuted &&
      _state._callActions.mute != null;

  @override
  void hold(bool isHeld) => _session.voice.hold(isHeld);

  @override
  void letGo() => _session.voice.letGo();

  @override
  void backToBig() => _state._backToInterface();
}

/// Counts down to the next try.
class _OfflineNote extends StatefulWidget {
  const _OfflineNote({required this.session, required this.retryAt});

  final Session session;
  final DateTime retryAt;

  @override
  State<_OfflineNote> createState() => _OfflineNoteState();
}

class _OfflineNoteState extends State<_OfflineNote> {
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.retryAt.difference(DateTime.now()).inSeconds;
    return Note(
      text: [
        'Chat is offline.',
        if (widget.session.callChannel != null) 'Your call is still going.',
        left > 0 ? 'Trying again in $left seconds.' : 'Trying again now.',
      ].join(' '),
      action: OutlinedButton(
        onPressed: widget.session.tryNow,
        child: const Text('Try now'),
      ),
    );
  }
}

/// Stands in the window of an edge bar for the moment until it is as wide as before.
class _EdgeGoesBack extends StatefulWidget {
  const _EdgeGoesBack({required this.onLate});

  /// The window was this narrow before the bar too.
  final VoidCallback onLate;

  @override
  State<_EdgeGoesBack> createState() => _EdgeGoesBackState();
}

class _EdgeGoesBackState extends State<_EdgeGoesBack> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 500), () => widget.onLate());
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(color: context.palette.bar);
}

/// The cards about streams, over the app. The big screen has them among its messages instead,
/// where a gamepad can reach them.
class _LiveOver extends StatelessWidget {
  const _LiveOver({
    required this.big,
    required this.news,
    required this.onWatch,
    required this.onClose,
    required this.onRoom,
    required this.child,
  });

  final BigScreen? big;
  final ValueListenable<List<LiveNews>> news;
  final void Function(LiveNews news) onWatch;
  final void Function(LiveNews news, {required bool isSeen}) onClose;
  final void Function(bool hasRoom) onRoom;
  final Widget child;

  static final _none = ValueNotifier<List<LiveNews>>(const []);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([big]),
    builder: (context, child) => LiveCards(
      news: big?.isShown ?? false ? _none : news,
      onWatch: onWatch,
      onRoom: onRoom,
      onClose: onClose,
      child: child!,
    ),
    child: child,
  );
}
