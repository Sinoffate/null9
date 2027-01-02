import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../call_check/check_window.dart';
import '../call/call_service.dart';
import '../call/cameras.dart';
import '../call_signs/knock_parts.dart';
import '../call_signs/line_parts.dart';
import '../call_signs/sign_parts.dart';
import '../cameras/camera_room.dart';
import '../cameras/camera_tile.dart';
import '../guests/guest_mark.dart';
import '../call_activities/call_activities.dart';
import '../permissions/call_moderation.dart';
import '../permissions/parts.dart' show Muted, attempt;
import '../permissions/timeouts.dart';
import '../places/places_window.dart';
import '../predictions/prediction_places.dart';
import '../profiles/person_picture.dart';
import '../recording/recording_parts.dart';
import '../recording/recordings.dart';
import '../rounds/ready_card.dart';
import '../state/call_volumes.dart';
import '../state/priority_speakers.dart';
import '../state/session.dart';
import '../stream_details/call_details_button.dart';
import '../stream_details/moving_sign.dart';
import '../stream_windows/stream_picture.dart';
import '../stream_windows/stream_source.dart';
import '../stream_windows/stream_stage.dart' as stage;
import '../tabletop/call_table.dart';
import '../tabletop/table_parts.dart';
import '../teams/team_notes.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import '../ui/device_picker.dart';
import '../whiteboard/board_in_call.dart';
import '../whiteboard/call_board.dart';
import 'call_bar.dart' show CallActions, canShare;
import 'call_errors.dart';
import 'call_places.dart';
import 'sign_row.dart';
import 'caller_menu.dart';
import 'hold_to_talk.dart';
import 'join_call.dart';
import 'microphone_note.dart';
import 'night_voice_parts.dart';
import 'one_hand.dart';
import 'parts.dart';
import 'person_in_call.dart';
import 'watch_parts.dart';

/// A voice channel: a way in, or the people and screens in the call.
class VoiceView extends StatelessWidget {
  const VoiceView({
    super.key,
    required this.session,
    required this.channel,
    required this.volumes,
    required this.priority,
    required this.recordings,
    required this.onShowCameras,
    this.table,
    this.onTable,
    this.board,
    this.onBoard,
    this.isPhone = false,
  });

  final Session session;
  final Channel channel;
  final CallVolumes volumes;
  final PrioritySpeakers priority;
  final Recordings recordings;

  /// Receives cameras that wait on mobile data.
  final VoidCallback onShowCameras;

  /// The dice and turns of the call that this device is in.
  final CallTable? table;

  /// Opens them. Null while they are open.
  final VoidCallback? onTable;

  /// The whiteboard of the call that this device is in.
  final CallBoard? board;

  /// Opens it on a page of its own, for a phone. Without one, it grows here.
  final VoidCallback? onBoard;

  /// Phones have no room for the details of the connection beside the name of the call.
  final bool isPhone;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      session.calls.state,
      session.calls.cameras,
      session.signs,
      session.knocks,
      recordings,
      table,
      session.rounds,
      predictionNews(session),
      SignRow.changesOf(session),
      board,
    ]),
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasLineRow(session, channel))
          Padding(
            padding: EdgeInsets.fromLTRB(
              context.palette.inset,
              0,
              context.palette.inset,
              12,
            ),
            child: CallLineRow(
              key: ValueKey(channel.id),
              session: session,
              channel: channel,
            ),
          ),
        Expanded(child: _page()),
      ],
    ),
  );

  Widget _page() => session.callChannel?.id == channel.id
      ? _InCall(
          session: session,
          state: session.calls.state.value,
          channel: channel,
          volumes: volumes,
          priority: priority,
          recordings: recordings,
          onShowCameras: onShowCameras,
          table: table,
          onTable: onTable,
          board: board,
          onBoard: onBoard,
          isPhone: isPhone,
        )
      : _Join(session: session, channel: channel);
}

/// The way in for someone who looks at a channel without being in its call.
class _Join extends StatelessWidget {
  const _Join({required this.session, required this.channel});

  final Session session;
  final Channel channel;

  List<String> get _recorders => [
    for (final MapEntry(key: id, value: caller)
        in session.callers(channel.id).entries)
      if (caller.isRecording) session.nameInWords(id),
  ];

  /// Whether a message above says that the encryption of this call did not work.
  bool get _hasError =>
      session.failedCall?.trouble != null &&
      session.callToRetry?.id == channel.id;

  @override
  Widget build(BuildContext context) {
    final mayConnect = channel.may('connect');
    final other = session.callChannel;
    final isBusy = session.isJoining(channel);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 448),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              if (SplitStrip.isShown(session, channel))
                SplitStrip(session: session, channel: channel),
              if (session.server?.timedOutUntil case final until?)
                TimeoutNote(until: until)
              else if (channel.isTakenOut)
                Note(
                  text:
                      'A moderator took you out of this call. You can come '
                      'back when one lets you in, or after the call has ended.',
                  action: OutlinedButton(
                    onPressed: () => attempt(context, session, () async {}),
                    child: const Text('Try again'),
                  ),
                )
              else if (hasDoor(session, channel))
                KnockDoor(
                  key: ValueKey(channel.id),
                  session: session,
                  channel: channel,
                )
              else if (!mayConnect)
                const Text(
                  'You may not join calls here. Ask someone who manages the '
                  'server.',
                  style: TextStyle(fontSize: 16),
                )
              // The error about this call has the button.
              else if (!_hasError) ...[
                if (channel.sound.isForMusic) const _ForMusic(),
                const Text(
                  'Calls are encrypted between the people in them.',
                  style: TextStyle(fontSize: 16, height: 1.5),
                ),
                if (_recorders case final names when names.isNotEmpty)
                  Note(
                    icon: Icons.radio_button_checked,
                    title:
                        '${namesInWords(names)} ${names.length == 1 ? 'is' : 'are'} recording this call.',
                    text: 'You join muted.',
                  ),
                FilledButton(
                  onPressed: isBusy
                      ? null
                      : () => joinCall(context, session, channel),
                  child: Text(
                    isBusy
                        ? 'Joining…'
                        : other == null
                        ? 'Join call'
                        : 'Leave ${other.name} and join',
                  ),
                ),
              ],
              for (final MapEntry(key: id, value: caller)
                  in session.callers(channel.id).entries)
                if (caller.isSharing ||
                    caller.watchGroups.isNotEmpty ||
                    session.triesLater && caller.terminals.isNotEmpty)
                  Row(
                    spacing: 11,
                    children: [
                      Avatar(id: id, name: session.nameOf(id)),
                      Expanded(
                        child: Text(
                          '${session.nameInWords(id)} shares '
                          '${caller.isSharing || caller.watchGroups.isNotEmpty ? 'a screen' : 'a terminal'}',
                          style: const TextStyle(fontSize: 16),
                        ),
                      ),
                      WatchButton(
                        session: session,
                        channelId: channel.id,
                        userId: id,
                      ),
                    ],
                  ),
              CallLimits(session: session, channel: channel),
            ],
          ),
        ),
      ),
    );
  }
}

class _ForMusic extends StatelessWidget {
  const _ForMusic();

  @override
  Widget build(BuildContext context) =>
      const Muted('Music channel. Noise removal is off here.');
}

/// The call while this person is in it, or on their way in.
class _InCall extends StatefulWidget {
  const _InCall({
    required this.session,
    required this.state,
    required this.channel,
    required this.volumes,
    required this.priority,
    required this.recordings,
    required this.onShowCameras,
    required this.table,
    required this.onTable,
    required this.board,
    required this.onBoard,
    required this.isPhone,
  });

  final Session session;
  final Channel channel;
  final CallState state;
  final CallVolumes volumes;
  final PrioritySpeakers priority;
  final Recordings recordings;
  final VoidCallback onShowCameras;
  final CallTable? table;
  final VoidCallback? onTable;
  final CallBoard? board;
  final VoidCallback? onBoard;
  final bool isPhone;

  @override
  State<_InCall> createState() => _InCallState();
}

class _InCallState extends State<_InCall> {
  Session get session => widget.session;
  Channel get channel => widget.channel;
  CallState get state => widget.state;
  CallVolumes get volumes => widget.volumes;
  PrioritySpeakers get priority => widget.priority;
  Recordings get recordings => widget.recordings;
  bool get isPhone => widget.isPhone;

  @override
  void initState() {
    super.initState();
    session.knocks.countPage(isOpen: true);
  }

  @override
  void dispose() {
    session.knocks.countPage(isOpen: false);
    super.dispose();
  }

  /// Whose camera stands large, by [CallPerson.id].
  String? _large;

  void _enlarge(String? personId) {
    if (personId != null) _board?.shrink();
    setState(() => _large = personId);
  }

  /// Null without an open whiteboard.
  CallBoard? get _board => widget.board?.room == null ? null : widget.board;

  /// Keeps what someone writes on the board when the page changes around it.
  final _boardKey = GlobalKey();

  bool get _isBoardLarge => !isPhone && (_board?.isLarge ?? false);

  /// What stands large: the whiteboard, or the shared screens.
  List<Widget> get _pictures => _isBoardLarge
      ? [LargeBoard(key: _boardKey, board: _board!)]
      : [for (final share in state.shares) _picture(share)];

  /// What could be large, and is small now. A phone has the board above all of this.
  List<Widget> get _small => [
    if (_isBoardLarge)
      for (final share in state.shares) _shareTile(share)
    else if (_board?.room case final room? when !isPhone)
      BoardTile(room: room, onPressed: _board!.enlarge),
  ];

  Widget _shareTile(CallShare share) {
    final title = share.isMine ? 'Your screen' : screenTitle(share.name);
    return SmallTile(
      key: ValueKey(share.id),
      icon: Icons.desktop_windows_outlined,
      title: title,
      label: '$title, show it large',
      onPressed: _board!.shrink,
      child: share.isMine
          ? session.calls.pictureOf(share)
          : stage.StreamView(source: CallShareSource(session.calls, share)),
    );
  }

  /// Keeps what someone chose in the card while the page around it changes.
  final _predictionKey = GlobalKey();

  /// The prediction, above the people.
  Widget? _prediction() => switch (session.predictions.inCall(channel.id)) {
    null => null,
    final one => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SessionPrediction(
        key: _predictionKey,
        session: session,
        channelId: channel.id,
        prediction: one,
      ),
    ),
  };

  /// Those that this person wants to see something of.
  Map<String, CallCamera> get _cameras => {
    for (final camera in session.shownCamerasOfCall) camera.personId: camera,
  };

  Widget _cameraTile(
    CallPerson person, {
    required CallCamera? camera,
    bool isSmall = false,
    bool isLarge = false,
  }) {
    final cameras = session.calls.cameras;
    final facts = PersonInCall(
      session: session,
      channel: channel,
      person: person,
      state: state,
      priority: priority,
      recordings: recordings,
    );
    Widget tile(Widget? menu) => CameraTile(
      facts: facts,
      camera: camera,
      onLarge: () => _enlarge(isLarge ? null : person.id),
      onShow: camera?.sign == CameraSign.hidden
          ? () => cameras.show(person.id)
          : widget.onShowCameras,
      menu: menu,
      isSmall: isSmall,
      isLarge: isLarge,
    );
    if (person.isMe) return tile(camera == null ? null : const _OwnMenu());
    return CallerMenu.withButton(
      session: session,
      userId: person.userId,
      channel: channel,
      volumes: volumes,
      before: [
        ...facts.deviceEntries(context),
        if (camera != null)
          camera.sign == CameraSign.hidden
              ? MenuItemButton(
                  leadingIcon: const Icon(Icons.visibility_outlined),
                  onPressed: () => cameras.show(person.id),
                  child: const Text('Show this camera'),
                )
              : MenuItemButton(
                  leadingIcon: const Icon(Icons.visibility_off_outlined),
                  onPressed: () => cameras.hide(person.id),
                  child: const Text('Hide this camera'),
                ),
      ],
      builder: tile,
    );
  }

  /// The call while someone has a camera on.
  Widget _cameraRoom(
    BuildContext context,
    Map<String, CallCamera> cameras, {
    required Widget? above,
  }) {
    final people = state.people;
    final large = people
        .where(
          (one) =>
              !_isBoardLarge && one.id == _large && cameras[one.id] != null,
        )
        .firstOrNull;
    final small = [
      for (final person in people)
        if (person != large) person,
    ];
    final tiles = _small;
    return CallbackShortcuts(
      bindings: {
        if (large != null)
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              _enlarge(null),
      },
      child: CameraRoom(
        people: tiles.length + small.length,
        above: above,
        large: [
          ..._pictures,
          if (large != null)
            Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        large.isMe ? 'Your camera' : "${large.name}'s camera",
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Show all',
                      icon: const Icon(Icons.grid_view),
                      onPressed: () => _enlarge(null),
                    ),
                    StreamButtons(
                      source: CameraSource(session, large.id, large.name),
                    ),
                  ],
                ),
                Expanded(
                  child: StreamPicture(
                    source: CameraSource(session, large.id, large.name),
                    hasHeading: false,
                    child: _cameraTile(
                      large,
                      camera: cameras[large.id],
                      isLarge: true,
                    ),
                  ),
                ),
              ],
            ),
        ],
        below: CallLimits(session: session, channel: channel),
        person: (index, {required isSmall}) {
          if (index < tiles.length) return tiles[index];
          final person = small[index - tiles.length];
          return KeyedSubtree(
            key: ValueKey(person.id),
            child: _cameraTile(
              person,
              camera: cameras[person.id],
              isSmall: isSmall,
            ),
          );
        },
      ),
    );
  }

  /// Everyone whom the server lists, because nothing else is known yet.
  List<Widget> _waitingFor(BuildContext context) {
    final me = session.account;
    final palette = context.palette;
    return [
      for (final (id, name, words) in [
        for (final id in session.callers(channel.id).keys)
          if (id != me.id) (id, session.nameOf(id), 'In the call'),
        (me.id, '${me.displayName} (you)', 'Joining'),
      ])
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          child: Row(
            spacing: 19,
            children: [
              PersonPicture(id: id, name: name, opensProfile: true),
              Expanded(
                child: MergeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      ?GuestMark.of(session, id),
                      Text(
                        words,
                        style: TextStyle(fontSize: 14, color: palette.muted),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
    ];
  }

  Widget _picture(CallShare share) => share.isMine
      ? Semantics(
          label: 'Your shared screen',
          child: session.calls.pictureOf(share),
        )
      : StreamPicture(source: CallShareSource(session.calls, share));

  Widget _person(CallPerson person, {bool isTile = false}) => _Person(
    key: ValueKey(person.id),
    session: session,
    channel: channel,
    person: person,
    state: state,
    volumes: volumes,
    priority: priority,
    recordings: recordings,
    isTile: isTile,
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final voice = session.voice;
    final calls = session.calls;
    final maySpeak = state.maySpeak && !channel.isMutedHere;
    final isJoining =
        state.phase == CallPhase.joining || state.phase == CallPhase.idle;
    final blocked = switch (state.microphoneProblem) {
      final problem? when maySpeak => MicrophoneNote(
        calls: calls,
        problem: problem,
        isDeafened: state.isDeafened,
      ),
      _ => null,
    };
    final cameras = isJoining ? const <String, CallCamera>{} : _cameras;
    // Beside something large, the prediction is only a sign in the row.
    final hasLarge =
        state.shares.isNotEmpty || _isBoardLarge || cameras[_large] != null;
    final hasPrediction =
        !isJoining && session.predictions.inCall(channel.id) != null;
    final prediction = hasPrediction && !hasLarge ? _prediction() : null;
    final above = blocked == null || prediction == null
        ? blocked ?? prediction
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [blocked, prediction],
          );
    final turns = switch (widget.table) {
      final table? when table.isOn && table.turns.current != null => TurnSign(
        table: table,
        onOpen: widget.onTable,
      ),
      _ => null,
    };
    // For one thumb, the button to talk is in the panel of the call.
    final isTalkBelow =
        isPhone && thumbIn(context, CallPlaces.of(context).settings) != null;
    final about = [
      if (isPhone && state.phase == CallPhase.inCall) ...const [
        _PhoneCamera(),
        _PhoneShare(),
      ],
      if (isPhone && state.phase == CallPhase.inCall)
        MovingSign(
          isMoving: state.isMoving,
          colour: palette.text,
          child: CallDetailsButton(
            connection: calls.connection,
            colour: palette.muted,
            warning: palette.warning,
            onCheck: () => showSoundCheck(context, session),
          ),
        ),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          DevicePicker(
            label: 'Microphone',
            load: calls.microphones,
            onPicked: (device) =>
                voice.change(voice.settings.withMicrophone(device.id)),
            more: [
              if (calls.nightVoice.isSupported &&
                  CallPlaces.of(context).settings.triesLater)
                NightVoiceSwitch(night: calls.nightVoice),
            ],
          ),
          DevicePicker(
            label: 'Speaker',
            load: calls.speakers,
            onPicked: (device) =>
                voice.change(voice.settings.withSpeaker(device.id)),
            more: [
              if (CallPlaces.maybeOf(context)?.people case final people?
                  when people.isOffered)
                PlacesEntry(
                  people: people,
                  onPressed: () => unawaited(showPlaces(context)),
                ),
            ],
          ),
          if (session.signs.isOffered)
            SignButtons(session: session, isPhone: isPhone),
        ],
      ),
      if (isTalkBelow && voice.usesButton) TalkModeSwitch(voice: voice),
    ];
    // Large words, or ones with more space, leave some of the page to the people.
    Widget below(BoxConstraints page) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: ReadingScope.isRoomy(context) || hasLargeText(context)
            ? page.maxHeight * 0.35
            : double.infinity,
      ),
      child: SingleChildScrollView(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Wrap(
                spacing: 12,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: about.reversed.toList(),
              ),
            ),
            if (!isPhone) ActivitiesButton(session: session),
          ],
        ),
      ),
    );
    final notes = [
      if (SplitStrip.isShown(session, channel))
        SplitStrip(session: session, channel: channel),
      if (state.isForMusic) const _ForMusic(),
      if (isJoining)
        const CallMessage(
          isError: false,
          title: 'Checking encryption',
          text:
              'Your microphone is off and you hear nothing until this is '
              'done. It usually takes a moment.',
        ),
      if (state.phase == CallPhase.reconnecting)
        const Note(
          text:
              'Reconnecting. Sound and sharing start again by themselves '
              'once encryption is checked.',
        ),
      if (state.phase == CallPhase.inCall && !maySpeak && !session.isGuest)
        Note(
          icon: Icons.mic_off_outlined,
          text:
              '${session.muteReason(channel)}. You can still listen'
              '${channel.may('share_screen') && canShare(calls, CallPlaces.of(context).settings) ? ', and share your screen without its sound' : ''}.'
              '${channel.isMutedHere ? ' When this ends, you stay muted until you unmute yourself.' : ''}',
        ),
      if (!isJoining && session.rounds.round != null)
        // One line where pictures or a low window need the room.
        if (state.shares.isNotEmpty ||
            cameras.isNotEmpty ||
            MediaQuery.sizeOf(context).height < 480)
          ReadyLine(rounds: session.rounds)
        else
          ReadyCard(
            rounds: session.rounds,
            settings: CallPlaces.of(context).settings,
          ),
      if (!isJoining && SignRow.hasAny(session)) SignRow(session: session),
      if (!isJoining && session.knocks.hasNews)
        KnocksInCall(session: session, channel: channel),
      if (!isJoining && session.signs.hands.isNotEmpty)
        HandsUp(session: session, channel: channel),
      if (turns != null || hasPrediction && hasLarge)
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ?turns,
            if (hasPrediction && hasLarge)
              PredictionOpener(
                session: session,
                place: (channelId: channel.id, streamId: null),
              ),
          ],
        ),
    ];
    return Padding(
      padding: EdgeInsets.fromLTRB(palette.inset, 0, palette.inset, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Outside the other column, where it would leave a gap while nobody arrives.
          GuestArrivals(session: session, channel: channel),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  if (notes.isNotEmpty)
                    // The people stay in sight, however much there is to say.
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: box.maxHeight * 0.6,
                      ),
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 12,
                          children: notes,
                        ),
                      ),
                    ),
                  if (_board?.room case final room? when isPhone)
                    // Large words and the people need their room too.
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight:
                            box.maxHeight *
                            (state.shares.isEmpty && cameras.isEmpty
                                ? 0.3
                                : 0.16),
                      ),
                      child: BoardTile(room: room, onPressed: widget.onBoard!),
                    ),
                  if (cameras.isNotEmpty) ...[
                    Expanded(
                      child: _cameraRoom(context, cameras, above: above),
                    ),
                    below(box),
                  ] else if (voice.usesButton) ...[
                    for (final picture in _pictures)
                      Expanded(flex: 3, child: picture),
                    Expanded(
                      child: ListView(
                        children: [
                          ?above,
                          for (final tile in _small)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: SizedBox(width: 220, child: tile),
                            ),
                          if (isJoining)
                            ..._waitingFor(context)
                          else
                            for (final person in state.people) _person(person),
                          CallLimits(session: session, channel: channel),
                          // The button to talk needs the room below the list.
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 12,
                              children: [
                                ...about,
                                if (!isPhone)
                                  ActivitiesButton(session: session),
                                if (hasLargeText(context) && !isTalkBelow)
                                  TalkModeSwitch(voice: voice),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    Expanded(
                      child: isJoining
                          ? ListView(children: _waitingFor(context))
                          : _CallRoom(
                              people: state.people.length,
                              pictures: _pictures,
                              small: _small,
                              above: above,
                              below: CallLimits(
                                session: session,
                                channel: channel,
                              ),
                              person: (index, {required isTile}) =>
                                  _person(state.people[index], isTile: isTile),
                            ),
                    ),
                    below(box),
                  ],
                  if (voice.usesButton && !isTalkBelow) ...[
                    TalkButton(
                      voice: voice,
                      state: state,
                      refusal: isJoining
                          ? 'You can talk once this is done'
                          : maySpeak
                          ? null
                          : session.muteReason(channel),
                    ),
                    if (!hasLargeText(context))
                      Padding(
                        // So that a thumb does not hit it by accident.
                        padding: const EdgeInsets.only(top: 4),
                        child: Center(child: TalkModeSwitch(voice: voice)),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Turns this person's camera on or around, on the page of the call on a phone.
class _PhoneCamera extends StatelessWidget {
  const _PhoneCamera();

  @override
  Widget build(BuildContext context) {
    final places = CallPlaces.of(context);
    final CallPlaces(:session, :settings, :priority) = places;
    if (session.isGuest || session.callCameraLimits == null) {
      return const SizedBox.shrink();
    }
    if (session.isCameraOn) {
      return FilledButton.tonalIcon(
        onPressed: session.calls.cameras.turnAround,
        icon: const Icon(Icons.cameraswitch_outlined),
        label: const Text('Turn around'),
      );
    }
    final open = CallActions(context, session, settings, priority).camera;
    return FilledButton.tonalIcon(
      onPressed: open,
      icon: const Icon(Icons.videocam_outlined),
      label: Text(session.cameraRefusal ?? 'Camera'),
    );
  }
}

/// Shares the screen of a phone, on the page of the call. Elsewhere the call bar does that.
class _PhoneShare extends StatelessWidget {
  const _PhoneShare();

  @override
  Widget build(BuildContext context) {
    final places = CallPlaces.of(context);
    final CallPlaces(:session, :settings, :priority) = places;
    return ListenableBuilder(
      listenable: Listenable.merge([session, session.calls.state, settings]),
      builder: (context, _) {
        final actions = CallActions(context, session, settings, priority);
        if (!actions.canShareHere) return const SizedBox.shrink();
        if (actions.stopSharing case final stop?) {
          return FilledButton.icon(
            onPressed: stop,
            icon: const Icon(Icons.stop_screen_share_outlined),
            label: const Text('Stop sharing'),
          );
        }
        if (!(session.callChannel?.may('share_screen') ?? false)) {
          return const SizedBox.shrink();
        }
        return OutlinedButton.icon(
          onPressed: actions.share,
          icon: const Icon(Icons.monitor),
          label: const Text('Share your screen'),
        );
      },
    );
  }
}

/// What this person can do with their own camera, on its tile.
class _OwnMenu extends StatelessWidget {
  const _OwnMenu();

  @override
  Widget build(BuildContext context) {
    final CallPlaces(:session, :settings, :priority) = CallPlaces.of(context);
    final actions = CallActions(context, session, settings, priority);
    return MenuAnchor(
      menuChildren: [
        if (actions.changeCamera case final change?)
          MenuItemButton(
            leadingIcon: const Icon(Icons.videocam_outlined),
            onPressed: change,
            child: const Text('Change camera'),
          )
        else
          MenuItemButton(
            leadingIcon: const Icon(Icons.cameraswitch_outlined),
            onPressed: session.calls.cameras.turnAround,
            child: const Text('Turn around'),
          ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.videocam_off_outlined),
          onPressed: actions.stopCamera,
          child: const Text('Stop camera'),
        ),
      ],
      builder: (_, menu, _) => IconButton(
        tooltip: 'Options for your camera',
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.more_horiz),
      ),
    );
  }
}

/// Shared screens and the people of a call, placed so that they use the room there is.
class _CallRoom extends StatelessWidget {
  const _CallRoom({
    required this.people,
    required this.pictures,
    this.small = const [],
    required this.person,
    this.above,
    required this.below,
  });

  final int people;
  final List<Widget> pictures;

  /// Stand before the people. Only together with [pictures].
  final List<Widget> small;

  /// Makes someone's row, or their tile.
  final Widget Function(int index, {required bool isTile}) person;

  /// Stands above everything, so that nobody has to look for it.
  final Widget? above;
  final Widget below;

  static const _gap = 12.0;
  static const _narrowestTile = 220.0, _widestTile = 360.0;
  static const _besideWidth = 220.0;

  /// The name of a shared screen and its buttons.
  static const _titleHeight = 40.0;

  /// How wide a screen of the usual shape gets in this room.
  static double _pictureWidth(double width, double height, int count) =>
      min(width, max(0, height / count - _titleHeight) * 16 / 9);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = box.maxWidth, height = box.maxHeight;
      if (pictures.isEmpty) return _tiles(width, height);
      if (above case final above?) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: _gap,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: height / 2),
              child: SingleChildScrollView(child: above),
            ),
            Expanded(
              child: _CallRoom(
                people: people,
                pictures: pictures,
                small: small,
                person: person,
                below: below,
              ),
            ),
          ],
        );
      }
      // Below the picture, the people stand beside what is small.
      final left = width - small.length * (_besideWidth + _gap);
      final hasRoomLeft = left >= _besideWidth;
      final peopleWidth = hasRoomLeft ? left : width;
      final perRow = max(1, peopleWidth ~/ _besideWidth);
      final rowHeight = 40 + ReadingScope.room(context, 20);
      final tileHeight = small.isEmpty ? 0.0 : _besideWidth * 9 / 16 + 2 * _gap;
      final belowHeight = min(
        height / 3,
        max(tileHeight, (people / perRow).ceil() * rowHeight),
      );
      final isBeside =
          _pictureWidth(width - _besideWidth - _gap, height, pictures.length) >
          _pictureWidth(width, height - belowHeight - _gap, pictures.length);
      final screens = Expanded(
        child: Column(
          children: [for (final picture in pictures) Expanded(child: picture)],
        ),
      );
      final tiles = [
        for (final tile in small)
          SizedBox(
            width: _besideWidth,
            child: Padding(
              padding: const EdgeInsets.only(bottom: _gap),
              child: tile,
            ),
          ),
      ];
      final rows = [
        for (var n = 0; n < people; n++)
          SizedBox(
            width: isBeside ? _besideWidth : peopleWidth / perRow,
            child: person(n, isTile: false),
          ),
      ];
      return isBeside
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: _gap,
              children: [
                screens,
                SizedBox(
                  width: _besideWidth,
                  child: ListView(children: [...tiles, ...rows, below]),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: _gap,
              children: [
                screens,
                SizedBox(
                  height: belowHeight,
                  child: ListView(
                    children: [
                      if (hasRoomLeft)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final tile in tiles) ...[
                              tile,
                              const SizedBox(width: _gap),
                            ],
                            Expanded(child: Wrap(children: rows)),
                          ],
                        )
                      else
                        Wrap(children: [...tiles, ...rows]),
                      below,
                    ],
                  ),
                ),
              ],
            );
    },
  );

  Widget _tiles(double width, double height) {
    final fit = max(1, (width + _gap) ~/ (_narrowestTile + _gap));
    final rows = (people / fit).ceil();
    // Rows of the same length, where that works out.
    final across = rows == 0 ? 1 : (people / rows).ceil();
    final tile = min(_widestTile, (width - _gap * (across - 1)) / across);
    return SingleChildScrollView(
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: height, minWidth: width),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ?above,
            SizedBox(
              // A little more, or rounding could push the last one to the next row.
              width: across * tile + _gap * (across - 1) + 0.5,
              child: Wrap(
                spacing: _gap,
                runSpacing: _gap,
                alignment: WrapAlignment.center,
                children: [
                  for (var n = 0; n < people; n++)
                    SizedBox(width: tile, child: person(n, isTile: true)),
                ],
              ),
            ),
            below,
          ],
        ),
      ),
    );
  }
}

class _Person extends StatelessWidget {
  const _Person({
    super.key,
    required this.session,
    required this.channel,
    required this.person,
    required this.state,
    required this.volumes,
    required this.priority,
    required this.recordings,
    this.isTile = false,
  });

  /// Whether they stand in a tile, with a large picture, instead of a row.
  final bool isTile;
  final Session session;
  final Channel channel;
  final CallPerson person;
  final CallState state;
  final CallVolumes volumes;
  final PrioritySpeakers priority;
  final Recordings recordings;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final facts = PersonInCall(
      session: session,
      channel: channel,
      person: person,
      state: state,
      priority: priority,
      recordings: recordings,
    );
    // The ring takes its room all the time, so that nothing moves.
    final picture = DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(
          width: 3,
          color: facts.isTalking ? palette.accent : Colors.transparent,
        ),
        borderRadius: BorderRadius.circular(isTile ? 22 : 14),
      ),
      child: Padding(
        padding: const EdgeInsets.all(5),
        child: PersonPicture(
          id: person.userId,
          name: person.name,
          size: isTile ? 64 : 38,
          opensProfile: true,
          ring: palette.accent,
        ),
      ),
    );
    final words = facts.words(context, isCentered: isTile);
    Widget place(Widget? menu) => isTile
        ? _tile(context, picture, words, menu)
        : _row(picture, words, menu);
    if (person.isMe) return place(null);
    return CallerMenu.withButton(
      session: session,
      userId: person.userId,
      channel: channel,
      volumes: volumes,
      before: facts.deviceEntries(context),
      builder: place,
    );
  }

  Widget _tile(
    BuildContext context,
    Widget picture,
    List<Widget> words,
    Widget? menu,
  ) {
    final palette = context.palette;
    return Container(
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: palette.corners,
      ),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 14, 10, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(child: picture),
                const SizedBox(height: 4),
                ...words,
                Center(
                  child: WatchButton(
                    session: session,
                    channelId: channel.id,
                    userId: person.userId,
                  ),
                ),
              ],
            ),
          ),
          if (menu != null) Positioned(top: 2, right: 2, child: menu),
        ],
      ),
    );
  }

  Widget _row(Widget picture, List<Widget> words, Widget? menu) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        spacing: 11,
        children: [
          picture,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: words,
            ),
          ),
          WatchButton(
            session: session,
            channelId: channel.id,
            userId: person.userId,
          ),
          ?menu,
        ],
      ),
    );
  }
}
