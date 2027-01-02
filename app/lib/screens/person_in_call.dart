import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../aside/aside_parts.dart';
import '../call/call_key_link.dart';
import '../call/call_service.dart';
import '../guests/guest_mark.dart';
import '../guests/models.dart';
import '../call_signs/call_signs.dart';
import '../call_signs/sign_parts.dart';
import '../permissions/call_moderation.dart';
import '../permissions/ranks.dart';
import '../profiles/person_name.dart';
import '../recording/recording_parts.dart';
import '../recording/recordings.dart';
import '../soundboard/soundboard_scope.dart';
import '../state/closed.dart';
import '../state/code_checks.dart';
import '../state/priority_speakers.dart';
import '../state/session.dart';
import '../stream_details/person_connection.dart';
import '../theme/palette.dart';
import '../type_to_talk/reading_sign.dart';
import 'call_bar.dart' show MicrophoneSign;
import 'closed_sign.dart';
import 'priority_parts.dart';
import 'trust_sign.dart';
import 'who_is_here.dart';

/// What there is to say about one device in this person's own call. Every interface takes
/// it from here, so that none of them can leave out a warning.
class PersonInCall {
  PersonInCall({
    required this.session,
    required this.channel,
    required this.person,
    required this.state,
    required this.priority,
    required this.recordings,
  });

  final Session session;
  final Channel channel;
  final CallPerson person;
  final CallState state;
  final PrioritySpeakers priority;
  final Recordings recordings;

  CodeChecks get checks => session.codeChecks;

  late final Caller? _caller = session.callersIn(channel.id)[person.userId];

  /// The name of who let them in after a knock. Null for who is there without that.
  late final String? letInBy = switch (_caller?.letInBy) {
    final by? when session.triesLater =>
      by == session.account.id ? 'you' : session.nameOf(by),
    _ => null,
  };
  late final int? hand = session.signs.handOf(channel.id, person.userId);
  late final int? breakMinutes = session.signs.breakOf(
    channel.id,
    person.userId,
  );
  late final bool isAside = session.aside.isAsideIn(channel.id, person.userId);

  /// To the call, or to this person where both stepped aside.
  late final bool isTalking =
      person.isTalking && !person.isMuted ||
      (state.aside?.talking.contains(person.userId) ?? false);
  late final bool isPriority = priority.isOne(person.userId);
  late final bool isRecording = recordings.isRecording(person.userId);
  late final bool isMutedByModerator = _caller?.isMuted ?? false;

  /// This is about one device, and its microphone is what the app sees by itself.
  late final bool isMuted = person.isMuted && person.isConnected;
  late final bool isDeafened = person.isMe
      ? state.isDeafened
      : isMuted && (_caller?.isDeafened ?? false);
  late final bool _hasKeys =
      !person.isMe && checks.code != null && person.deviceKey != null;
  late final DeviceTrust trust = checks.trustOf(person);

  /// Whether [trust] has a sign beside the name. The rest is in the window behind
  /// "Encrypted".
  late final bool hasTrustSign = _hasKeys && standsOut(trust);
  late final bool _isClosed = !person.isEncrypted && !person.isMuted;

  /// Whether their sound stays off because its encryption is not confirmed.
  late final bool isBlocked = _isClosed && state.overdue.contains(person.id);

  /// Tells apart people with the same name.
  String get name =>
      person.isMe ? '${person.name} (you)' : checks.nameOf(person);

  /// What stands beside [name] for a guest. Null for everyone else.
  late final GuestSign? guest = session.guestSignOf(person.userId);

  /// [name] with whose guest they are, where no [GuestMark] stands beside it.
  String get nameInWords => guest == null ? name : '$name, ${guest!.inText}';

  /// Everything about them that has no line of its own in [words]. Can be empty.
  late final String about = _about();

  /// Whether there is something about them that a sign beside a picture does not say: a
  /// problem, a recording, a screen to watch or a sign of trust. An interface with only
  /// pictures shows [words] for them.
  late final bool needsWords =
      guest != null ||
      isRecording ||
      isBlocked ||
      hasTrustSign ||
      !person.isConnected ||
      !person.isMe && checks.code != null && person.deviceKey == null ||
      person.isSilent && !person.isMuted ||
      recordings.isMissing(person.id) ||
      (_caller?.isSharing ?? false) ||
      (_caller?.watchGroups.isNotEmpty ?? false) ||
      session.triesLater && (_caller?.terminals.isNotEmpty ?? false);

  String _about() {
    final volume = (person.volume * 100).round();
    final maySpeak = state.maySpeak && !channel.isMutedHere;
    final isSilent = person.isSilent && !person.isMuted;
    return [
      if (letInBy case final by?) 'Here for this visit, let in by $by',
      if (isTalking) 'Talking',
      if (breakMinutes case final minutes?) breakWords(minutes),
      if (isAside) asideWords,
      if (isDeafened) 'Deafened',
      if (person.isMe && !maySpeak)
        session.muteReason(channel)
      else if (isMutedByModerator)
        'Muted by a moderator'
      else if (state.microphoneProblem case final problem? when person.isMe)
        problem.short
      else if (isMuted && !isDeafened)
        'Muted',
      if (CallLimits.isFor(channel) && (_caller?.isBeingRemoved ?? false))
        'Not yet removed',
      if (!person.isConnected) 'Can listen, but is not connected',
      if (checks.code != null && person.deviceKey == null)
        'Cannot listen yet, no keys',
      if (hasTrustSign) trustWords(checks, person),
      if (isSilent)
        person.isMe ? MicrophoneSign.noSound : 'No sound from them yet'
      else if (_isClosed && !isBlocked)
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
  }

  /// The icons beside their name, which can stand on the dark colour of the call bar.
  List<Widget> signs(BuildContext context, {bool isOnBar = false}) {
    final palette = context.palette;
    return [
      if (hasTrustSign)
        TrustIcon(trust, place: isOnBar ? SignPlace.list : SignPlace.window),
      ...handAndBreak(
        context,
        hand: hand,
        breakMinutes: breakMinutes,
        isAside: isAside,
        isOnBar: isOnBar,
      ),
      ...closedSigns(
        isDeafened
            ? Closed.everything
            : isMuted
            ? Closed.microphone
            : Closed.nothing,
        isMutedByModerator: isMutedByModerator,
        colour: isOnBar ? palette.listMuted : palette.muted,
        moderatorColour: isOnBar ? palette.listDanger : palette.danger,
      ),
    ];
  }

  /// Their name, and below it everything there is to say.
  List<Widget> words(BuildContext context, {bool isCentered = false}) {
    final palette = context.palette;
    final along = isCentered
        ? MainAxisAlignment.center
        : MainAxisAlignment.start;
    final align = isCentered ? TextAlign.center : TextAlign.start;
    final title = PersonName(
      name,
      id: person.userId,
      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
      roleColour: palette.roleOnMain(
        session.colourRoleOf(person.userId)?.color,
      ),
    );
    final until = switch (guest?.until) {
      final time? => 'Until ${clockText(context, time)}',
      null => null,
    };
    return [
      if (guest case final guest?) ...[
        Wrap(
          alignment: isCentered ? WrapAlignment.center : WrapAlignment.start,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 2,
          children: [title, GuestMark(guest), ...signs(context)],
        ),
        const SizedBox(height: 2),
      ] else
        Row(
          mainAxisAlignment: along,
          spacing: 6,
          children: [
            Flexible(child: title),
            ...signs(context),
          ],
        ),
      if (isRecording)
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
          [
            about.isNotEmpty
                ? about
                : person.isMe &&
                      (state.isMicrophoneOpen || (state.aside?.isOpen ?? false))
                ? 'Mic on'
                : 'Listening',
            ?until,
          ].join('. '),
          textAlign: align,
          style: TextStyle(fontSize: 14, color: palette.muted),
        ),
      // This person's own has a panel with more.
      if (!person.isMe)
        ConnectionLine(
          session: session,
          channelId: channel.id,
          userId: person.userId,
          isCentered: isCentered,
        ),
      if (person.isPlayingSound && person.volume > 0)
        Row(
          mainAxisAlignment: along,
          children: [
            Flexible(
              child: SoundSign(
                person.isReadingOut ? 'Reads out' : 'Playing a sound',
                icon: person.isReadingOut
                    ? readsOutIcon
                    : Icons.play_arrow_outlined,
                colour: palette.warning,
              ),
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
  }

  /// What can be done about their device, as entries of a menu.
  List<Widget> deviceEntries(BuildContext context) => [
    if (_hasKeys && trust != DeviceTrust.verified)
      MenuItemButton(
        leadingIcon: TrustIcon(trust, place: SignPlace.window, size: 18),
        onPressed: trust.isWarning || checks.checkOf(person) != null
            ? () => lookAt(context, person)
            : null,
        child: Text(trust.isWarning ? 'Look closer' : 'Compare codes'),
      ),
  ];
}
