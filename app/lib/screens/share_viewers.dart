import 'package:material_ui/material_ui.dart';

import '../big_screen/pick.dart';
import '../call/call_service.dart';
import '../call/watching.dart';
import '../pointing/own_pointing.dart';
import '../state/session.dart';
import '../stream_details/sending_rate.dart';
import '../stream_details/stream_details_button.dart';
import '../stream_reactions/own_reactions.dart';
import '../theme/palette.dart';
import '../ui/share_dialog.dart' show encodingInWords;
import '../pause_card/card_controls.dart';
import 'call_places.dart';
import 'own_preview.dart';
import 'stream_microphone.dart';
import 'trust_sign.dart';
import 'trust_words.dart';
import 'watch_parts.dart';
import 'who_is_here.dart';

/// Shows everyone who watches what this person shares, with a way to take them out.
Future<void> showOwnViewers(BuildContext context) =>
    showCallWindow(context, const _OwnViewers());

/// Stands in the call panel while this person shares.
class OwnSharePanel extends StatelessWidget {
  const OwnSharePanel({super.key, required this.session, required this.onStop});

  final Session session;
  final VoidCallback? onStop;

  CallShare? get _ownShare => session.calls.state.value.shares
      .where((share) => share.isMine)
      .firstOrNull;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: session.calls.watching.state,
    builder: (context, state, _) {
      final own = state.own;
      if (own == null) return const SizedBox.shrink();
      final palette = context.palette;
      ButtonStyle style(Color? back) => FilledButton.styleFrom(
        backgroundColor: back,
        foregroundColor: palette.listText,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        minimumSize: const Size(48, 44),
      );
      final CallState(
        :isStreaming,
        :isSharingSound,
        :shareEncoder,
        :shareFormat,
      ) = session.calls.state.value;
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: palette.listAccent),
          borderRadius: palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Row(
              spacing: 8,
              children: [
                Icon(
                  isStreaming ? Icons.cast : Icons.monitor,
                  size: 18,
                  color: palette.listAccent,
                ),
                Expanded(
                  child: Text(
                    '${isStreaming ? 'You stream from OBS' : 'You share your screen'}'
                    '${isSharingSound
                        ? isStreaming
                              ? ' with sound'
                              : ' and sound'
                        : ''}',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: palette.listAccent,
                    ),
                  ),
                ),
                if (_ownShare case final share?)
                  StreamDetailsButton(
                    sharer: null,
                    colour: palette.listText,
                    // "Stop" and the buttons of the call are below.
                    isAbove: true,
                    measure: () => session.calls.detailsOf(share),
                    viewers: StreamViewers(
                      session: session,
                      viewersNow: () =>
                          session.calls.watching.state.value.own?.viewers ??
                          const [],
                    ),
                  ),
              ],
            ),
            OwnPointing(
              watching: session.calls.watching,
              hasPreview: hasOwnPreview(session),
              child: OwnPreview(session: session),
            ),
            OwnReactions(session: session),
            if (shareEncoder != null)
              Text(
                encodingInWords(shareEncoder, shareFormat),
                style: TextStyle(fontSize: 14, color: palette.listMuted),
              ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_ownShare case final share?)
                  SendingRate(
                    key: ValueKey(share.id),
                    measure: () => session.calls.detailsOf(share),
                    gap: 8,
                  ),
                StreamMicrophone(session: session),
              ],
            ),
            CardControls(
              session: session,
              settings: CallPlaces.of(context).settings,
            ),
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: FilledButton.icon(
                    style: style(palette.selection),
                    onPressed: () => showOwnViewers(context),
                    icon: const Icon(Icons.visibility_outlined, size: 18),
                    label: Text(viewersInWords(own.viewers.length)),
                  ),
                ),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: palette.listText,
                      side: BorderSide(color: palette.listMuted),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: const Size(48, 44),
                    ),
                    onPressed: onStop,
                    icon: const Icon(Icons.stop_outlined, size: 18),
                    label: const Text('Stop', semanticsLabel: 'Stop sharing'),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
}

/// Nobody can point on the screen of a phone.
bool _canLetPoint(BuildContext context) =>
    Theme.of(context).platform != TargetPlatform.android;

class _OwnViewers extends StatelessWidget {
  const _OwnViewers();

  @override
  Widget build(BuildContext context) {
    final session = CallPlaces.of(context).session;
    return ValueListenableBuilder(
      valueListenable: session.calls.watching.state,
      builder: (context, state, _) {
        final own = state.own;
        if (own == null) {
          return const CallWindow(
            title: 'Your share is over',
            close: 'Close',
            children: [Text('You are not sharing anything now.')],
          );
        }
        final palette = context.palette;
        return CallWindow(
          title: 'Who watches your screen',
          width: 600,
          children: [
            OwnViewerRows(session: session),
            if (own.viewers.isNotEmpty && _canLetPoint(context))
              const Text(
                "One of them can point at something with a dot. They can't "
                'press, move or open anything.',
                style: TextStyle(fontSize: 15, height: 1.5),
              ),
            Text(
              'Everyone who can open this picture is in this list. Your app '
              'checks that, not the server. Any of them can record it.',
              style: TextStyle(fontSize: 14, height: 1.5, color: palette.muted),
            ),
          ],
        );
      },
    );
  }
}

/// Who watches what this person shares, each with a way to take them out.
class OwnViewerRows extends StatelessWidget {
  const OwnViewerRows({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: session.calls.watching.state,
    builder: (context, state, _) {
      final own = state.own;
      if (own == null || own.viewers.isEmpty) {
        return const Text(
          'Nobody watches yet. Your screen is sent only while someone does.',
          style: TextStyle(fontSize: 16),
        );
      }
      return ViewerRows(
        checks: session.codeChecks,
        viewers: own.viewers,
        about: (device) => !_canLetPoint(context)
            ? null
            : own.pointer?.identity == device.identity
            ? 'May point on your screen'
            : own.canPoint.contains(device.identity)
            ? null
            : 'Needs a newer Null9 to point',
        action: (device, name) => own.takingOut.contains(device.userId)
            ? Text('Taking out', style: TextStyle(color: context.palette.muted))
            : Wrap(
                // So that nobody presses the wrong one.
                spacing: 32,
                runSpacing: 8,
                children: [
                  if (_canLetPoint(context))
                    LetPointButton(
                      watching: session.calls.watching,
                      own: own,
                      viewer: device,
                      name: name,
                    ),
                  OutlinedButton(
                    onPressed: () => showCallWindow(
                      context,
                      TakeOutWindow(
                        device: device,
                        onTakeOut: session.calls.watching.takeOut,
                      ),
                    ),
                    child: Text(
                      'Take out',
                      semanticsLabel: 'Take $name out of this share',
                    ),
                  ),
                ],
              ),
      );
    },
  );
}

/// The question before someone is taken out, because it can't be undone during the share.
class TakeOutWindow extends StatelessWidget {
  const TakeOutWindow({
    super.key,
    required this.device,
    required this.onTakeOut,
    this.from = 'this share',
    this.sees = 'your screen',
  });

  final ShareDevice device;
  final ValueChanged<String> onTakeOut;

  /// What is shared, as in "Take Mako out of this share?".
  final String from;
  final String sees;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final name = device.name;
    return CallWindow(
      title: 'Take $name out of $from?',
      width: 420,
      before: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: palette.leave,
          foregroundColor: palette.onLeave,
        ),
        onPressed: () {
          onTakeOut(device.userId);
          Navigator.pop(context);
        },
        child: const Text('Take out'),
      ),
      actions: [
        // So that Enter takes nobody out.
        OutlinedButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
      children: [
        Text(
          "$name stops seeing your screen on every device, and can't watch "
          'again until you start a new share. $name is told that you did this.'
          '${device.isInCall ? ' $name stays in voice.' : ''}',
          style: const TextStyle(fontSize: 16, height: 1.5),
        ),
      ],
    );
  }
}

/// Asks about a device with a warning that wants to watch. It stays out until this person
/// lets it in.
class ViewerQuestion extends StatelessWidget {
  /// About the screen that this person shares.
  ViewerQuestion({super.key, required this.session})
    : _changes = session.calls.watching.state,
      _questions = (() =>
          session.calls.watching.state.value.own?.questions ?? const []),
      _answer = session.calls.watching.answer,
      _what = 'your screen';

  /// About their terminal.
  ViewerQuestion.terminal({super.key, required this.session})
    : _changes = session.calls.watching.terminals,
      _questions = (() => session.calls.watching.terminals.ownQuestions),
      _answer = session.calls.watching.terminals.answer,
      _what = 'your terminal';

  final Session session;
  final Listenable _changes;
  final List<ShareDevice> Function() _questions;
  final void Function(ShareDevice device, {required bool mayWatch}) _answer;
  final String _what;

  @override
  Widget build(BuildContext context) {
    final checks = session.codeChecks;
    return ListenableBuilder(
      listenable: Listenable.merge([_changes, checks]),
      builder: (context, _) {
        final all = _questions();
        if (all.isEmpty) return const SizedBox.shrink();
        final palette = context.palette;
        final device = all.first;
        final person = personOf(device);
        final trust = checks.trustOf(person);
        final more = all.length - 1;
        final name = device.name;
        return Container(
          margin: context.palette.notice,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: palette.panel,
            border: Border.all(color: palette.danger),
            borderRadius: palette.corners,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              Semantics(
                container: true,
                liveRegion: true,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    TrustIcon(trust, place: SignPlace.window, size: 24),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 4,
                        children: [
                          Text(
                            'Let $name watch $_what?',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            '${trustWarning(checks, person, name: name).join()} '
                            'They see nothing until you let them in.',
                            style: const TextStyle(fontSize: 15, height: 1.4),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Careful(
                    child: FilledButton(
                      onPressed: () => _answer(device, mayWatch: false),
                      child: const Text('Keep out'),
                    ),
                  ),
                  OutlinedButton(
                    onPressed: () => _answer(device, mayWatch: true),
                    child: const Text('Let them watch'),
                  ),
                  OutlinedButton(
                    onPressed: () => lookAt(context, person),
                    child: const Text('Look closer'),
                  ),
                  if (more > 0) Text('and $more more'),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
