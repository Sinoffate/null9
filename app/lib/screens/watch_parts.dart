import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../call/watching.dart';
import '../guests/guest_mark.dart';
import '../state/code_checks.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'call_places.dart';
import 'parts.dart';
import 'trust_sign.dart';

/// A device outside the call as the signs about devices take it.
CallPerson personOf(ShareDevice device) => CallPerson(
  id: device.identity,
  name: device.name,
  isMe: device.isMe,
  isMuted: true,
  isEncrypted: true,
  deviceKey: device.deviceKey,
);

String viewersInWords(int count) => count == 1 ? '1 viewer' : '$count viewers';

/// What stands beside someone who shares a screen or a terminal: a way to watch it, or that
/// this person does already. Nothing if they share nothing that can be watched.
class WatchButton extends StatelessWidget {
  const WatchButton({
    super.key,
    required this.session,
    required this.channelId,
    required this.userId,
    this.place = SignPlace.window,
  });

  final Session session;
  final String channelId;
  final String userId;
  final SignPlace place;

  @override
  Widget build(BuildContext context) {
    final screen = _ScreenButton(
      session: session,
      channelId: channelId,
      userId: userId,
      place: place,
    );
    final hasTerminal =
        session.callers(channelId)[userId]?.terminals.isNotEmpty ?? false;
    if (!hasTerminal || !session.triesLater) return screen;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        screen,
        _TerminalButton(
          session: session,
          channelId: channelId,
          userId: userId,
          place: place,
        ),
      ],
    );
  }
}

class _TerminalButton extends StatelessWidget {
  const _TerminalButton({
    required this.session,
    required this.channelId,
    required this.userId,
    required this.place,
  });

  final Session session;
  final String channelId;
  final String userId;
  final SignPlace place;

  @override
  Widget build(BuildContext context) {
    final terminals = session.calls.watching.terminals;
    return ListenableBuilder(
      listenable: terminals,
      builder: (context, _) {
        final palette = context.palette;
        final isList = place == SignPlace.list;
        final colour = isList ? palette.listAccent : palette.warning;
        final name = session.nameIn(channelId, userId);
        final isMine = userId == session.account.id;
        final isWatched = terminals.find(channelId, userId) != null;
        if (isMine || !isWatched && !terminals.canWatch(channelId, userId)) {
          return Tooltip(
            message: isMine
                ? 'You show a terminal'
                : '$name shows a terminal to the call',
            child: Icon(
              Icons.terminal,
              size: 18,
              color: isList ? palette.listMuted : palette.muted,
            ),
          );
        }
        final isTouch = Theme.of(context).platform == TargetPlatform.android;
        final words = "${isWatched ? 'Watching' : 'Watch'} $name's terminal";
        void open() => CallPlaces.of(context).watchTerminal(channelId, userId);
        if (isList) {
          // Beside the name there is little room, and there can be a screen too.
          final size = isTouch ? 48.0 : 28.0;
          return IconButton(
            tooltip: words,
            color: colour,
            iconSize: 18,
            padding: EdgeInsets.zero,
            constraints: BoxConstraints.tightFor(width: size, height: size),
            style: const ButtonStyle(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: open,
            icon: const Icon(Icons.terminal),
          );
        }
        return OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: colour,
            side: BorderSide(
              color: isWatched ? const Color(0x00000000) : colour,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            minimumSize: Size(48, isTouch ? 48 : 28),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: open,
          icon: const Icon(Icons.terminal, size: 15),
          label: Text(
            isWatched ? 'Watching' : 'Watch',
            semanticsLabel: words,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
          ),
        );
      },
    );
  }
}

class _ScreenButton extends StatelessWidget {
  const _ScreenButton({
    required this.session,
    required this.channelId,
    required this.userId,
    this.place = SignPlace.window,
  });

  final Session session;
  final String channelId;
  final String userId;
  final SignPlace place;

  @override
  Widget build(BuildContext context) {
    final watching = session.calls.watching;
    return ValueListenableBuilder(
      valueListenable: watching.state,
      builder: (context, state, _) {
        final caller = session.callers(channelId)[userId];
        final channel = session.loadedChannel(channelId);
        if (caller == null ||
            channel == null ||
            !caller.isSharing &&
                caller.watchGroups.isEmpty &&
                !watching.canWatch(channelId, userId)) {
          return const SizedBox.shrink();
        }
        final palette = context.palette;
        final colour = place == SignPlace.list
            ? palette.listAccent
            : palette.warning;
        Widget words(IconData icon, String text) => Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 5,
          children: [
            Icon(icon, size: 15, color: colour),
            Text(text, style: TextStyle(fontSize: 13, color: colour)),
          ],
        );
        if (userId == session.account.id) {
          return words(Icons.monitor, 'Sharing');
        }
        final isWatched = state.watched.any(
          (one) =>
              one.channelId == channelId &&
              one.userId == userId &&
              one.phase != WatchPhase.ended,
        );
        final name = session.nameOf(userId);
        void open() => CallPlaces.of(context).watch(channelId, userId);
        if (isWatched) {
          return Semantics(
            button: true,
            label: "Watching $name's screen",
            onTap: open,
            excludeSemantics: true,
            child: InkWell(
              borderRadius: palette.corners,
              onTap: open,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: words(Icons.visibility_outlined, 'Watching'),
              ),
            ),
          );
        }
        if (!session.mayWatchIn(channel) ||
            !watching.canWatch(channelId, userId)) {
          return words(Icons.monitor, 'Sharing');
        }
        final isTouch = Theme.of(context).platform == TargetPlatform.android;
        return OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: colour,
            side: BorderSide(color: colour),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            minimumSize: Size(48, isTouch ? 48 : 28),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          onPressed: open,
          icon: const Icon(Icons.monitor, size: 15),
          label: Text(
            'Watch',
            semanticsLabel: "Watch $name's screen",
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
          ),
        );
      },
    );
  }
}

/// Everyone who can see a share, those with a warning first. [action] makes the button on
/// the row of a device.
class ViewerRows extends StatelessWidget {
  const ViewerRows({
    super.key,
    required this.checks,
    required this.viewers,
    this.action,
    this.about,
  });

  final CodeChecks checks;
  final List<ShareDevice> viewers;
  final Widget? Function(ShareDevice device, String name)? action;

  /// What else there is to say about a device.
  final String? Function(ShareDevice device)? about;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: checks,
    builder: (context, _) {
      final sorted = [
        ...viewers.where((one) => one.trust.isWarning),
        ...viewers.where((one) => !one.trust.isWarning),
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final device in sorted)
            _Viewer(
              key: ValueKey((device.identity, device.deviceKey)),
              checks: checks,
              device: device,
              name: _nameOf(device),
              button: action?.call(device, _nameOf(device)),
              more: about?.call(device),
            ),
        ],
      );
    },
  );

  /// Tells apart people with one name, and devices of one person.
  String _nameOf(ShareDevice device) {
    if (device.isMe) return 'You';
    String plain(ShareDevice one) => one.name.trim().toLowerCase();
    final isShared = viewers.any(
      (other) => other.userId != device.userId && plain(other) == plain(device),
    );
    final name = isShared
        ? '${device.name} (${checks.noteOf(device.userId)})'
        : device.name;
    final same = [
      for (final other in viewers)
        if (other.userId == device.userId) other,
    ];
    return same.length < 2 ? name : '$name, device ${same.indexOf(device) + 1}';
  }
}

class _Viewer extends StatelessWidget {
  const _Viewer({
    super.key,
    required this.checks,
    required this.device,
    required this.name,
    required this.button,
    required this.more,
  });

  final CodeChecks checks;
  final ShareDevice device;
  final String name;
  final Widget? button;
  final String? more;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final person = personOf(device);
    final trust = checks.trustOf(person);
    final where = device.isInCall ? 'In voice' : 'Only watching';
    final about = Row(
      spacing: 12,
      children: [
        Avatar(id: device.userId, name: device.name),
        Expanded(
          child: MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (checks.guestSignOf(device.userId) case final guest?)
                  GuestMark(guest),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    if (!device.isMe && standsOut(trust))
                      TrustIcon(trust, place: SignPlace.window, size: 16),
                    Expanded(
                      child: Text(
                        device.isMe
                            ? where
                            : [
                                '$where. ${trustWords(checks, person)}',
                                ?more,
                              ].join('. '),
                        style: TextStyle(
                          fontSize: 14,
                          color: device.isMe
                              ? palette.muted
                              : trust.isWarning
                              ? trustColour(palette, trust, SignPlace.window)
                              : palette.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: hasLargeText(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [about, ?button],
            )
          : Row(
              spacing: 12,
              children: [
                Expanded(child: about),
                ?button,
              ],
            ),
    );
  }
}
