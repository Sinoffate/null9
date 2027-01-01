import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../call_signs/sign_parts.dart';
import '../state/session.dart';
import 'models.dart';
import 'parts.dart';
import 'protection.dart';
import 'ranks.dart';

/// Lowers the hand of someone in the call in [channel]. It doesn't matter how they rank,
/// because it takes nothing from them.
List<Widget> handActions(
  BuildContext context,
  Session session,
  String userId,
  Channel channel,
) => [
  if (session.signs.handOf(channel.id, userId) != null &&
      channel.may('mute_members'))
    MenuItemButton(
      leadingIcon: const Icon(handIcon),
      onPressed: () => attempt(
        context,
        session,
        () => session.api.lowerHand(channel.id, userId),
      ),
      child: const Text('Lower their hand'),
    ),
];

/// What can be done about someone who is in the call in [channel] or streams there, as
/// menu entries.
/// Only for people ranked below the viewer.
List<Widget> callActions(
  BuildContext context,
  Session session,
  String userId,
  Channel channel,
) {
  final api = session.api.permissions;
  final caller = session.callers(channel.id)[userId];
  final isInCall = caller != null;
  final isMuted = caller?.isMuted ?? false;
  final others = [
    for (final other in session.server?.channels ?? const <Channel>[])
      if (other.kind == ChannelKind.voice &&
          other.id != channel.id &&
          other.may('move_members') &&
          session.mayAct(Act.move, userId, place: Place.channel(other.id)) &&
          session.outranksIn(Place.channel(other.id), Subject.person(userId)))
        other,
  ];
  final here = Place.channel(channel.id);
  final mayMute =
      channel.may('mute_members') &&
      session.mayAct(Act.mute, userId, place: here);
  final mayMove = session.mayAct(Act.move, userId, place: here);
  return [
    if (isInCall && mayMute)
      MenuItemButton(
        leadingIcon: Icon(isMuted ? Icons.mic_none : Icons.mic_off_outlined),
        onPressed: () => attempt(
          context,
          session,
          () => api.setMutedInCall(channel.id, userId, isMuted: !isMuted),
        ),
        child: Text(isMuted ? 'End mute for everyone' : 'Mute for everyone'),
      ),
    if (isInCall &&
        session.showsCameras &&
        mayMute &&
        (caller.hasCameraOn || caller.isCameraStopped))
      MenuItemButton(
        leadingIcon: Icon(
          caller.isCameraStopped
              ? Icons.videocam_outlined
              : Icons.videocam_off_outlined,
        ),
        onPressed: () => attempt(
          context,
          session,
          () => api.setCameraStopped(
            channel.id,
            userId,
            isStopped: !caller.isCameraStopped,
          ),
        ),
        child: Text(
          caller.isCameraStopped ? 'Allow their camera' : 'Stop their camera',
        ),
      ),
    if (mayMove && channel.may('move_members') && isInCall && others.isNotEmpty)
      SubmenuButton(
        leadingIcon: const Icon(Icons.drive_file_move_outline),
        menuChildren: [
          for (final other in others)
            MenuItemButton(
              onPressed: () => attempt(
                context,
                session,
                () => api.moveToCall(channel.id, userId, toChannelId: other.id),
              ),
              child: Text(other.name),
            ),
        ],
        child: const Text('Move to a voice channel'),
      ),
    if (mayMove && channel.may('take_out_members'))
      MenuItemButton(
        leadingIcon: const Icon(Icons.call_end_outlined),
        onPressed: () {
          final name = session.nameOf(userId);
          askFirst(
            context,
            session,
            title: isInCall
                ? 'Take $name out of the call?'
                : 'Take $name out of ${channel.name}?',
            text:
                '${isInCall ? '' : 'Their stream ends. '}'
                '$name cannot join ${channel.name} again until someone lets '
                'them back in, or the call has been empty for half a minute.',
            action: 'Take out',
            onAction: () async {
              await api.setTakenOut(channel.id, userId, isTakenOut: true);
              await session.reload();
            },
          );
        },
        child: Text(
          isInCall ? 'Take out of the call' : 'Take out of ${channel.name}',
        ),
      ),
  ];
}

/// Who is kept out of the call in [channel], and who is muted there without
/// being in it, with a way to end each. Shows nothing to people who may not.
class CallLimits extends StatelessWidget {
  const CallLimits({super.key, required this.session, required this.channel});

  final Session session;
  final Channel channel;

  /// Whether the viewer moderates calls in [channel].
  static bool isFor(Channel channel) =>
      channel.may('mute_members') ||
      channel.may('move_members') ||
      channel.may('take_out_members');

  @override
  Widget build(BuildContext context) {
    final mayMute = channel.may('mute_members');
    final mayLetIn = channel.may('take_out_members');
    if (!isFor(channel)) return const SizedBox.shrink();
    final callers = session.callers(channel.id);
    final api = session.api.permissions;
    return Loaded(
      key: ValueKey(channel.id),
      initial: const <CallLimit>[],
      load: () => api.callLimits(channel.id),
      // No live update says that a limit changed, but the call often shows it.
      version: '$callers ${session.server?.seq}',
      builder: (context, limits, reload) {
        final shown = [
          for (final limit in limits)
            if (!limit.isCameraStopped || session.showsCameras)
              if (limit.isTakenOut || !callers.containsKey(limit.userId)) limit,
        ];
        if (shown.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 16),
            const SectionTitle('Kept out or muted'),
            for (final limit in shown)
              PermissionRow(
                title: session.nameOf(limit.userId),
                detail: [
                  limit.isTakenOut
                      ? 'Taken out of the call'
                      : limit.isCameraStopped
                      ? 'May not turn on their camera'
                      : 'Muted when they join',
                  if (callers[limit.userId]?.isBeingRemoved ?? false)
                    'Not yet removed',
                  if (limit.setBy case final by?) 'By ${session.nameOf(by)}',
                ].join('. '),
                control:
                    !session.outranksIn(
                          Place.channel(channel.id),
                          Subject.person(limit.userId),
                        ) ||
                        !(limit.isTakenOut ? mayLetIn : mayMute) ||
                        !session.mayAct(
                          limit.isTakenOut ? Act.move : Act.mute,
                          limit.userId,
                          place: Place.channel(channel.id),
                        )
                    ? const SizedBox.shrink()
                    : OutlinedButton(
                        onPressed: () async {
                          await attempt(
                            context,
                            session,
                            () => limit.isTakenOut
                                ? api.setTakenOut(
                                    channel.id,
                                    limit.userId,
                                    isTakenOut: false,
                                  )
                                : limit.isCameraStopped
                                ? api.setCameraStopped(
                                    channel.id,
                                    limit.userId,
                                    isStopped: false,
                                  )
                                : api.setMutedInCall(
                                    channel.id,
                                    limit.userId,
                                    isMuted: false,
                                  ),
                          );
                          // It may have ended by itself already.
                          await reload();
                        },
                        child: Text(
                          limit.isTakenOut
                              ? 'Let back in'
                              : limit.isCameraStopped
                              ? 'Allow camera'
                              : 'End mute',
                        ),
                      ),
              ),
          ],
        );
      },
    );
  }
}
