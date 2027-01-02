import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/live_updates.dart';
import '../api/models.dart';
import '../call/call_service.dart';
import '../channel_copy/save_copy_dialog.dart';
import '../guests/guest_mark.dart';
import '../guests/models.dart';
import '../guests/passes.dart';
import '../call_signs/knock_parts.dart';
import '../call_signs/sign_parts.dart';
import '../events/event_clock.dart';
import '../events/event_words.dart';
import '../game_shelf/shelf_words.dart' show gamesIcon;
import '../notifications/mutes.dart';
import '../notifications/notification_settings.dart';
import '../permissions/call_moderation.dart';
import '../permissions/models.dart';
import '../permissions/navigation.dart';
import '../permissions/place_dialogs.dart';
import '../permissions/ranks.dart';
import '../permissions/moderation_part.dart';
import '../permissions/server_settings.dart';
import '../profiles/person_name.dart';
import '../profiles/person_picture.dart';
import '../recording/recording_parts.dart';
import '../recording/recordings.dart';
import '../soundboard/soundboard_scope.dart';
import '../state/call_volumes.dart';
import '../state/closed.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../stream_details/person_connection.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import '../tour/tour.dart';
import '../type_to_talk/reading_sign.dart';
import '../whispers/whisper_parts.dart';
import '../whispers/whispers.dart';
import 'arrange_channels.dart';
import 'caller_menu.dart';
import 'caller_sign.dart';
import 'channel_drag.dart';
import 'channel_look.dart';
import '../incidents/broken_now.dart';
import 'closed_sign.dart';
import 'parts.dart' show flatIconButton, hasLargeText;
import 'channel_settings.dart';
import 'menu_gestures.dart';
import 'menu_parts.dart';
import 'server_dialogs.dart';
import 'spacers.dart';
import 'temporary_channel.dart';
import 'trust_sign.dart';
import 'watch_parts.dart';
import '../game_servers/game_server_watch.dart';
import '../game_servers/game_server_words.dart';

/// Channels under one heading. New ones made there have its [kind] and [group].
typedef ChannelSection = ({
  String title,
  ChannelKind kind,
  Group? group,
  List<Channel> channels,
});

/// The channels of [server] under their headings, in the order of the list.
List<ChannelSection> channelSections(Session session, ServerDetails server) {
  final broken = brokenChannels(session, server);
  List<Channel> of(ChannelKind kind, String? groupId) => [
    for (final channel in server.channels)
      if (channel.kind == kind &&
          channel.groupId == groupId &&
          !broken.contains(channel))
        channel,
  ];
  return [
    if (broken.isNotEmpty)
      (
        title: brokenHeading,
        kind: ChannelKind.text,
        group: null,
        channels: broken,
      ),
    for (final (title, kind) in [
      ('Voice', ChannelKind.voice),
      ('Text', ChannelKind.text),
    ])
      (title: title, kind: kind, group: null, channels: of(kind, null)),
    for (final group in server.groups)
      (
        title: group.name,
        kind: ChannelKind.voice,
        group: group,
        channels: [
          ...of(ChannelKind.voice, group.id),
          ...of(ChannelKind.text, group.id),
        ],
      ),
  ];
}

/// The channels for what is broken now on [server]. They stand above all others.
List<Channel> brokenChannels(Session session, ServerDetails server) => [
  if (session.showsIncidentsOn(server.id))
    for (final (:text, :voice) in brokenOn(server)) ...[text, ?voice],
];

/// The channels and spacers of the server on screen, voice first. Groups come last, each
/// under its own name, with the groups in it.
class ChannelList extends StatefulWidget {
  const ChannelList({
    super.key,
    required this.session,
    required this.settings,
    required this.recordings,
    this.whispers,
    required this.volumes,
    required this.notifications,
    required this.onSelected,
    required this.onShown,
    required this.onThreads,
    required this.onEvents,
    required this.onStreams,
    required this.onGames,
    required this.onFindGame,
    this.onRequests,
    required this.onSettings,
    required this.onTool,
    this.openTool,
    this.onBeside,
    this.onPeople,
    this.above,
    this.isElsewhere = false,
    this.isInThreads = false,
    this.isInEvents = false,
    this.isInStreams = false,
    this.isInGames = false,
    this.isInRequests = false,
    this.showSelection = true,
  });

  final Session session;
  final Settings settings;
  final Recordings recordings;
  final CallVolumes volumes;

  /// The list has to be built again when these change.
  final NotificationSettingsStore notifications;

  /// Null on a phone.
  final Whispers? whispers;

  /// Called when a channel is clicked, which joins the call in a voice channel.
  final void Function(Channel channel) onSelected;

  /// Called to look at a voice channel without joining its call.
  final void Function(Channel channel) onShown;

  /// Opens the list of followed threads.
  final VoidCallback onThreads;
  final VoidCallback onEvents;

  /// Opens the list of streams.
  final VoidCallback onStreams;

  /// Opens the page "Games".
  final VoidCallback onGames;

  /// The same with the people in the call of a channel.
  final void Function(Channel channel) onFindGame;

  /// Opens the page to ask for films and series. Null where the server has none.
  final VoidCallback? onRequests;

  /// Opens the settings of the server.
  final VoidCallback onSettings;

  /// Opens a page of that part.
  final void Function(ServerPlace place) onTool;

  /// The one that is on screen.
  final ServerPlace? openTool;

  /// Opens a channel beside the one on screen. Null where there is no room for two.
  final void Function(Channel channel)? onBeside;

  /// Shows who is on the server. Null where another button does that.
  final VoidCallback? onPeople;

  /// Stands above the channels.
  final Widget? above;

  /// Whether something from [above] is on screen.
  final bool isElsewhere;
  final bool isInThreads;
  final bool isInEvents;
  final bool isInStreams;
  final bool isInGames;
  final bool isInRequests;
  final bool showSelection;

  @override
  State<ChannelList> createState() => _ChannelListState();
}

class _ChannelListState extends State<ChannelList> {
  late final _drag = ChannelDrag(
    server: () => session.server,
    onDropped: (place, spot) => _arrange(
      (it) => it.put(
        place,
        groupId: spot.groupId,
        after: spot.after,
        kind: spot.kind,
      ),
    ),
  );

  /// The channel, group or heading whose name is a text field now.
  Movable? _renamed;

  /// The last one, which gets the focus back afterwards.
  Movable? _wasRenamed;
  final _renamedFocus = FocusNode();

  FocusNode? _focusOf(Movable place) =>
      place == _wasRenamed ? _renamedFocus : null;

  void _closeName({required bool keepsFocus}) {
    setState(() {
      _wasRenamed = _renamed;
      _renamed = null;
    });
    if (!keepsFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _renamedFocus.requestFocus();
    });
  }

  Session get session => widget.session;

  static const _closedGroup = 'closed_group.';

  /// Where it is kept that someone closed [group], or the heading for [kind] outside every
  /// group. Each has a choice of its own, so that two devices don't undo each other's.
  static String _closedName(String serverId, ChannelKind kind, Group? group) =>
      '$_closedGroup$serverId.${group?.id ?? kind.name}';

  bool _isClosed(String name) => widget.settings.choice<bool>(name) ?? false;

  /// The groups that were closed at the last look, of every server.
  late Set<String> _closed = _closedNow;
  Set<String> get _closedNow =>
      widget.settings.choicesWith(_closedGroup).where(_isClosed).toSet();

  void _onSettings() {
    final closed = _closedNow;
    if (setEquals(closed, _closed)) return;
    setState(() => _closed = closed);
  }

  @override
  void initState() {
    super.initState();
    widget.settings.addListener(_onSettings);
  }

  /// The channel of this person's call when the list was last built.
  String? _callId;

  /// Whether the list keeps that channel in sight. Not after the person scrolled away from it.
  bool _followsCall = false;

  /// Whether the list scrolls by itself now.
  bool _isFollowing = false;

  /// Whether every row is made for one frame, because the channel is too far away to have one.
  bool _makesAll = false;

  /// The channels with everyone in their calls.
  final _callKeys = <String, GlobalKey>{};
  GlobalKey _callKey(String channelId) =>
      _callKeys.putIfAbsent(channelId, GlobalKey.new);

  /// How many people are kept in sight with the channel.
  static const _peopleInSight = 3;

  void _watchCall() {
    final id = session.callChannel?.id;
    if (id == _callId) return;
    _callId = id;
    _followsCall = id != null;
    if (_followsCall) _followLater();
  }

  /// Whether a text field stands in place of that channel now.
  bool get _isCallRenamed => switch (_callId) {
    final id? => _renamed == Place.channel(id),
    null => false,
  };

  void _followLater() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _follow());

  /// Scrolls no further than it takes to see this person's channel and the first people in it.
  void _follow() {
    if (!mounted) return;
    final wasMade = _makesAll;
    if (!_followsCall || _isCallRenamed) {
      if (wasMade) setState(() => _makesAll = false);
      return;
    }
    if (_callPlace() case (final position, final least, final most)?) {
      _isFollowing = true;
      if (position.pixels < least || position.pixels > most) {
        position.jumpTo(position.pixels < least ? least : most);
      }
      _isFollowing = false;
    } else if (!wasMade &&
        (session.server?.channels.any((one) => one.id == _callId) ?? false)) {
      setState(() => _makesAll = true);
      return _followLater();
    } else if (wasMade) {
      // The list has no row for it.
      _followsCall = false;
    }
    if (wasMade) setState(() => _makesAll = false);
  }

  /// Between which places of the list all of that is in sight. Null while it has no row.
  (ScrollPosition, double, double)? _callPlace() {
    final context = _callKeys[_callId]?.currentContext;
    final box = context?.findRenderObject();
    if (context == null || box is! RenderFlex || !box.hasSize) return null;
    final position = Scrollable.of(context).position;
    final last = box.getChildrenAsList().take(1 + _peopleInSight).last;
    final rows =
        Offset.zero &
        Size(
          box.size.width,
          (last.parentData! as FlexParentData).offset.dy + last.size.height,
        );
    final viewport = RenderAbstractViewport.of(box);
    double at(double alignment) => viewport
        .getOffsetToReveal(box, alignment, rect: rows)
        .offset
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    final top = at(0);
    // Where not all of it fits, the channel itself counts.
    return (position, min(at(1), top), top);
  }

  bool _onScrolled(ScrollUpdateNotification scrolled) {
    // A text field in the list scrolls too.
    if (scrolled.depth > 0 ||
        _isFollowing ||
        _callId == null ||
        _isCallRenamed) {
      return false;
    }
    _followsCall = switch (_callPlace()) {
      (final position, final least, final most)? =>
        position.pixels >= least && position.pixels <= most,
      null => false,
    };
    return false;
  }

  /// The call panel took some of the room, or rows came or went.
  bool _onResized(ScrollMetricsNotification resized) {
    // Until that frame, the row may still be missing.
    if (resized.depth == 0 && !_makesAll) _follow();
    return false;
  }

  /// The rows of channels without a call, each with everything that it was made from. The
  /// next build uses them again where that is still the same. Whatever a row shows or
  /// offers must be in there, or come from something that the row listens to.
  Map<String, (Object, Widget)> _rows = {};

  @override
  void dispose() {
    widget.settings.removeListener(_onSettings);
    _drag.dispose();
    _renamedFocus.dispose();
    super.dispose();
  }

  void _arrange(Future<void> Function(Arranger arranger) action) =>
      unawaited(action(Arranger(context, session)));

  /// Who is in the call in [channel], by name.
  List<(String, String, Caller)> _callersOf(Channel channel) => [
    for (final MapEntry(key: id, value: caller)
        in session.callers(channel.id).entries)
      (id, session.nameOf(id), caller),
  ]..sort((a, b) => a.$2.toLowerCase().compareTo(b.$2.toLowerCase()));

  /// Someone in the call in [channel], as far as this device knows.
  Widget _callerRow(
    BuildContext context,
    Channel channel,
    String id,
    String name,
    Caller caller,
  ) {
    final session = widget.session;
    final isInCall = channel.id == session.callChannel?.id;
    // A whisper can reach the other channels too.
    final isInServerCall = session.serverId == session.callServerId;
    final state = session.calls.state.value;
    final playing = !isInCall
        ? null
        : state.people
              .where(
                (person) =>
                    person.userId == id &&
                    person.isPlayingSound &&
                    person.volume > 0,
              )
              .firstOrNull;
    return _CallerRow(
      session: session,
      volumes: widget.volumes,
      id: id,
      name: name,
      colour: context.palette.roleOnList(session.colourRoleOf(id)?.color),
      caller: caller,
      channel: channel,
      isQuieter:
          isInCall &&
          id != session.account.id &&
          state.isPriorityHeard &&
          !caller.isPriority,
      sound: switch (playing) {
        null => null,
        CallPerson(isReadingOut: true) => 'Reads out',
        _ =>
          (id == session.account.id
                  ? SoundboardScope.of(context)?.playing?.name
                  : null) ??
              'Playing a sound',
      },
      isReadingOut: playing?.isReadingOut ?? false,
      isTalking: session.isTalkingIn(channel.id, id),
      closed: session.closedIn(channel.id, id),
      badConnection: switch (session.connectionOf(channel.id, id)) {
        final details? when details.problem != null => connectionInWords(
          details,
        ),
        _ => null,
      },
      sign: callerSignOf(session, channel, id),
      whisper: !isInServerCall
          ? null
          : widget.whispers?.isWhisperingToMe(id) ?? false
          ? 'Whispering to you'
          : widget.whispers?.hearsMe(id) ?? false
          ? 'Hears you'
          : null,
      isRecording:
          caller.isRecording || isInCall && widget.recordings.isRecording(id),
      isMissing:
          isInCall &&
          state.people.any(
            (person) =>
                person.userId == id && widget.recordings.isMissing(person.id),
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    _watchCall();
    final palette = context.palette;
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    final server = session.server;
    if (server == null) {
      return Center(
        child: Text(
          session.servers.isEmpty && session.problem == null
              ? ''
              : 'Loading channels…',
          style: TextStyle(color: palette.listMuted),
        ),
      );
    }

    // Who manages one group can add channels to that group only.
    bool mayMakeIn(Group? group) =>
        (group?.permissions ?? server.permissions).contains('make_channels');
    bool mayArrange(Group? group) =>
        (group?.permissions ?? server.permissions).contains('arrange_channels');
    MenuAction maker(String where, ChannelKind kind, Group? group) {
      final isVoice = kind == ChannelKind.voice;
      final kindName = isVoice ? 'voice' : 'text';
      return MenuAction(
        isVoice ? Icons.volume_up_outlined : Icons.tag,
        'Make a $kindName channel$where',
        () => showChannelDialog(
          context,
          session,
          kind: kind,
          groupId: group?.id,
          onOpen: widget.onShown,
        ),
      );
    }

    /// Every kind of new channel in [group], or outside every group.
    List<MenuAction> makers(Group? group) => [
      if (mayMakeIn(group))
        for (final kind in [ChannelKind.voice, ChannelKind.text])
          maker(group == null ? '' : ' in ${group.name}', kind, group),
      if (group != null && mayMakeTemporary(group))
        MenuAction(
          Icons.timer_outlined,
          'Make a temporary channel in ${group.name}',
          () => showTemporaryWindow(
            context,
            session,
            group,
            onOpen: widget.onShown,
          ),
        ),
    ];

    /// What is new in there would not be seen otherwise.
    void open(ChannelKind kind, Group? group) {
      final closedName = _closedName(server.id, kind, group);
      if (_isClosed(closedName)) widget.settings.setChoice(closedName, null);
    }

    MenuAction spacerMaker(
      String text,
      ChannelKind kind,
      Group? group,
      String? after, {
      String? spoken,
    }) => MenuAction(Icons.horizontal_rule, text, spoken: spoken, () {
      open(kind, group);
      unawaited(
        showNewSpacer(
          context,
          session,
          kind: kind,
          groupId: group?.id,
          after: after,
        ),
      );
    });

    // Someone who cannot see a group would not see its spacers either.
    bool maySpace(Group? group) =>
        mayArrange(group) &&
        (group?.permissions.contains('view_channel') ?? true);

    /// What can be done with a channel, a spacer or a group itself.
    List<MenuAction> arrangers(
      Movable place,
      String name, {
      bool hasName = true,
      bool moves = true,
    }) => [
      if (hasName)
        MenuAction(
          Icons.edit_outlined,
          'Rename',
          () => setState(() => _renamed = place),
          spoken: 'Rename $name',
        ),
      for (final (text, icon, isUp) in const [
        ('up', Icons.arrow_upward, true),
        ('down', Icons.arrow_downward, false),
      ])
        if (moves && stepAfter(server, place, isUp: isUp) != null)
          MenuAction(
            icon,
            'Move $text',
            () => _arrange((it) => it.step(place, isUp: isUp)),
            spoken: 'Move $name $text',
          ),
    ];
    MenuAction deleter(Place place, String name) => MenuAction(
      Icons.delete_outline,
      'Delete',
      () => unawaited(deletePlace(context, session, place)),
      spoken: 'Delete $name',
    );

    /// [kind] and [after] say where a new spacer goes.
    List<List<MenuAction>> groupActions(
      Group? group,
      ChannelKind kind, {
      String? after,
    }) => [
      [
        if (group != null && mayArrange(group)) ...[
          ...arrangers(Place.group(group.id), group.name),
          if (groupsFor(server, group).isNotEmpty)
            MenuAction(
              Icons.drive_file_move_outline,
              'Move to a group',
              spoken: 'Move ${group.name} to a group',
              () => _arrange((it) => it.chooseParent(group)),
            ),
        ],
      ],
      [
        ...makers(group),
        if (maySpace(group)) spacerMaker('Add a spacer', kind, group, after),
        if (group != null &&
            group.parentId == null &&
            server.hasInnerGroups &&
            mayArrange(group))
          MenuAction(
            Icons.create_new_folder_outlined,
            'Make a group in ${group.name}',
            () {
              open(kind, group);
              unawaited(makeGroup(context, session, parent: group));
            },
          ),
        if (group?.parentId == null && mayArrange(null))
          MenuAction(
            Icons.create_new_folder_outlined,
            'Make a group',
            () => unawaited(makeGroup(context, session)),
          ),
      ],
      if (group == null && kind == ChannelKind.text)
        muteAllActions(context, widget.notifications, serverId: server.id),
    ];
    Mute? muteOf(Channel channel) => channel.kind == ChannelKind.text
        ? Mute.of(
            widget.notifications,
            serverId: server.id,
            channelId: channel.id,
          )
        : null;
    MenuAction? groupDeleter(Group? group) => group != null && mayArrange(group)
        ? deleter(Place.group(group.id), group.name)
        : null;
    List<List<MenuAction>> channelActions(Channel channel, Group? group) => [
      if (session.knocks.reasonAt(channel) != null)
        [
          // The page has the words to send, and says what it means.
          MenuAction(
            knockIcon,
            'Knock',
            spoken: 'Knock on ${channel.name}',
            () => widget.onShown(channel),
          ),
        ],
      if (session.comparesGames && channel.kind == ChannelKind.voice)
        [
          MenuAction(
            Icons.videogame_asset_outlined,
            'Find a game',
            spoken: 'Find a game for ${channel.name}',
            () => widget.onFindGame(channel),
          ),
        ],
      if (channel.kind == ChannelKind.text)
        muteChannelActions(
          context,
          widget.notifications,
          serverId: server.id,
          channel: (id: channel.id, name: channel.name),
        ),
      if (session.mayInviteGuests(channel))
        [
          MenuAction(
            guestIcon,
            'Invite a guest',
            spoken: 'Invite a guest into ${channel.name}',
            () =>
                unawaited(showInviteDialog(context, session, guestIn: channel)),
          ),
        ],
      [
        if (channel.temporary != null)
          ...temporaryChanges(context, session, channel)
        else ...[
          if (session.mayEdit(channel) ||
              copiesFor(context, session, channel) != null)
            MenuAction(
              Icons.settings_outlined,
              'Settings',
              spoken: 'Settings for ${channel.name}',
              () => unawaited(
                showChannelSettings(
                  context,
                  session,
                  channel,
                  open: ServerNavigation.of(context),
                ),
              ),
            ),
          ...arrangers(
            Place.channel(channel.id),
            channel.name,
            hasName: channel.may('manage_channels'),
            moves: channel.may('arrange_channels'),
          ),
          if (channel.may('arrange_channels') && server.groups.isNotEmpty)
            MenuAction(
              Icons.drive_file_move_outline,
              'Move to a group',
              spoken: 'Move ${channel.name} to a group',
              () => _arrange((it) => it.chooseGroup(channel)),
            ),
        ],
      ],
      [
        ...makers(group),
        if (maySpace(group) && channel.temporary == null)
          spacerMaker(
            'Add a spacer below',
            spoken: 'Add a spacer below ${channel.name}',
            channel.kind,
            group,
            channel.id,
          ),
      ],
    ];

    /// The same with keys, while something in [child] has the focus.
    Widget keys(Movable? place, {required Widget child, bool hasName = true}) =>
        place == null
        ? child
        : CallbackShortcuts(
            bindings: {
              if (hasName)
                const SingleActivator(LogicalKeyboardKey.f2): () =>
                    setState(() => _renamed = place),
              for (final (key, isUp) in const [
                (LogicalKeyboardKey.arrowUp, true),
                (LogicalKeyboardKey.arrowDown, false),
              ])
                SingleActivator(key, control: true, shift: true): () =>
                    _arrange((it) => it.step(place, isUp: isUp)),
            },
            child: child,
          );

    /// A heading or a channel, which can be dragged and renamed with [place].
    Widget item(
      Object item, {
      required String? groupId,
      required String name,
      required Movable? place,
      required Widget child,
      bool isLast = false,
      bool hasName = true,
      Group? group,
    }) => ArrangeItem(
      key: ValueKey(item),
      drag: _drag,
      item: item,
      groupId: groupId,
      name: name,
      place: _renamed == item ? null : place,
      isLast: isLast,
      outerId: group?.parentId,
      child: place != null && _renamed == place
          ? _NameField(
              name: name,
              maxLength: place is SpacerPlace ? longestHeading : 60,
              onSaved: (name) => Arranger(context, session).rename(place, name),
              onClosed: _closeName,
            )
          : keys(place, hasName: hasName, child: child),
    );

    /// [hidden] are the channels that are not shown below it. A press on it calls [onTap].
    Widget heading(
      String text,
      ChannelKind kind,
      Group? group, {
      required bool isClosed,
      required List<Channel> hidden,
      required VoidCallback? onTap,
    }) => SectionHeading(
      text,
      spoken: group == null ? null : session.pathOf(group),
      isClosed: isClosed,
      inCalls: hidden.fold(
        0,
        (sum, channel) => sum + session.callers(channel.id).length,
      ),
      mentions: hidden.fold(0, (sum, channel) => sum + channel.mentions),
      unread: hidden.fold(0, (sum, channel) => sum + channel.unread),
      actions: [
        ...groupActions(group, kind).expand((some) => some),
        ?groupDeleter(group),
      ],
      onTap: onTap,
    );
    bool isSelected(Channel channel) =>
        widget.showSelection &&
        !widget.isElsewhere &&
        !widget.isInThreads &&
        !widget.isInEvents &&
        !widget.isInStreams &&
        !widget.isInGames &&
        widget.openTool == null &&
        !widget.isInRequests &&
        channel.id == session.channel?.id;
    bool opensBeside(Channel channel) =>
        widget.onBeside != null &&
        (widget.isElsewhere || channel.id != session.channel?.id);
    // What the tour points at: the first channel to talk in, and on a phone to write in.
    final isOnTour = TourScope.maybeOf(context)?.notifier?.isOn ?? false;
    final inOrder = [
      for (final section in channelSections(session, server))
        ...section.channels,
    ];
    final broken = brokenChannels(session, server);
    final firstToTalk = inOrder.where(session.mayTalkIn).firstOrNull;
    final firstToWrite = widget.showSelection
        ? null
        : inOrder
              .where(
                (one) =>
                    one.kind == ChannelKind.text && one.may('send_messages'),
              )
              .firstOrNull;
    TourStop? tourStopOf(Channel channel) => channel.id == firstToTalk?.id
        ? TourStop.talk
        : channel.id == firstToWrite?.id
        ? TourStop.write
        : null;
    // The channels of teams stand a little to the right, below the one that was split.
    String? splitNameOf(Channel channel) => switch (channel.temporary) {
      Temporary(splitFrom: _?) => session.teams.around(channel)?.channel.name,
      _ => null,
    };
    Widget newChannelRow(
      Channel channel,
      Group? group, {
      required bool isLast,
    }) {
      final row = Padding(
        padding: EdgeInsets.only(left: splitNameOf(channel) == null ? 0 : 18),
        child: Column(
          key: _callKey(channel.id),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TourTarget(
              stop: tourStopOf(channel),
              child: ListenableBuilder(
                // It is about this person's own call, and changes with everything in it.
                listenable: Listenable.merge([
                  if (channel.id == session.callChannel?.id) widget.recordings,
                ]),
                builder: (_, _) => _ChannelRow(
                  focusNode: _focusOf(Place.channel(channel.id)),
                  channel: channel,
                  people: session.callers(channel.id).length,
                  splitName: splitNameOf(channel),
                  isRecorded:
                      session
                          .callers(channel.id)
                          .values
                          .any((caller) => caller.isRecording) ||
                      channel.id == session.callChannel?.id &&
                          widget.recordings.isRecorded,
                  // Whoever is there sees the message itself.
                  hasVoiceDraft:
                      !isSelected(channel) && session.hasVoiceDraft(channel.id),
                  line: session.lineOf(channel),
                  nameOf: session.nameOf,
                  isMuted: switch (muteOf(channel)) {
                    Mute.channel || Mute.server => true,
                    Mute.none || null => false,
                  },
                  isSelected: isSelected(channel),
                  isInCall: channel.id == session.callChannel?.id,
                  isJoining: session.isJoining(channel),
                  joins: session.canJoin(channel),
                  moves: session.callChannel != null,
                  onTap: () => widget.onSelected(channel),
                  onShown: () => widget.onShown(channel),
                  onBeside: opensBeside(channel)
                      ? () => widget.onBeside?.call(channel)
                      : null,
                  actions: channelActions(channel, group),
                  deleter: channel.may('delete_channels')
                      ? deleter(Place.channel(channel.id), channel.name)
                      : null,
                ),
              ),
            ),
            for (final (id, name, caller) in _callersOf(channel))
              ListenableBuilder(
                // An open menu stays with its person when others come and go.
                key: ValueKey(id),
                listenable: Listenable.merge([
                  session.codeChecks,
                  session.talking,
                  session.connections,
                  widget.recordings,
                  widget.whispers,
                ]),
                builder: (context, _) =>
                    _callerRow(context, channel, id, name, caller),
              ),
          ],
        ),
      );
      // It stands apart from where it belongs, so nothing is dragged to or from there.
      if (broken.contains(channel)) {
        return KeyedSubtree(key: ValueKey('broken ${channel.id}'), child: row);
      }
      return item(
        Place.channel(channel.id),
        groupId: channel.groupId,
        group: group,
        name: channel.name,
        place: channel.may('arrange_channels') && channel.temporary == null
            ? Place.channel(channel.id)
            : null,
        isLast: isLast,
        child: row,
      );
    }

    final oldRows = _rows;
    _rows = {};
    Widget channelRow(Channel channel, Group? group, {required bool isLast}) {
      Widget build() => newChannelRow(channel, group, isLast: isLast);
      final place = Place.channel(channel.id);
      // Who is in a call, muted or recorded must never be out of date, so a channel with a
      // call is always built again.
      if (session.callers(channel.id).isNotEmpty ||
          channel.id == session.callChannel?.id ||
          channel.temporary != null ||
          place == _renamed ||
          place == _wasRenamed) {
        return build();
      }
      final from = (
        session,
        palette,
        channel,
        server.permissions,
        server.groups,
        isLast: isLast,
        isBroken: broken.contains(channel),
        isSelected: isSelected(channel),
        hasVoiceDraft: session.hasVoiceDraft(channel.id),
        mute: muteOf(channel),
        isJoining: session.isJoining(channel),
        joins: session.canJoin(channel),
        moves: session.callChannel != null,
        opensBeside: opensBeside(channel),
        tourStop: tourStopOf(channel),
        goesUp: stepAfter(server, place, isUp: true) != null,
        goesDown: stepAfter(server, place, isUp: false) != null,
      );
      final row = switch (oldRows[channel.id]) {
        (final old, final row) when old == from => row,
        _ => build(),
      };
      _rows[channel.id] = (from, row);
      return row;
    }

    Widget spacerRow(
      ChannelSpacer spacer,
      Group? group, {
      required bool isLast,
    }) {
      final place = SpacerPlace(spacer.id);
      final name = spacerName(spacer);
      final isHeading = spacer.style == SpacerStyle.heading;
      final deleter = mayArrange(group)
          ? MenuAction(
              Icons.delete_outline,
              'Delete $name',
              () => _arrange((it) => it.deleteSpacer(spacer)),
            )
          : null;
      final actions = [
        if (mayArrange(group)) ...[
          // The window changes what it says, and F2 does so in place.
          ...arrangers(place, name, hasName: false),
          MenuAction(
            Icons.edit_outlined,
            'Change $name',
            () => unawaited(
              showSpacer(
                context,
                session,
                spacer,
                mayMoveTo: [
                  if (mayArrange(null) || group == null) null,
                  for (final group in server.groups)
                    if (maySpace(group)) group.id,
                ],
              ),
            ),
          ),
          spacerMaker('Add a spacer below', spacer.kind, group, spacer.id),
        ],
      ];
      return item(
        place,
        groupId: spacer.groupId,
        group: group,
        name: isHeading
            ? spacer.text
            : spacer.style == SpacerStyle.line
            ? 'Line'
            : 'Gap',
        place: mayArrange(group) ? place : null,
        isLast: isLast,
        hasName: isHeading,
        child: ActionMenu(
          hasKeys: true,
          actions: [actions],
          deleter: deleter,
          builder: (_) => SpacerRow(
            spacer: spacer,
            actions: [...actions, ?deleter],
            focusNode: _focusOf(place),
          ),
        ),
      );
    }

    // Without what stands under "Broken now".
    List<ListRow> apart(List<ListRow> rows) =>
        broken.isEmpty ? rows : [...rows.where((row) => !broken.contains(row))];

    List<Widget> section(String title, ChannelKind kind, Group? group) {
      final inner = [if (group != null) ...server.groupsIn(group.id)];
      final all = apart(
        group == null ? server.rowsOf(kind, null) : rowsIn(server, group.id),
      );
      final rows = mayArrange(group) ? all : withoutDoubles(all);
      final closedName = _closedName(server.id, kind, group);
      final isEmpty = rows.isEmpty && inner.isEmpty;
      final isClosed = !isEmpty && _isClosed(closedName);
      // What this person looks at or takes part in never goes away.
      bool stays(ListRow row) =>
          row is Channel &&
          (row.id == session.callChannel?.id ||
              session.isJoining(row) ||
              widget.showSelection && row.id == session.channel?.id ||
              _renamed == Place.channel(row.id));
      final shown = isClosed ? rows.where(stays).toList() : rows;
      final innerRows = [
        for (final group in inner) (group, apart(rowsIn(server, group.id))),
      ];
      // Where something would go that comes first here.
      final first = rows.firstOrNull?.kind ?? kind;
      final channelWays = makers(group);
      final ways = [
        ...channelWays,
        if (maySpace(group))
          spacerMaker('Add a spacer in $title', first, group, null),
      ];
      final titleRow = heading(
        title,
        first,
        group,
        isClosed: isClosed,
        hidden: [
          if (isClosed)
            for (final row in [...rows, ...innerRows.expand((it) => it.$2)])
              if (row is Channel && !stays(row)) row,
        ],
        onTap: isEmpty
            ? null
            : () =>
                  widget.settings.setChoice(closedName, isClosed ? null : true),
      );
      return [
        if (ways.isNotEmpty || mayArrange(group))
          item(
            group == null ? kind : Place.group(group.id),
            groupId: group?.id,
            group: group,
            name: title,
            isLast: shown.isEmpty,
            place: group == null || !mayArrange(group)
                ? null
                : Place.group(group.id),
            child: ActionMenu(
              hasKeys: true,
              title: group?.name,
              actions: groupActions(group, first),
              deleter: groupDeleter(group),
              builder: (_) => Row(
                children: [
                  Expanded(child: titleRow),
                  if (ways.isNotEmpty)
                    Padding(
                      padding: EdgeInsets.only(top: palette.headingTop - 6),
                      child: IconButton(
                        tooltip: channelWays.isEmpty
                            ? ways.first.text
                            : group == null
                            ? maker('', kind, null).text
                            : 'Make a channel in $title',
                        color: palette.listText,
                        style: isTouch ? null : flatIconButton,
                        focusNode: group == null
                            ? null
                            : _focusOf(Place.group(group.id)),
                        onPressed: mayMakeIn(group)
                            ? maker('', kind, group).onPressed
                            : ways.first.onPressed,
                        icon: const Icon(Icons.add, size: 20),
                      ),
                    ),
                ],
              ),
            ),
          )
        else if (!isEmpty)
          item(
            group == null ? kind : Place.group(group.id),
            groupId: group?.id,
            group: group,
            name: title,
            isLast: shown.isEmpty,
            place: null,
            child: titleRow,
          ),
        for (final row in shown)
          if (row is Channel)
            channelRow(row, group, isLast: row == shown.last)
          else if (row is ChannelSpacer)
            spacerRow(row, group, isLast: row == shown.last),
        for (final (group, rows) in innerRows)
          if (!isClosed)
            ...section(group.name, ChannelKind.voice, group)
          else
            for (final row in rows)
              if (row is Channel && stays(row))
                channelRow(row, group, isLast: true),
      ];
    }

    final list = ListView(
      scrollCacheExtent: _makesAll || isOnTour
          ? const ScrollCacheExtent.pixels(1e6)
          : null,
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
      children: [
        SizedBox(height: palette.headingTop / 2),
        // An older server has none.
        if (session.streams.of(server.id) case StreamList(:final running))
          TourTarget(
            stop: TourStop.share,
            child: ListButton(
              icon: Icons.podcasts,
              text: 'Streams',
              label: [
                'Streams',
                if (running.isNotEmpty) '${running.length} live',
              ].join(', '),
              isBold: widget.isInStreams || running.isNotEmpty,
              isSelected: widget.isInStreams,
              colour: widget.isInStreams || running.isNotEmpty
                  ? palette.listText
                  : palette.listMuted,
              trailing: running.isEmpty
                  ? null
                  : Text(
                      '${running.length} live',
                      style: TextStyle(fontSize: 13, color: palette.listMuted),
                    ),
              onTap: widget.onStreams,
            ),
          ),
        if (widget.onRequests case final onRequests?)
          ListButton(
            icon: Icons.movie_outlined,
            text: 'Requests on Plex',
            label: 'Requests on Plex, for films and series',
            isBold: widget.isInRequests,
            isSelected: widget.isInRequests,
            colour: widget.isInRequests ? palette.listText : palette.listMuted,
            onTap: onRequests,
          ),
        ListButton(
          icon: Icons.forum_outlined,
          text: 'Threads',
          label: [
            'Followed threads',
            if (server.mentionedThreads > 0)
              '${server.mentionedThreads} with mentions',
            if (server.unreadThreads > 0) '${server.unreadThreads} unread',
          ].join(', '),
          isBold: widget.isInThreads || server.unreadThreads > 0,
          isSelected: widget.isInThreads,
          colour: widget.isInThreads || server.unreadThreads > 0
              ? palette.listText
              : palette.listMuted,
          trailing: server.mentionedThreads > 0
              ? CountBadge(server.mentionedThreads)
              : null,
          onTap: widget.onThreads,
        ),
        if (session.hasEventsPage)
          EventClock(
            events: session.events,
            builder: (context, now) {
              final next = session.events.nextOn(server.id, now);
              final when = next == null
                  ? null
                  : nextEventText(context, next, now);
              return ListButton(
                icon: eventsIcon,
                text: 'Events',
                label: when == null ? 'Events' : 'Events, your next one: $when',
                isBold: widget.isInEvents,
                isSelected: widget.isInEvents,
                colour: widget.isInEvents
                    ? palette.listText
                    : palette.listMuted,
                trailing: when == null
                    ? null
                    : Text(
                        when,
                        style: TextStyle(
                          fontSize: 13,
                          color: palette.listMuted,
                        ),
                      ),
                onTap: widget.onEvents,
              );
            },
          ),
        if (session.triesLater || session.gamesPage != null)
          GameServerWatch(
            all: session.gameServers,
            serverId: server.id,
            every: const Duration(minutes: 2),
            builder: (context) {
              final title = session.gamesPage;
              if (title == null) return const SizedBox.shrink();
              final all = session.gameServers;
              final playing = switch (all.of(server.id)) {
                final panel?
                    when session.hasGameServers &&
                        !isOldNews(panel, all.clockOf(server.id)) =>
                  playingText(panel.gameServers),
                _ => null,
              };
              return ListButton(
                icon: gamesIcon,
                text: title,
                label: [
                  title,
                  if (playing != null) '$playing on the game servers',
                ].join(', '),
                isBold: widget.isInGames,
                isSelected: widget.isInGames,
                colour: widget.isInGames ? palette.listText : palette.listMuted,
                trailing: playing == null
                    ? null
                    : Text(
                        playing,
                        style: TextStyle(
                          fontSize: 13,
                          color: palette.listMuted,
                        ),
                      ),
                onTap: widget.onGames,
              );
            },
          ),
        if (widget.onPeople case final onPeople?)
          ListButton(
            icon: Icons.people_outline,
            text: 'People',
            label: [
              'People',
              if (session.onlineCount case final count?) '$count online',
            ].join(', '),
            colour: palette.listMuted,
            trailing: switch (session.onlineCount) {
              final count? => Text(
                '$count online',
                style: TextStyle(fontSize: 13, color: palette.listMuted),
              ),
              null => null,
            },
            onTap: onPeople,
          ),
        ?widget.above,
        if (session.hasModeration)
          ModerationPart(
            session: session,
            settings: widget.settings,
            open: widget.openTool,
            onOpen: widget.onTool,
          ),
        if (broken.isNotEmpty) ...[
          const SectionHeading(brokenHeading, isClosed: false, onTap: null),
          for (final channel in broken)
            channelRow(
              channel,
              server.groups
                  .where((group) => group.id == channel.groupId)
                  .firstOrNull,
              isLast: channel == broken.last,
            ),
        ],
        ...section('Voice', ChannelKind.voice, null),
        ...section('Text', ChannelKind.text, null),
        for (final group in server.groupsIn(null))
          ...section(group.name, ChannelKind.voice, group),
        ArrangeEnd(drag: _drag, height: palette.headingTop),
        if (session.serverPlaces.isNotEmpty)
          ListButton(
            icon: Icons.settings_outlined,
            text: 'Server settings',
            colour: palette.listMuted,
            onTap: widget.onSettings,
          ),
        if (mayMakeIn(null) || server.groups.any(mayMakeIn))
          ListButton(
            icon: Icons.add,
            text: 'Make a channel',
            colour: palette.listMuted,
            onTap: () =>
                showChannelDialog(context, session, onOpen: widget.onShown),
          ),
        if (server.permissions.contains('create_invites') ||
            session.channelsForGuests.isNotEmpty)
          ListButton(
            icon: Icons.person_add_alt,
            text: 'Invite people',
            colour: palette.listMuted,
            onTap: () => showInviteDialog(context, session),
          ),
      ],
    );
    return ActionMenu(
      actions: groupActions(
        null,
        ChannelKind.text,
        after: server.lastingRowsOf(ChannelKind.text, null).lastOrNull?.id,
      ),
      builder: (_) => NotificationListener<ScrollMetricsNotification>(
        onNotification: _onResized,
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: _onScrolled,
          child: list,
        ),
      ),
    );
  }
}

/// The [pages] of settings below their [heading], which is not there without any.
List<Widget> underHeading(String heading, List<Widget> pages) => [
  if (pages.isNotEmpty) SectionHeading(heading, isClosed: false, onTap: null),
  ...pages,
];

/// The heading of a part of the list. A press on it closes that part or opens it again.
/// While it is closed, it says what is new in there.
class SectionHeading extends StatelessWidget {
  const SectionHeading(
    this.text, {
    super.key,
    this.spoken,
    required this.isClosed,
    required this.onTap,
    this.inCalls = 0,
    this.mentions = 0,
    this.unread = 0,
    this.countsUnread = false,
    this.actions = const [],
  });

  final String text;

  /// For screen readers, if [text] alone leaves something out.
  final String? spoken;
  final bool isClosed;

  /// Null if there is nothing to close.
  final VoidCallback? onTap;

  /// Of the channels that are out of sight.
  final int inCalls;
  final int mentions;
  final int unread;

  /// Whether [unread] shows as a number. Every private message is for this person.
  final bool countsUnread;

  /// What its menu offers, for screen readers.
  final List<MenuAction> actions;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    final title = Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Row(
        spacing: 8,
        children: [
          Expanded(
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(
                  text,
                  style: TextStyle(
                    fontSize: 14,
                    color: unread > 0 ? palette.listText : palette.listMuted,
                    fontWeight: unread > 0 ? FontWeight.bold : null,
                  ),
                ),
                if (inCalls > 0)
                  Text(
                    '$inCalls in calls',
                    style: TextStyle(fontSize: 13, color: palette.listMuted),
                  ),
              ],
            ),
          ),
          if (mentions > 0) CountBadge(mentions),
          if (countsUnread && unread > 0) CountBadge(unread),
          if (onTap != null)
            Icon(
              isClosed ? Icons.expand_more : Icons.expand_less,
              size: 20,
              color: palette.listMuted,
            ),
        ],
      ),
    );
    return Padding(
      padding: EdgeInsets.only(top: palette.headingTop - 4),
      child: Semantics(
        container: true,
        header: true,
        button: onTap != null,
        expanded: onTap == null ? null : !isClosed,
        label: [
          spoken ?? text,
          if (inCalls > 0) '$inCalls in calls',
          if (mentions > 0) '$mentions mentions',
          if (unread > 0) '$unread unread',
        ].join(', '),
        excludeSemantics: true,
        onTap: onTap,
        customSemanticsActions: {
          for (final action in actions)
            CustomSemanticsAction(label: action.spoken): action.onPressed,
        },
        child: onTap == null
            ? title
            : Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: palette.corners,
                  onTap: onTap,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: isTouch ? 48 : 0),
                    child: title,
                  ),
                ),
              ),
      ),
    );
  }
}

class _ChannelRow extends StatelessWidget {
  const _ChannelRow({
    required this.channel,
    required this.people,
    required this.splitName,
    required this.isSelected,
    required this.isInCall,
    required this.isRecorded,
    required this.hasVoiceDraft,
    required this.line,
    required this.nameOf,
    required this.isMuted,
    required this.isJoining,
    required this.joins,
    required this.moves,
    required this.onTap,
    required this.onShown,
    required this.onBeside,
    required this.actions,
    this.deleter,
    this.focusNode,
  });

  final Channel channel;

  /// How many are in its call.
  final int people;

  /// The name of the channel that was split, if this belongs to one of its teams.
  final String? splitName;
  final bool isSelected;
  final bool isInCall;

  /// Whether anyone in the call records it.
  final bool isRecorded;

  /// Whether a voice message waits here to be sent.
  final bool hasVoiceDraft;

  /// What is going on in its call, and the name of who wrote that.
  final CallLine? line;
  final String Function(String userId) nameOf;

  /// Whether it notifies about nothing, by itself or with all others.
  final bool isMuted;

  final bool isJoining;

  /// Whether a click joins the call here, and whether that leaves another one.
  final bool joins;
  final bool moves;
  final VoidCallback onTap;
  final VoidCallback onShown;
  final VoidCallback? onBeside;

  /// What else this person can do here.
  final List<List<MenuAction>> actions;
  final MenuAction? deleter;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final stands = isSelected || channel.unread > 0;
    final kind = channel.kind == ChannelKind.voice ? 'voice' : 'text';
    final temporary = channel.temporary;
    final words = switch (line) {
      null => null,
      final line => StreamerScope.safeText(context, line.text),
    };
    final isTeam = splitName != null;
    Widget status(String text) =>
        Text(text, style: TextStyle(fontSize: 13, color: palette.listMuted));
    return ListButton(
      leading: ChannelIcon(
        kind: channel.kind,
        emoji: channel.emoji,
        colour: channel.color,
      ),
      text: channel.name,
      detail: words,
      fullDetail: switch (line) {
        null => null,
        final line => '$words (${nameOf(line.userId)})',
      },
      mayCut: true,
      sign: temporary != null && !isTeam
          ? TemporarySign(temporary, people: people)
          : isJoining || isInCall
          ? status(isJoining ? 'Joining…' : "You're here")
          : null,
      label: [
        if (splitName case final first?)
          '${channel.name}, a team of $first'
        else if (temporary == null)
          '${channel.name}, $kind channel'
        else ...[
          '${channel.name}, temporary $kind channel',
          ?temporary.placesText(people),
        ],
        ?words,
        if (isJoining) 'joining' else if (isInCall) 'you are in this call',
        if (isRecorded) 'being recorded',
        if (hasVoiceDraft) 'a voice message waits to be sent',
        if (isMuted) 'notifications muted',
        if (channel.mentions > 0) '${channel.mentions} mentions',
        if (channel.unread > 0) '${channel.unread} unread',
      ].join(', '),
      isBold: stands,
      isSelected: isSelected,
      colour: stands ? palette.listText : palette.listMuted,
      trailing: channel.mentions > 0
          ? CountBadge(channel.mentions)
          : isJoining && temporary != null && !isTeam
          ? status('Joining…')
          : isRecorded
          ? RecordingMark(colour: palette.listDanger)
          : hasVoiceDraft
          ? Icon(Icons.mic_none, size: 18, color: palette.listMuted)
          : isMuted
          ? Icon(
              Icons.notifications_off_outlined,
              size: 18,
              color: palette.listMuted,
            )
          : null,
      tip: channel.kind == ChannelKind.text
          ? null
          : '${!joins
                ? 'Show'
                : moves
                ? 'Move to'
                : 'Join'} ${channel.name}',
      menu: [
        [
          if (joins)
            MenuAction(
              Icons.visibility_outlined,
              'Open without joining',
              onShown,
            ),
          if (onBeside case final onBeside?)
            MenuAction(
              Icons.vertical_split_outlined,
              'Open beside the open channel',
              onBeside,
            ),
        ],
        ...actions,
      ],
      deleter: deleter,
      focusNode: focusNode,
      onTap: onTap,
    );
  }
}

/// The name of a channel, group or heading while someone changes it, in its place in the list.
class _NameField extends StatefulWidget {
  const _NameField({
    required this.name,
    required this.maxLength,
    required this.onSaved,
    required this.onClosed,
  });

  final String name;
  final int maxLength;

  /// Answers with whether that worked. If not, the field stays open.
  final Future<bool> Function(String name) onSaved;
  final void Function({required bool keepsFocus}) onClosed;

  @override
  State<_NameField> createState() => _NameFieldState();
}

class _NameFieldState extends State<_NameField> {
  late final _text = TextEditingController(
    text: widget.name,
  )..selection = TextSelection(baseOffset: 0, extentOffset: widget.name.length);
  final _focus = FocusNode();
  bool _isBusy = false;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _save(String text) async {
    if (_isBusy) return;
    final name = text.trim();
    if (name.isNotEmpty && name != widget.name) {
      _isBusy = true;
      final isDone = await widget.onSaved(name);
      _isBusy = false;
      if (!mounted) return;
      if (!isDone) return _focus.requestFocus();
    }
    widget.onClosed(keepsFocus: true);
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () =>
          widget.onClosed(keepsFocus: true),
    },
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: TextField(
        controller: _text,
        focusNode: _focus,
        autofocus: true,
        maxLength: widget.maxLength,
        style: TextStyle(fontSize: 16, color: context.palette.text),
        decoration: InputDecoration(
          labelText: 'New name for ${widget.name}',
          counterText: '',
          isDense: true,
        ),
        onSubmitted: _save,
        onTapOutside: (_) {
          if (!_isBusy) widget.onClosed(keepsFocus: false);
        },
      ),
    ),
  );
}

/// What someone does or is right now, at the end of their row.
typedef _CallerMark = ({IconData icon, String words, Color colour});

/// Someone in the call in a voice channel.
class _CallerRow extends StatelessWidget {
  const _CallerRow({
    required this.session,
    required this.volumes,
    required this.id,
    required this.name,
    required this.colour,
    required this.caller,
    required this.channel,
    this.isQuieter = false,
    this.sound,
    this.isReadingOut = false,
    this.whisper,
    this.isRecording = false,
    this.isMissing = false,
    required this.isTalking,
    required this.closed,
    this.badConnection,
    this.sign,
  });

  final Session session;
  final CallVolumes volumes;
  final String id;
  final String name;

  /// The colour of their role. Null for the usual one.
  final Color? colour;
  final Caller caller;
  final Channel channel;
  final bool isTalking;

  /// By themselves.
  final Closed closed;

  /// The numbers of a connection that has a problem, for administrators.
  final String? badConnection;

  /// While a priority speaker talks, on this device.
  final bool isQuieter;

  /// What to say while their soundboard plays, or a line that they typed.
  final String? sound;
  final bool isReadingOut;

  /// What a whisper between them and this person does now.
  final String? whisper;
  final bool isRecording;

  /// Whether this device records the call, but not them yet.
  final bool isMissing;

  /// Null outside this person's own call.
  final CallerSign? sign;

  @override
  Widget build(BuildContext context) => id == session.account.id
      ? _row(context)
      : CallerMenu(
          session: session,
          userId: id,
          channel: channel,
          volumes: volumes,
          child: Builder(
            builder: (context) =>
                _row(context, onOpen: MenuController.maybeOf(context)?.open),
          ),
        );

  /// A line of its own, so that it takes no room from the name and the signs.
  static Widget _withMark(GuestSign? guest, Widget row) => guest == null
      ? row
      : Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            row,
            Padding(
              // Below the name.
              padding: const EdgeInsets.only(left: 37, bottom: 3),
              child: GuestMark(guest, isOnList: true),
            ),
          ],
        );

  /// [onOpen] opens their menu for people who can't point at anything.
  Widget _row(BuildContext context, {VoidCallback? onOpen}) {
    final palette = context.palette;
    // The most important one, because there is only room for one.
    final _CallerMark? mark = whisper != null
        ? (icon: whisperIcon, words: whisper!, colour: palette.listAccent)
        : isRecording
        ? (icon: recordingIcon, words: 'Recording', colour: palette.listDanger)
        : isMissing
        ? (
            icon: Icons.voice_over_off_outlined,
            words: 'Not recorded yet',
            colour: palette.listDanger,
          )
        : sound != null
        ? (
            icon: isReadingOut ? readsOutIcon : Icons.play_arrow_outlined,
            words: sound!,
            colour: palette.listAccent,
          )
        : caller.isPriority
        ? (
            icon: Icons.star_outline,
            words: 'Priority',
            colour: palette.listAccent,
          )
        : isQuieter
        ? (
            icon: Icons.volume_down_outlined,
            words: 'Quieter',
            colour: palette.listMuted,
          )
        : null;
    final isLeaving = caller.isBeingRemoved && CallLimits.isFor(channel);
    final guest = session.guestSignOf(id);
    final hand = session.signs.handOf(channel.id, id);
    final breakMinutes = session.signs.breakOf(channel.id, id);
    final about = Semantics(
      container: true,
      label: [
        name,
        ?guest?.inText,
        'in ${channel.name}',
        ?whisper,
        if (isRecording) 'recording this call',
        if (isMissing) 'not recorded yet',
        if (caller.isPriority) 'priority speaker',
        if (isQuieter) 'quieter for now',
        if (sound != null) isReadingOut ? 'reads out' : 'playing a sound',
        if (isTalking) 'talking',
        ?sign?.words,
        if (caller.hasCameraOn && session.showsCameras) 'camera on',
        for (final words in signWords(hand: hand, breakMinutes: breakMinutes))
          words.toLowerCase(),
        if (caller.isSharing) 'sharing a screen',
        if (session.triesLater && caller.terminals.isNotEmpty)
          'showing a terminal',
        ?switch (closed) {
          Closed.everything when caller.isMuted =>
            'muted by a moderator and deafened',
          _ when caller.isMuted => 'muted by a moderator',
          Closed.everything => 'muted and deafened',
          Closed.microphone => 'muted',
          Closed.nothing => null,
        },
        if (badConnection != null) 'bad connection, $badConnection',
        if (isLeaving) 'not yet removed',
      ].join(', '),
      customSemanticsActions: {
        CustomSemanticsAction(label: 'Options for $name'): ?onOpen,
      },
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(35, 0, 8, 0),
        child: _withMark(
          guest,
          LayoutBuilder(
            builder: (context, box) {
              // Beside a button, words would leave nothing of the name.
              final isTight = box.maxWidth < 185;
              return Row(
                spacing: 5,
                children: [
                  if (palette.hasLines)
                    Icon(
                      isTalking
                          ? Icons.graphic_eq
                          : Icons.subdirectory_arrow_right,
                      size: 16,
                      color: isTalking ? palette.listAccent : palette.listMuted,
                    )
                  // The ring takes its room all the time, so that nothing moves.
                  else
                    DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(
                          width: 2,
                          color: isTalking
                              ? palette.listAccent
                              : Colors.transparent,
                        ),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: PersonPicture(id: id, name: name, size: 22),
                      ),
                    ),
                  // The name keeps some room beside a long mark.
                  Expanded(
                    flex: 2,
                    child: Row(
                      spacing: 6,
                      children: [
                        Flexible(
                          child: PersonName(
                            isLeaving ? '$name, not yet removed' : name,
                            id: id,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              color: palette.listMuted,
                            ),
                            // A warning has no effects.
                            roleColour: isLeaving
                                ? colour ?? palette.listMuted
                                : colour,
                            isOnList: true,
                          ),
                        ),
                        if (sign
                            case (
                                  :final trust,
                                  :final isBlocked,
                                  :final words,
                                )?)
                          if (trust == null && !isBlocked)
                            // It gives way to what stands at the end of the row.
                            Flexible(
                              child: Text(
                                words,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: palette.listMuted,
                                ),
                              ),
                            )
                          else
                            Tooltip(
                              message: words,
                              child: isBlocked || trust == null
                                  ? Icon(
                                      Icons.warning_amber_rounded,
                                      size: 16,
                                      color: palette.listDanger,
                                    )
                                  : TrustIcon(
                                      trust,
                                      place: SignPlace.list,
                                      size: 16,
                                    ),
                            ),
                      ],
                    ),
                  ),
                  if (mark case (:final icon, :final words, :final colour)?)
                    if (isTight)
                      Tooltip(
                        message: words,
                        excludeFromSemantics: true,
                        child: Icon(icon, size: 16, color: colour),
                      )
                    else
                      Expanded(
                        flex: 3,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          spacing: 4,
                          children: [
                            Icon(icon, size: 15, color: colour),
                            Flexible(
                              child: Text(
                                words,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 13, color: colour),
                              ),
                            ),
                          ],
                        ),
                      ),
                  if (caller.hasCameraOn && session.showsCameras)
                    ClosedSign(
                      Icons.videocam_outlined,
                      'Camera on',
                      colour: palette.listMuted,
                    ),
                  if (badConnection case final words?)
                    Tooltip(
                      message: 'Bad connection: $words',
                      excludeFromSemantics: true,
                      child: Icon(
                        Icons.signal_cellular_connected_no_internet_0_bar,
                        size: 16,
                        color: palette.listDanger,
                      ),
                    ),
                  ...handAndBreak(
                    context,
                    hand: hand,
                    breakMinutes: breakMinutes,
                    isOnBar: true,
                    hasTime: !isTight && hand == null && !caller.isSharing,
                  ),
                  ...closedSigns(
                    closed,
                    isMutedByModerator: caller.isMuted,
                    colour: palette.listMuted,
                    moderatorColour: palette.listDanger,
                    // The name keeps some room beside a hand and a cup.
                    isNarrow: isTight || hand != null,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    final watch = WatchButton(
      session: session,
      channelId: channel.id,
      userId: id,
      place: SignPlace.list,
    );
    // Large text leaves no room for the name beside it.
    if (hasLargeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          about,
          Padding(padding: const EdgeInsets.only(left: 35), child: watch),
        ],
      );
    }
    final row = Row(
      children: [
        Expanded(child: about),
        watch,
        const SizedBox(width: 12),
      ],
    );
    // Without pictures the rows are too low to hold a finger on, for the menu.
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    return palette.hasLines && isTouch
        ? ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: row,
          )
        : row;
  }
}

/// A number of messages to look at.
class CountBadge extends StatelessWidget {
  const CountBadge(this.count, {super.key});

  final int count;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: palette.accent,
        borderRadius: BorderRadius.circular(11),
      ),
      // An alignment of the container would make it as wide as it may be.
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          count > 99 ? '99+' : '$count',
          style: TextStyle(
            color: palette.onAccent,
            fontSize: 13,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

/// [actions] behind a right click or a long press on what [builder] makes. With [hasKeys]
/// also behind the menu key, for something that can have the focus.
class ActionMenu extends StatelessWidget {
  const ActionMenu({
    super.key,
    required this.actions,
    required this.builder,
    this.title,
    this.titleIcon,
    this.deleter,
    this.hasKeys = false,
  });

  /// What the menu says that it is about.
  final String? title;
  final Widget? titleIcon;

  /// In groups, with a line between them.
  final List<List<MenuAction>> actions;

  /// Last and set apart, so that nobody presses it by accident.
  final MenuAction? deleter;
  final bool hasKeys;
  final WidgetBuilder builder;

  /// A route of its own, because menus of the list and of its rows would lie inside each
  /// other, and stay open together.
  ///
  /// Without a [position], it opens below [context].
  Future<void> openAt(BuildContext context, [Offset? position]) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final box = context.findRenderObject()! as RenderBox;
    final at = overlay.globalToLocal(
      position ?? box.localToGlobal(box.size.bottomLeft(Offset.zero)),
    );
    final action = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromSize(at & Size.zero, overlay.size),
      // At once, as the other menus.
      popUpAnimationStyle: AnimationStyle.noAnimation,
      constraints: const BoxConstraints(minWidth: 212, maxWidth: 320),
      semanticLabel: title,
      items: [
        for (final row in menuGroups([
          // The label of the menu says it.
          if (title case final title?)
            [ExcludeSemantics(child: MenuHeading(title, leading: titleIcon))],
          for (final group in actions)
            [for (final action in group) _MenuEntry(action)],
          if (deleter case final deleter?)
            [_MenuEntry(deleter, isHarmful: true)],
        ]))
          row is PopupMenuEntry<VoidCallback> ? row : _MenuPart(row),
      ],
    );
    if (context.mounted) action?.call();
  }

  @override
  Widget build(BuildContext context) {
    if (deleter == null && actions.every((group) => group.isEmpty)) {
      return builder(context);
    }
    final child = MenuGestures(
      onOpen: (position) => openAt(context, position),
      child: builder(context),
    );
    if (!hasKeys) return child;
    return CallbackShortcuts(
      bindings: {
        for (final key in const [
          SingleActivator(LogicalKeyboardKey.contextMenu),
          SingleActivator(LogicalKeyboardKey.f10, shift: true),
        ])
          key: () => openAt(context),
      },
      child: child,
    );
  }
}

/// Closes the menu with what it does.
class _MenuEntry extends PopupMenuEntry<VoidCallback> {
  const _MenuEntry(this.action, {this.isHarmful = false});

  final MenuAction action;
  final bool isHarmful;

  @override
  double get height => kMinInteractiveDimension;

  @override
  bool represents(VoidCallback? value) => false;

  @override
  State<_MenuEntry> createState() => _MenuEntryState();
}

class _MenuEntryState extends State<_MenuEntry> {
  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Semantics(
      role: SemanticsRole.menuItem,
      button: true,
      child: MenuRow.of(
        widget.action,
        isHarmful: widget.isHarmful,
        overflowAxis: Axis.vertical,
        onPressed: () {
          // A second press may come before the menu is gone.
          if (ModalRoute.of(context)?.isCurrent ?? false) {
            Navigator.pop(context, widget.action.onPressed);
          }
        },
      ),
    ),
  );
}

/// What is in a menu and cannot be chosen.
class _MenuPart extends PopupMenuEntry<VoidCallback> {
  const _MenuPart(this.child);

  final Widget child;

  @override
  double get height => MenuLine.height;

  @override
  bool represents(VoidCallback? value) => false;

  @override
  State<_MenuPart> createState() => _MenuPartState();
}

class _MenuPartState extends State<_MenuPart> {
  @override
  Widget build(BuildContext context) => widget.child;
}

/// A row in the list beside the messages.
class ListButton extends StatelessWidget {
  const ListButton({
    super.key,
    this.icon,
    this.leading,
    required this.text,
    required this.colour,
    required this.onTap,
    this.label,
    this.detail,
    this.fullDetail,
    this.isBold = false,
    this.isSelected = false,
    this.trailing,
    this.sign,
    this.mayCut = false,
    this.tip,
    this.menu = const [],
    this.deleter,
    this.focusNode,
  });

  final IconData? icon;

  /// In place of [icon].
  final Widget? leading;
  final String text;

  /// Whether [text] keeps to one line also where the whole app has more space in text, as
  /// the name of a channel does.
  final bool mayCut;

  /// At the end of the row, or below [text] where there is no room.
  final Widget? sign;

  /// Small, on a line of its own below the rest. It is cut off where it is too long, and the
  /// tooltip has [fullDetail].
  final String? detail;
  final String? fullDetail;
  final String? label;
  final Color colour;
  final bool isBold;
  final bool isSelected;
  final Widget? trailing;

  /// What a click does, where the text alone does not say it.
  final String? tip;

  /// What else can be done, behind a right click, a long press, or the menu key.
  final List<List<MenuAction>> menu;

  /// As in [ActionMenu].
  final MenuAction? deleter;
  final FocusNode? focusNode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ActionMenu(
    title: text,
    titleIcon: leading,
    actions: menu,
    deleter: deleter,
    hasKeys: true,
    builder: _row,
  );

  Widget _row(BuildContext context) {
    final palette = context.palette;
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    final wraps = !mayCut && ReadingScope.isRoomy(context);
    final name = Text(
      text,
      overflow: wraps ? null : TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 16,
        color: colour,
        fontWeight: isBold ? FontWeight.bold : null,
      ),
    );
    Widget words = sign == null
        ? name
        : Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [name, ?sign],
          );
    if (detail case final detail?) {
      words = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          words,
          Text(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: palette.listMuted),
          ),
        ],
      );
    }
    if (sign != null || detail != null) {
      words = Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: words,
      );
    }
    final row = Semantics(
      label: label ?? text,
      hint: tip,
      button: true,
      selected: isSelected,
      excludeSemantics: true,
      onTap: onTap,
      customSemanticsActions: {
        for (final action in [...menu.expand((some) => some), ?deleter])
          CustomSemanticsAction(label: action.spoken): action.onPressed,
      },
      child: Material(
        color: isSelected ? palette.selection : Colors.transparent,
        borderRadius: palette.corners,
        child: InkWell(
          focusNode: focusNode,
          borderRadius: palette.corners,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: isTouch ? 48 : palette.rowHeight,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                spacing: 8,
                children: [
                  leading ?? Icon(icon, size: 18, color: palette.listMuted),
                  Expanded(child: words),
                  if (trailing case final trailing?)
                    // The name keeps some room beside very large text.
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 150),
                      child: trailing,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    // A long press opens the menu.
    return tip == null
        ? row
        : Tooltip(
            message: [tip, ?fullDetail].join('\n'),
            triggerMode: TooltipTriggerMode.manual,
            waitDuration: const Duration(milliseconds: 500),
            excludeFromSemantics: true,
            child: row,
          );
  }
}
