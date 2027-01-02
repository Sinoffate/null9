import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../guests/guest_mark.dart';
import '../guests/models.dart';
import '../recording/recording_parts.dart';
import '../screens/caller_menu.dart';
import '../screens/caller_sign.dart';
import '../call_signs/sign_parts.dart';
import '../screens/closed_sign.dart';
import '../screens/person_in_call.dart';
import '../screens/trust_sign.dart';
import '../state/closed.dart';
import '../theme/palette.dart';
import 'interface_host.dart';

/// Someone in a voice channel, as far as this device knows: the same as their row in the
/// list of channels.
class SceneCaller {
  SceneCaller._(InterfaceHost host, this.channel, this.id, Caller caller)
    : name = host.session.nameIn(channel.id, id),
      isMe = id == host.session.account.id,
      guest = host.session.guestSignOf(id),
      isInMyCall = channel.id == host.session.callChannel?.id,
      isTalking = host.session.isTalkingIn(channel.id, id),
      closed = host.session.closedIn(channel.id, id),
      hand = host.session.signs.handOf(channel.id, id),
      breakMinutes = host.session.signs.breakOf(channel.id, id),
      isAside = host.session.aside.isAsideIn(channel.id, id),
      isMutedByModerator = caller.isMuted,
      isRecording =
          caller.isRecording ||
          channel.id == host.session.callChannel?.id &&
              host.recordings.isRecording(id),
      isPriority = caller.isPriority,
      isSharing = caller.isSharing,
      volume = host.volumes.of(id),
      sign = callerSignOf(host.session, channel, id),
      devices = channel.id != host.session.callChannel?.id
          ? const []
          : [
              for (final person in host.session.calls.state.value.people)
                if (person.userId == id)
                  PersonInCall(
                    session: host.session,
                    channel: channel,
                    person: person,
                    state: host.session.calls.state.value,
                    priority: host.priority,
                    recordings: host.recordings,
                  ),
            ];

  final Channel channel;
  final String id;
  final String name;

  /// Whose guest they are. Null for everyone else.
  final GuestSign? guest;

  /// [name] for a sentence.
  String get nameInWords => guest == null ? name : '$name (${guest!.inText})';
  final bool isMe;

  /// Whether this device can hear them.
  final bool isInMyCall;
  final bool isTalking;
  final Closed closed;

  /// The place of their raised hand, and the minutes of their break. Null without.
  final int? hand;
  final int? breakMinutes;

  /// Whether the call does not hear them, because they talk with a few others.
  final bool isAside;
  final bool isMutedByModerator;
  final bool isRecording;
  final bool isPriority;
  final bool isSharing;

  /// How loud they are for this person alone. 1 is normal.
  final double volume;

  /// What is known about their encryption and device, where that matters.
  final CallerSign? sign;

  /// Whether something about them must never be out of sight.
  bool get mustShow =>
      isRecording || (sign != null && sign!.words != 'Connecting');

  /// Their devices in this person's own call. The page of the call says the same of them.
  final List<PersonInCall> devices;

  /// Everything about them, for a screen reader and whoever points at them.
  String get inWords => [
    isMe ? '$name (you)' : name,
    ?guest?.text,
    if (isRecording) 'Recording this call',
    if (isPriority) 'Priority speaker',
    if (isSharing) 'Sharing a screen',
    ...signWords(hand: hand, breakMinutes: null, isAside: false),
    if (devices.isNotEmpty) ...{
      for (final device in devices) ...[
        if (device.isBlocked) soundBlocked,
        if (device.about.isNotEmpty) device.about,
      ],
    } else ...[
      if (isTalking) 'Talking',
      ?sign?.words,
      ...signWords(hand: null, breakMinutes: breakMinutes, isAside: isAside),
      if (closed == Closed.everything) 'Deafened',
      if (isMutedByModerator)
        'Muted by a moderator'
      else if (closed == Closed.microphone)
        'Muted',
    ],
  ].join('. ');
}

/// Everyone in the call in [channel], by name, and this person last. The channel is on the
/// server on screen, or is that of this person's own call.
List<SceneCaller> sceneCallers(InterfaceHost host, Channel channel) =>
    [
      for (final MapEntry(key: id, value: caller)
          in host.session.callersIn(channel.id).entries)
        SceneCaller._(host, channel, id, caller),
    ]..sort((a, b) {
      if (a.isMe != b.isMe) return a.isMe ? 1 : -1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

/// The same number for the same id, on every device and after every start.
int steadyNumber(String id) {
  var number = 7;
  for (final unit in id.codeUnits) {
    number = (number * 31 + unit) & 0x3FFFFFFF;
  }
  return number;
}

/// One of [most] colours for each of [ids]: the same one for the same person, unless
/// someone else in the room has it already.
Map<String, int> coloursOf(Iterable<String> ids, int most) {
  final free = <int>{};
  final colours = <String, int>{};
  for (final id in ids.toList()..sort()) {
    if (free.isEmpty) free.addAll([for (var n = 0; n < most; n++) n]);
    var colour = steadyNumber(id) % most;
    while (!free.remove(colour)) {
      colour = (colour + 1) % most;
    }
    colours[id] = colour;
  }
  return colours;
}

/// Picks who gets a place where there is not room for everyone.
///
/// Whoever talks gets one, and keeps it until someone else needs it, so that nobody jumps
/// around. Whoever records or has a warning always has one, and so has this person.
class Places {
  /// When each person last talked, as a count of the looks at them.
  final _talked = <String, int>{};
  Set<String> _seated = {};
  int _looks = 0;

  List<SceneCaller> pick(List<SceneCaller> all, int room) {
    _looks++;
    for (final one in all) {
      if (one.isTalking) _talked[one.id] = _looks;
    }
    if (all.length <= room) {
      _seated = {for (final one in all) one.id};
      return all;
    }
    int rank(SceneCaller one) => one.mustShow
        ? 3
        : one.isMe
        ? 2
        : one.isTalking
        ? 1
        : 0;
    final byNeed = [...all]
      ..sort((a, b) {
        if (rank(a) != rank(b)) return rank(b) - rank(a);
        final spoke = (_talked[b.id] ?? 0) - (_talked[a.id] ?? 0);
        if (spoke != 0) return spoke;
        final isA = _seated.contains(a.id), isB = _seated.contains(b.id);
        if (isA != isB) return isA ? -1 : 1;
        return all.indexOf(a) - all.indexOf(b);
      });
    _seated = {for (final one in byNeed.take(room)) one.id};
    return [
      for (final one in all)
        if (_seated.contains(one.id)) one,
    ];
  }
}

/// The app's usual signs about someone: a warning, recording, muted and deafened.
class CallerSigns extends StatelessWidget {
  const CallerSigns(this.caller, {super.key, this.isNarrow = false});

  final SceneCaller caller;

  /// Whether there is only room for icons.
  final bool isNarrow;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final guest = guestColour(palette, isOnList: true);
    final signs = [
      if (caller.guest != null)
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            Icon(guestIcon, size: 16, color: guest),
            if (!isNarrow)
              Text(
                'Guest',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: guest,
                ),
              ),
          ],
        ),
      if (caller.sign case (:final trust, :final isBlocked, :final words)?
          when isBlocked || trust != null)
        Tooltip(
          message: words,
          excludeFromSemantics: true,
          child: isBlocked || trust == null
              ? Icon(
                  Icons.warning_amber_rounded,
                  size: 16,
                  color: palette.listDanger,
                )
              : TrustIcon(trust, place: SignPlace.list, size: 16),
        ),
      if (caller.isRecording)
        Tooltip(
          message: 'Recording',
          excludeFromSemantics: true,
          child: Icon(recordingIcon, size: 16, color: palette.listDanger),
        ),
      ...handAndBreak(
        context,
        hand: caller.hand,
        breakMinutes: caller.breakMinutes,
        isAside: caller.isAside,
        isOnBar: true,
      ),
      ...closedSigns(
        caller.closed,
        isMutedByModerator: caller.isMutedByModerator,
        colour: palette.listText,
        moderatorColour: palette.listDanger,
        // They lie over a picture.
        isNarrow: true,
      ),
    ];
    if (signs.isEmpty) return const SizedBox.shrink();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.list,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Row(mainAxisSize: MainAxisSize.min, spacing: 5, children: signs),
      ),
    );
  }
}

/// Sound waves in a circle beside whoever talks, so that it takes no eye for colours.
class TalkingSign extends StatelessWidget {
  const TalkingSign({
    super.key,
    required this.colour,
    required this.ink,
    this.size = 34,
  });

  final Color colour;
  final Color ink;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: colour, shape: BoxShape.circle),
    child: Icon(Icons.graphic_eq, size: size * 0.62, color: ink),
  );
}

/// The picture of someone, which opens the usual menu about them with a click, a right
/// click or a key. This person's own has no menu, as everywhere.
class CallerFigure extends StatelessWidget {
  const CallerFigure({
    super.key,
    required this.host,
    required this.caller,
    required this.child,
  });

  final InterfaceHost host;
  final SceneCaller caller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (caller.isMe) {
      return Semantics(
        container: true,
        label: caller.inWords,
        excludeSemantics: true,
        child: Tooltip(message: caller.inWords, child: child),
      );
    }
    return CallerMenu(
      session: host.session,
      userId: caller.id,
      channel: caller.channel,
      volumes: host.volumes,
      child: Builder(
        builder: (context) {
          final open = MenuController.maybeOf(context)?.open;
          return Semantics(
            container: true,
            button: true,
            label: caller.inWords,
            onTap: open,
            excludeSemantics: true,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: open,
                child: Tooltip(message: caller.inWords, child: child),
              ),
            ),
          );
        },
      ),
    );
  }
}
