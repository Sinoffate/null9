import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../call/call_key_link.dart';
import '../call/call_service.dart';
import '../permissions/call_moderation.dart';
import '../permissions/parts.dart' show Muted, attempt;
import '../permissions/ranks.dart';
import '../permissions/timeouts.dart';
import '../profiles/person_picture.dart';
import '../recording/recording_parts.dart';
import '../recording/recordings.dart';
import '../state/call_volumes.dart';
import '../state/closed.dart';
import '../state/code_checks.dart';
import '../state/priority_speakers.dart';
import '../state/session.dart';
import '../stream_details/call_details_button.dart';
import '../stream_windows/stream_picture.dart';
import '../stream_windows/stream_source.dart';
import '../theme/palette.dart';
import '../ui/device_picker.dart';
import 'call_bar.dart' show MicrophoneSign, canShare;
import 'call_errors.dart';
import 'caller_menu.dart';
import 'closed_sign.dart';
import 'hold_to_talk.dart';
import 'join_call.dart';
import 'microphone_note.dart';
import 'parts.dart';
import 'priority_parts.dart';
import '../soundboard/soundboard_scope.dart';
import 'trust_sign.dart';
import 'watch_parts.dart';
import 'who_is_here.dart';

/// A voice channel: a way in, or the people and screens in the call.
class VoiceView extends StatelessWidget {
  const VoiceView({
    super.key,
    required this.session,
    required this.channel,
    required this.volumes,
    required this.priority,
    required this.recordings,
    this.isPhone = false,
  });

  final Session session;
  final Channel channel;
  final CallVolumes volumes;
  final PrioritySpeakers priority;
  final Recordings recordings;

  /// Phones have no room for the details of the connection beside the name of the call.
  final bool isPhone;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([session.calls.state, recordings]),
    builder: (context, _) => session.callChannel?.id == channel.id
        ? _InCall(
            session: session,
            state: session.calls.state.value,
            channel: channel,
            volumes: volumes,
            priority: priority,
            recordings: recordings,
            isPhone: isPhone,
          )
        : _Join(session: session, channel: channel),
  );
}

/// The way in for someone who looks at a channel without being in its call.
class _Join extends StatelessWidget {
  const _Join({required this.session, required this.channel});

  final Session session;
  final Channel channel;

  List<String> get _recorders => [
    for (final MapEntry(key: id, value: caller)
        in session.callers(channel.id).entries)
      if (caller.isRecording) session.nameOf(id),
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
                if (caller.isSharing || caller.watchGroups.isNotEmpty)
                  Row(
                    spacing: 11,
                    children: [
                      Avatar(id: id, name: session.nameOf(id)),
                      Expanded(
                        child: Text(
                          '${session.nameOf(id)} shares a screen',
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
class _InCall extends StatelessWidget {
  const _InCall({
    required this.session,
    required this.state,
    required this.channel,
    required this.volumes,
    required this.priority,
    required this.recordings,
    required this.isPhone,
  });

  final Session session;
  final Channel channel;
  final CallState state;
  final CallVolumes volumes;
  final PrioritySpeakers priority;
  final Recordings recordings;
  final bool isPhone;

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
    checks: session.codeChecks,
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
    final about = [
      if (isPhone && state.phase == CallPhase.inCall)
        CallDetailsButton(
          connection: calls.connection,
          colour: palette.muted,
          warning: palette.warning,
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
          ),
          DevicePicker(
            label: 'Speaker',
            load: calls.speakers,
            onPicked: (device) =>
                voice.change(voice.settings.withSpeaker(device.id)),
          ),
        ],
      ),
    ];
    return Padding(
      padding: EdgeInsets.fromLTRB(palette.inset, 0, palette.inset, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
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
          if (state.phase == CallPhase.inCall && !maySpeak)
            Note(
              icon: Icons.mic_off_outlined,
              text:
                  '${session.muteReason(channel)}. You can still listen'
                  '${channel.may('share_screen') && canShare(calls) ? ', and share your screen without its sound' : ''}.'
                  '${channel.isMutedHere ? ' When this ends, you stay muted until you unmute yourself.' : ''}',
            ),
          if (voice.usesButton) ...[
            for (final share in state.shares)
              Expanded(flex: 3, child: _picture(share)),
            Expanded(
              child: ListView(
                children: [
                  ?blocked,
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
                        if (hasLargeText(context)) TalkModeSwitch(voice: voice),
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
                      pictures: [
                        for (final share in state.shares) _picture(share),
                      ],
                      above: blocked,
                      below: CallLimits(session: session, channel: channel),
                      person: (index, {required isTile}) =>
                          _person(state.people[index], isTile: isTile),
                    ),
            ),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: about.reversed.toList(),
            ),
          ],
          if (voice.usesButton) ...[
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
    );
  }
}

/// Shared screens and the people of a call, placed so that they use the room there is.
class _CallRoom extends StatelessWidget {
  const _CallRoom({
    required this.people,
    required this.pictures,
    required this.person,
    this.above,
    required this.below,
  });

  final int people;
  final List<Widget> pictures;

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
                person: person,
                below: below,
              ),
            ),
          ],
        );
      }
      final perRow = max(1, width ~/ _besideWidth);
      final rowHeight = 40 + MediaQuery.textScalerOf(context).scale(20);
      final belowHeight = min(height / 3, (people / perRow).ceil() * rowHeight);
      final isBeside =
          _pictureWidth(width - _besideWidth - _gap, height, pictures.length) >
          _pictureWidth(width, height - belowHeight - _gap, pictures.length);
      final screens = Expanded(
        child: Column(
          children: [for (final picture in pictures) Expanded(child: picture)],
        ),
      );
      final rows = [
        for (var n = 0; n < people; n++)
          SizedBox(
            width: isBeside ? _besideWidth : width / perRow,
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
                  child: ListView(children: [...rows, below]),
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
                      Wrap(children: rows),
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
    required this.checks,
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
  final CodeChecks checks;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isTalking = person.isTalking && !person.isMuted;
    final volume = (person.volume * 100).round();
    final isPriority = priority.isOne(person.userId);
    final caller = session.callers(channel.id)[person.userId];
    final isMutedByModerator = caller?.isMuted ?? false;
    // This is about one device, and its microphone is what the app sees by itself.
    final isMuted = person.isMuted && person.isConnected;
    final isDeafened = person.isMe
        ? state.isDeafened
        : isMuted && (caller?.isDeafened ?? false);
    final maySpeak = state.maySpeak && !channel.isMutedHere;
    final hasKeys =
        !person.isMe && checks.code != null && person.deviceKey != null;
    final trust = checks.trustOf(person);
    // The rest is in the window behind "Encrypted".
    final hasSign = hasKeys && standsOut(trust);
    final isSilent = person.isSilent && !person.isMuted;
    final isClosed = !person.isEncrypted && !person.isMuted;
    final isBlocked = isClosed && state.overdue.contains(person.id);
    final about = [
      if (isTalking) 'Talking',
      if (isDeafened) 'Deafened',
      if (person.isMe && !maySpeak)
        session.muteReason(channel)
      else if (isMutedByModerator)
        'Muted by a moderator'
      else if (state.microphoneProblem case final problem? when person.isMe)
        problem.short
      else if (isMuted && !isDeafened)
        'Muted',
      if (CallLimits.isFor(channel) && (caller?.isBeingRemoved ?? false))
        'Not yet removed',
      if (!person.isConnected) 'Can listen, but is not connected',
      if (checks.code != null && person.deviceKey == null)
        'Cannot listen yet, no keys',
      if (hasSign) trustWords(checks, person),
      if (isSilent)
        person.isMe ? MicrophoneSign.noSound : 'No sound from them yet'
      else if (isClosed && !isBlocked)
        'Checking encryption',
      if (recordings.isMissing(person.id)) 'Not recorded yet',
      if (state.heardByViewers.contains(person.id))
        person.isMe ? 'Viewers hear you' : 'Viewers hear their microphone',
      if (volume != 100) 'Volume $volume%',
      if (state.isPriorityHeard &&
          !person.isMe &&
          !isPriority &&
          !person.isMuted)
        switch (priority.names) {
          [final name] => 'Quieter while $name talks',
          _ => 'Quieter while a priority speaker talks',
        },
    ].join('. ');
    final along = isTile ? MainAxisAlignment.center : MainAxisAlignment.start;
    final align = isTile ? TextAlign.center : TextAlign.start;
    // The ring takes its room all the time, so that nothing moves.
    final picture = DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(
          width: 3,
          color: isTalking ? palette.accent : Colors.transparent,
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
        ),
      ),
    );
    final words = [
      Row(
        mainAxisAlignment: along,
        spacing: 6,
        children: [
          Flexible(
            child: Text(
              person.isMe ? '${person.name} (you)' : checks.nameOf(person),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: palette.roleOnMain(
                  session.colourRoleOf(person.userId)?.color,
                ),
              ),
            ),
          ),
          if (hasSign) TrustIcon(trust, place: SignPlace.window),
          ...closedSigns(
            isDeafened
                ? Closed.everything
                : isMuted
                ? Closed.microphone
                : Closed.nothing,
            isMutedByModerator: isMutedByModerator,
            colour: palette.muted,
            moderatorColour: palette.danger,
          ),
        ],
      ),
      if (recordings.isRecording(person.userId))
        Row(
          mainAxisAlignment: along,
          children: [
            Flexible(
              child: RecordingMark(colour: palette.danger, fontSize: 14),
            ),
          ],
        ),
      if (isBlocked)
        Row(
          mainAxisAlignment: along,
          spacing: 6,
          children: [
            Icon(Icons.warning_amber_rounded, size: 16, color: palette.danger),
            Flexible(
              child: Text(
                soundBlocked,
                style: TextStyle(fontSize: 14, color: palette.danger),
              ),
            ),
          ],
        ),
      if (about.isNotEmpty || !isBlocked)
        Text(
          about.isNotEmpty
              ? about
              : person.isMe && state.isMicrophoneOpen
              ? 'Mic on'
              : 'Listening',
          textAlign: align,
          style: TextStyle(fontSize: 14, color: palette.muted),
        ),
      if (person.isPlayingSound && person.volume > 0)
        Row(
          mainAxisAlignment: along,
          children: [
            Flexible(
              child: SoundSign('Playing a sound', colour: palette.warning),
            ),
          ],
        ),
      if (isPriority)
        Row(
          mainAxisAlignment: along,
          children: [
            Flexible(
              child: PrioritySign('Priority speaker', colour: palette.warning),
            ),
          ],
        ),
    ];
    final before = [
      if (hasKeys && trust != DeviceTrust.verified)
        MenuItemButton(
          leadingIcon: TrustIcon(trust, place: SignPlace.window, size: 18),
          onPressed: trust.isWarning || checks.checkOf(person) != null
              ? () => lookAt(context, person)
              : null,
          child: Text(trust.isWarning ? 'Look closer' : 'Compare codes'),
        ),
    ];
    Widget place(Widget? menu) => isTile
        ? _tile(context, picture, words, menu)
        : _row(picture, words, menu);
    if (person.isMe) return place(null);
    return CallerMenu.withButton(
      session: session,
      userId: person.userId,
      channel: channel,
      volumes: volumes,
      before: before,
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
