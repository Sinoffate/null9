import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../call/watching.dart';
import '../pointing/dot_over.dart';
import '../pointing/pointing_notice.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../stream_reactions/floating_reactions.dart';
import '../stream_windows/stream_picture.dart';
import '../stream_windows/stream_stage.dart' show OverPicture;
import '../theme/palette.dart';
import 'encryption_sign.dart';
import 'join_call.dart';
import 'only_sound.dart';
import 'parts.dart';
import 'trust_words.dart';
import 'share_volume.dart';
import 'watch_parts.dart';
import 'watched_share_source.dart';
import 'watched_tiles.dart';

const _open = 'viewers.open';

/// Whether the list of viewers stands beside the picture.
bool areViewersShown(Settings settings) => settings.choice<bool>(_open) ?? true;

String screenOf(WatchedShare share) => "${share.name}'s screen";

/// What is wrong with a share, or why there is no picture. Null while there is one.
typedef WatchNote = ({
  String title,
  String text,
  bool mayTryAgain,
  bool mayJoin,
});

WatchNote? noteOf(WatchedShare share, {required bool isInCall}) {
  final name = share.name;
  WatchNote note(
    String title,
    String text, {
    bool mayTryAgain = false,
    bool mayJoin = false,
  }) => (
    title: title,
    text: text,
    mayTryAgain: mayTryAgain,
    mayJoin: mayJoin && !isInCall,
  );
  if (share.phase == WatchPhase.ended) {
    return switch (share.end) {
      WatchEnd.over => note('$name stopped sharing', ''),
      WatchEnd.full => note(
        'This share is full',
        isInCall
            ? 'No more people can watch it right now.'
            : 'No more people outside the call can watch it right now. You can '
                  'try again later or join voice.',
        mayTryAgain: true,
        mayJoin: true,
      ),
      WatchEnd.takenOut => note(
        '$name took you out of this share',
        "You can't watch it again until $name starts a new one."
            '${isInCall ? '' : ' You can still join voice.'}',
      ),
      WatchEnd.removed || WatchEnd.notInCall => note(
        "You can't watch this any more",
        'You no longer have access to this channel, or a moderator took you '
            'out.',
      ),
      WatchEnd.tooMany => note(
        'You watch too many screens',
        'Stop watching another one first.',
        mayTryAgain: true,
      ),
      WatchEnd.notPrivate => note(
        'This share could not be checked',
        "What arrived was not from $name's device, so Null9 did not open it.",
        mayTryAgain: true,
      ),
      WatchEnd.notAvailable || WatchEnd.stopped || null => note(
        'This share is not available',
        '$name may have stopped sharing, or their app did not let this device '
            'in. You can try again${isInCall ? '' : ' or join voice'}.',
        mayTryAgain: true,
        mayJoin: true,
      ),
    };
  }
  if (share.isPausedBySharer) {
    return note(
      'Paused',
      '$name shows nothing right now. The picture comes back by itself.',
    );
  }
  if (share.isPaused) {
    return note(
      'Paused, so that the rest stays clear',
      'Your connection is too slow for all of it. The picture comes back by '
          'itself.',
    );
  }
  return null;
}

/// The words for how far a share is with its encryption.
String watchStatus(WatchedShare share) => switch (share.phase) {
  WatchPhase.reconnecting => 'Reconnecting',
  _ when share.isOnlySound && !share.isComplete => onlySoundStatus(share),
  _ when share.isResting => 'Paused',
  _ when share.isComplete => 'Encrypted',
  _ when share.hasSound => 'Opening the picture',
  _ => 'Checking encryption',
};

/// One share, large, with everyone who can see it. Others that this person watches stand
/// small beside it.
class WatchingView extends StatelessWidget {
  const WatchingView({
    super.key,
    required this.session,
    required this.settings,
    required this.share,
    required this.onSelected,
    required this.onShowAll,
    this.onBack,
  });

  final Session session;
  final Settings settings;

  /// The one on screen.
  final WatchedShare share;

  /// Called to look at another one.
  final void Function(WatchedShare share) onSelected;

  /// Shows all of them, each as large as the others.
  final VoidCallback onShowAll;

  /// Leads back to the channels on a phone.
  final VoidCallback? onBack;

  Channel? get _channel => session.loadedChannel(share.channelId);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final all = session.calls.watching.state.value.watched;
    final isEnded = share.phase == WatchPhase.ended;
    final isOnlySound = share.isOnlySound;
    final isPhone = onBack != null;
    final source = WatchedShareSource(session, share);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final isShown = areViewersShown(settings);
          final hasRoomBeside = box.maxWidth >= 640;
          final viewers = _Viewers(session: session, share: share);
          final place = _channel == null ? '' : 'in ${_channel!.name}';
          final heading = Container(
            constraints: BoxConstraints(minHeight: palette.headerHeight),
            padding: EdgeInsets.fromLTRB(isPhone ? 8 : palette.inset, 2, 12, 2),
            child: Row(
              children: [
                if (onBack case final onBack?)
                  IconButton(
                    tooltip: 'Back',
                    onPressed: onBack,
                    icon: const Icon(Icons.arrow_back),
                  ),
                Expanded(
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Wrap(
                        spacing: 14,
                        crossAxisAlignment: WrapCrossAlignment.end,
                        children: [
                          Semantics(
                            header: true,
                            child: Text(
                              screenOf(share),
                              style: palette.heading(palette.titleSize),
                            ),
                          ),
                          Text(
                            share.turn == PointingTurn.on
                                ? 'Only you may point'
                                : place,
                            style: TextStyle(
                              fontSize: 15,
                              color: palette.muted,
                            ),
                          ),
                        ],
                      ),
                      Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (all.length > 1)
                            ShowAllButton(
                              onPressed: onShowAll,
                              isSmall: isPhone || box.maxWidth < 900,
                            ),
                          if (!isEnded && !isPhone)
                            TextButton.icon(
                              onPressed: () => settings.setChoice(
                                _open,
                                isShown ? false : null,
                              ),
                              icon: const Icon(
                                Icons.visibility_outlined,
                                size: 18,
                              ),
                              label: Text(
                                viewersInWords(share.viewers.length),
                                semanticsLabel:
                                    '${viewersInWords(share.viewers.length)}, '
                                    '${isShown ? 'hide' : 'show'} the list',
                              ),
                            ),
                          // The line has all that is left to do.
                          if (!isEnded && !isPhone && !isOnlySound)
                            StreamButtons(source: source),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
          final line = Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: OnlySoundLine(session: session, share: share),
          );
          final picture = isOnlySound
              ? Align(
                  alignment: Alignment.topCenter,
                  child: SingleChildScrollView(child: line),
                )
              : Padding(
                  padding: isPhone
                      ? EdgeInsets.zero
                      : const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: WithPointing(
                    watching: session.calls.watching,
                    share: share,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: palette.code,
                        border: isPhone
                            ? null
                            : Border.all(color: palette.line),
                        borderRadius: isPhone ? null : palette.corners,
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          StreamPicture(
                            source: source,
                            hasHeading: false,
                            child: WatchedPicture(
                              session: session,
                              share: share,
                            ),
                          ),
                          // The heading of a phone has no room for them.
                          if (isPhone && share.hasPicture)
                            Align(
                              alignment: Alignment.topRight,
                              child: OverPicture(
                                child: StreamButtons(source: source),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
          final others = [
            for (final other in all)
              if (other.id != share.id) other,
          ];
          // Large text leaves no room for the picture, so all of it scrolls.
          if (isPhone && !isEnded && hasLargeText(context)) {
            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  heading,
                  if (isOnlySound)
                    line
                  else
                    AspectRatio(aspectRatio: 16 / 9, child: picture),
                  if (others.isNotEmpty)
                    SmallTiles(
                      session: session,
                      shares: others,
                      onLarge: onSelected,
                      direction: Axis.horizontal,
                    ),
                  _Viewers(session: session, share: share, scrolls: false),
                ],
              ),
            );
          }
          final hasViewersBelow =
              !isEnded && (isPhone || isShown) && !hasRoomBeside;
          final main = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              heading,
              // The viewers get the room of the picture.
              if (isOnlySound && others.isEmpty && hasViewersBelow)
                line
              else
                Expanded(
                  flex: 3,
                  child: WithSmallTiles(
                    session: session,
                    shares: others,
                    onLarge: onSelected,
                    child: picture,
                  ),
                ),
              if (hasViewersBelow) Expanded(flex: 2, child: viewers),
            ],
          );
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: main),
              if (!isEnded && isShown && hasRoomBeside)
                Container(
                  width: 320,
                  decoration: BoxDecoration(
                    border: Border(left: BorderSide(color: palette.line)),
                  ),
                  child: viewers,
                ),
            ],
          );
        },
      ),
    );
  }
}

class _Viewers extends StatelessWidget {
  const _Viewers({
    required this.session,
    required this.share,
    this.scrolls = true,
  });

  final Session session;
  final WatchedShare share;

  /// False inside something that scrolls.
  final bool scrolls;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(20),
    shrinkWrap: !scrolls,
    physics: scrolls ? null : const NeverScrollableScrollPhysics(),
    children: [
      Semantics(
        header: true,
        child: Text(
          'Viewers, ${share.viewers.length}',
          style: context.palette.heading(18),
        ),
      ),
      const SizedBox(height: 10),
      ViewerRows(checks: session.codeChecks, viewers: share.viewers),
      const SizedBox(height: 14),
      Text(
        'Everyone who can open this picture is in this list. Your app checks '
        'that, not the server.',
        style: TextStyle(
          fontSize: 14,
          height: 1.5,
          color: context.palette.muted,
        ),
      ),
    ],
  );
}

/// The picture of a share, or what stands in its place, with the buttons for it.
class WatchedPicture extends StatelessWidget {
  const WatchedPicture({super.key, required this.session, required this.share});

  final Session session;
  final WatchedShare share;

  @override
  Widget build(BuildContext context) {
    final watching = session.calls.watching;
    final isInCall = session.callChannel?.id == share.channelId;
    if (noteOf(share, isInCall: isInCall) case final note?) {
      final channel = session.loadedChannel(share.channelId);
      final isEnded = share.phase == WatchPhase.ended;
      return PictureMessage(
        icon: Icon(Icons.monitor, size: 36, color: context.palette.warning),
        title: note.title,
        text: note.text,
        buttons: [
          if (isEnded)
            OutlinedButton(
              onPressed: () => watching.close(share),
              child: const Text('Close'),
            ),
          if (note.mayJoin && channel != null)
            OutlinedButton(
              onPressed: () => joinCall(context, session, channel),
              child: const Text('Join voice'),
            ),
          if (note.mayTryAgain)
            FilledButton(
              onPressed: () => watching.tryAgain(share),
              child: const Text('Try again'),
            ),
        ],
      );
    }
    if (share.phase == WatchPhase.asking) {
      final sharer = share.sharer;
      return PictureMessage(
        icon: Icon(
          Icons.warning_amber_rounded,
          size: 36,
          color: context.palette.danger,
        ),
        title: 'Is this ${share.name}?',
        text: [
          if (sharer != null)
            trustWarning(
              session.codeChecks,
              personOf(sharer),
              name: share.name,
            ).join(),
          'Nothing is shown until you decide.',
        ].join(' '),
        buttons: [
          OutlinedButton(
            onPressed: () => watching.watchAnyway(share),
            child: const Text('Watch anyway'),
          ),
          FilledButton(
            onPressed: () => watching.close(share),
            child: const Text("Don't watch"),
          ),
        ],
      );
    }
    if (share.isOnlySound) {
      return PictureMessage(
        icon: Icon(
          Icons.hide_image_outlined,
          size: 36,
          color: context.palette.text,
        ),
        title: onlySoundStatus(share),
        text: 'You closed the picture.',
        buttons: [
          FilledButton(
            onPressed: () => watching.openPicture(share),
            child: const Text('Show the picture'),
          ),
        ],
      );
    }
    final isBack = share.phase == WatchPhase.reconnecting;
    if (!share.hasPicture && !isBack && share.hasSound) {
      return PictureMessage(
        icon: CheckingRing(colour: context.palette.text, size: 36),
        title: 'Opening the picture',
        text: 'The sound goes on meanwhile.',
        buttons: [
          if (session.triesLater)
            OutlinedButton(
              onPressed: () => watching.closePicture(share),
              child: const Text('Only the sound'),
            ),
        ],
      );
    }
    if (!share.hasPicture && !isBack) {
      return PictureMessage(
        icon: CheckingRing(colour: context.palette.text, size: 36),
        title: 'Checking encryption',
        text:
            "The picture shows as soon as ${share.name}'s app has let you in. "
            'It usually takes a moment.',
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        ReactionsOver(
          session: session,
          channelId: share.channelId,
          // What the app says about the picture stands alone.
          streamId: isBack ? null : share.streamId,
          child: Semantics(
            label: screenOf(share),
            image: true,
            child: TakesPointing(
              child: WatchedDot(watching: watching, share: share),
            ),
          ),
        ),
        if (isBack)
          ColoredBox(
            color: const Color(0xAA000000),
            child: PictureMessage(
              icon: const CheckingRing(colour: Color(0xFFFFFFFF), size: 36),
              title: 'Reconnecting',
              text: '',
              colour: const Color(0xFFFFFFFF),
            ),
          ),
      ],
    );
  }
}

/// Stands in place of a picture.
class PictureMessage extends StatelessWidget {
  const PictureMessage({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    this.buttons = const [],
    this.colour,
  });

  final Widget icon;
  final String title;
  final String text;

  /// The one to press is the last.
  final List<Widget> buttons;
  final Color? colour;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            icon,
            Semantics(
              container: true,
              liveRegion: true,
              child: Column(
                spacing: 8,
                children: [
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: colour,
                    ),
                  ),
                  if (text.isNotEmpty)
                    Text(
                      text,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.5,
                        color: colour ?? context.palette.muted,
                      ),
                    ),
                ],
              ),
            ),
            if (buttons.isNotEmpty)
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: buttons,
              ),
          ],
        ),
      ),
    ),
  );
}

/// Says what this person watches, whatever else is on screen. Below it stand the buttons of
/// their call, if they are in one.
class WatchPanel extends StatelessWidget {
  const WatchPanel({super.key, required this.session, required this.onOpen});

  final Session session;

  /// Shows the picture.
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final watching = session.calls.watching;
    return ValueListenableBuilder(
      valueListenable: watching.state,
      builder: (context, state, _) {
        final now = [
          for (final one in state.watched)
            if (one.phase != WatchPhase.ended) one,
        ];
        if (now.isEmpty) return const SizedBox.shrink();
        final palette = context.palette;
        final first = now.first;
        final isListening = now.every((one) => one.isOnlySound);
        final title = [
          isListening ? 'Listening to' : 'Watching',
          now.length == 1 ? screenOf(first) : '${now.length} screens',
        ].join(' ');
        final stopTitle = isListening ? 'Stop listening' : 'Stop watching';
        void showPicture() {
          watching.openPicture(first);
          onOpen();
        }

        final volume = isListening && now.length == 1
            ? IconButtonTheme(
                data: IconButtonThemeData(
                  style: IconButton.styleFrom(
                    foregroundColor: palette.listText,
                  ),
                ),
                child: ShareVolumeButton(session: session, share: first),
              )
            : null;
        void stop() => now.forEach(watching.close);
        final call = session.callChannel;
        final place = session.loadedChannel(first.channelId);
        final opener = InkWell(
          onTap: onOpen,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: Theme.of(context).platform == TargetPlatform.android
                  ? 48
                  : 0,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              heightFactor: 1,
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: palette.listText,
                ),
              ),
            ),
          ),
        );
        if (call != null) {
          final isElsewhere = now.any((one) => one.channelId != call.id);
          return Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
            decoration: BoxDecoration(
              border: Border.all(color: palette.listMuted),
              borderRadius: palette.corners,
            ),
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      opener,
                      Text(
                        [
                          if (isElsewhere && now.length == 1 && place != null)
                            'In ${place.name}.',
                          if (isElsewhere) 'You hear ${call.name}.',
                          if (!isElsewhere || first.isResting)
                            now.map(watchStatus).toSet().join(', '),
                        ].join(' '),
                        style: TextStyle(
                          fontSize: 14,
                          color: palette.listMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                if (volume != null) ...[
                  volume,
                  IconButton(
                    tooltip: 'Show the picture',
                    color: palette.listText,
                    onPressed: showPicture,
                    icon: const Icon(Icons.image_outlined),
                  ),
                ],
                IconButton(
                  tooltip: stopTitle,
                  color: palette.listText,
                  onPressed: stop,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          );
        }
        // It says "Encrypted" only when that holds for all of them.
        final shown = now.firstWhere(
          (one) => !one.isComplete,
          orElse: () => first,
        );
        final isWaiting =
            shown.phase == WatchPhase.checking ||
            shown.phase == WatchPhase.asking;
        final status = watchStatus(shown);
        return Semantics(
          container: true,
          explicitChildNodes: true,
          label: 'What you watch',
          child: Material(
            color: palette.bar,
            // With large text, it would push the rest off a phone.
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.4,
              ),
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 10,
                    children: [
                      opener,
                      Row(
                        spacing: 6,
                        children: [
                          if (shown.isComplete)
                            Icon(
                              Icons.lock_outline,
                              size: 16,
                              color: palette.listText,
                            )
                          else
                            CheckingRing(colour: palette.listText, size: 16),
                          Flexible(
                            child: Text(
                              status,
                              style: TextStyle(
                                fontSize: 14,
                                color: palette.listText,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        now.any((one) => one.hasSound)
                            ? 'You are not in voice. You hear only what is '
                                  'shared, and nobody hears you.'
                            : 'You are not in voice. You hear nobody, and '
                                  'nobody hears you.',
                        style: TextStyle(
                          fontSize: 14,
                          color: palette.listMuted,
                        ),
                      ),
                      if (volume != null)
                        Row(
                          spacing: 8,
                          children: [
                            volume,
                            Expanded(
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: palette.listText,
                                  side: BorderSide(color: palette.listMuted),
                                  minimumSize: const Size(48, 48),
                                ),
                                onPressed: showPicture,
                                child: const Text(
                                  'Show the picture',
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
                          ],
                        ),
                      Row(
                        spacing: 8,
                        children: [
                          if (place != null && session.canJoin(place))
                            Expanded(
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: palette.selection,
                                  foregroundColor: palette.listText,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  minimumSize: const Size(48, 48),
                                ),
                                onPressed: () =>
                                    joinCall(context, session, place),
                                child: const Text(
                                  'Join voice',
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
                          Expanded(
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: palette.leave,
                                foregroundColor: palette.onLeave,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                minimumSize: const Size(48, 48),
                              ),
                              onPressed: stop,
                              child: Text(
                                isWaiting && now.length == 1
                                    ? 'Cancel'
                                    : stopTitle,
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
