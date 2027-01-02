import 'package:material_ui/material_ui.dart';

import '../big_screen/pick.dart';
import '../call/call_service.dart';
import '../call/encryption_status.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'call_bar.dart' show attemptCall;
import 'encryption_sign.dart';
import 'parts.dart';

/// A large message about the call: what happened, and what to do.
class CallMessage extends StatelessWidget {
  const CallMessage({
    super.key,
    required this.title,
    required this.text,
    this.isError = true,
    this.icon,
    this.action,
    this.onClose,
  });

  final String title;
  final String text;

  /// For something that is neither an error nor still going on.
  final IconData? icon;

  /// Whether something went wrong. Otherwise the app is still busy.
  final bool isError;
  final Widget? action;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final icon = this.icon != null
        ? Icon(this.icon, size: 28, color: palette.warning)
        : isError
        ? Icon(Icons.warning_amber_rounded, size: 28, color: palette.danger)
        : CheckingRing(colour: palette.text, size: 28);
    final heading = Text(
      title,
      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
    );
    final body = Text(text, style: const TextStyle(fontSize: 16, height: 1.5));
    final close = onClose == null ? null : CloseButtonOf(onPressed: onClose);
    Widget words(Widget child) =>
        Semantics(container: true, liveRegion: true, child: child);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: palette.code,
        border: Border.all(
          color: this.icon != null
              ? palette.warning
              : isError
              ? palette.danger
              : palette.muted,
        ),
        borderRadius: palette.corners,
      ),
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth < 600 || LargeForm.of(context)
            // The text gets the whole width, or this would fill much of a phone.
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  words(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 8,
                      children: [
                        Row(
                          spacing: 12,
                          children: [
                            icon,
                            Expanded(child: heading),
                            ?close,
                          ],
                        ),
                        body,
                      ],
                    ),
                  ),
                  if (action case final action?)
                    Align(alignment: Alignment.centerRight, child: action),
                ],
              )
            : Row(
                spacing: 16,
                children: [
                  Expanded(
                    child: words(
                      Row(
                        spacing: 16,
                        children: [
                          icon,
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 6,
                              children: [heading, body],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  ?action,
                  ?close,
                ],
              ),
      ),
    );
  }
}

/// Says why the last call ended or could not be joined.
class CallEnded extends StatelessWidget {
  const CallEnded({super.key, required this.session, required this.onGoBack});

  final Session session;

  /// Joins the call again that the person left for this one, and shows it.
  final VoidCallback onGoBack;

  @override
  Widget build(BuildContext context) {
    final notice = session.callNotice;
    if (notice == null) return const SizedBox.shrink();
    final failed = session.failedCall;
    final isNarrow = MediaQuery.sizeOf(context).width < phoneWidth;
    final buttons = [
      if (session.callToRetry != null)
        FilledButton(
          onPressed: session.retryCall,
          child: Text(failed!.wasIn ? 'Join again' : 'Try again'),
        ),
      if (session.channelBefore case final before?)
        OutlinedButton(
          onPressed: onGoBack,
          child: Text('Go back to ${before.name}'),
        ),
    ];
    final action = buttons.isEmpty
        ? null
        : Wrap(spacing: 8, runSpacing: 8, children: buttons);
    if (session.homeCall case final home?) {
      final isAway = home == HomeCall.away;
      final server = session.servers
          .where((one) => one.id == failed?.serverId)
          .firstOrNull;
      final channel = session.callToRetry;
      return CallMessage(
        icon: Icons.home_outlined,
        title: isAway || server == null
            ? 'This server is only reachable at home'
            : 'You can reach ${server.name} again',
        text: isAway || channel == null
            ? 'You left its network, so your call could not come along.'
            : 'You were in ${channel.name}.',
        action: action,
        onClose: session.dismissCallNotice,
      );
    }
    return switch (failed) {
      FailedCall(trouble: CallTrouble.encryption, wasIn: false) => CallMessage(
        title: 'You did not join the call',
        text:
            'Null9 could not set up encryption with the others, so nothing was '
            'sent and nothing was played. Try again. If it keeps happening, tell '
            'the person who runs this server.',
        action: action,
        onClose: session.dismissCallNotice,
      ),
      FailedCall(:final trouble?) => CallMessage(
        title: 'Null9 took you out of the call',
        text: switch (trouble) {
          CallTrouble.encryption =>
            'Encryption stopped working. Your microphone and screen share are '
                'off, and nobody can hear or see you. Join again to start with '
                'new keys.',
          CallTrouble.brokenRule =>
            'The server broke a rule that keeps calls private. Nobody can hear '
                'or see you. Tell the person who runs it before you join again.',
        },
        action: action,
        onClose: session.dismissCallNotice,
      ),
      _ => Note(
        isError: failed != null,
        text: notice,
        isBelow: isNarrow,
        action: Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: [
            ...buttons,
            if (session.isArrival) _Unmute(session: session),
            Careful(
              child: OutlinedButton(
                onPressed: session.dismissCallNotice,
                child: const Text('OK'),
              ),
            ),
          ],
        ),
      ),
    };
  }
}

/// For someone who arrived in a call muted. Goes away with the message once they unmute.
class _Unmute extends StatelessWidget {
  const _Unmute({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: session.calls.state,
    builder: (context, state, _) =>
        state.phase != CallPhase.inCall ||
            !state.isMuted ||
            state.isDeafened ||
            !state.maySpeak ||
            (session.callChannel?.isMutedHere ?? false)
        ? const SizedBox.shrink()
        : FilledButton.icon(
            onPressed: () => attemptCall(context, () async {
              await session.calls.setMuted(false);
              session.dismissCallNotice();
            }),
            icon: const Icon(Icons.mic_none, size: 18),
            label: const Text('Unmute'),
          ),
  );
}

/// Says whose sound or shared screen stays closed. Each goes away when it passes the check.
class BlockedNotes extends StatefulWidget {
  const BlockedNotes({super.key, required this.session});

  final Session session;

  @override
  State<BlockedNotes> createState() => _BlockedNotesState();
}

class _BlockedNotesState extends State<BlockedNotes> {
  /// What the person closed the message about, until it works again.
  final _closed = <String>{};

  static String _all(List<String> names) => switch (names) {
    [final one] => one,
    [final one, final two] => '$one and $two',
    [final one, final two, ...final more] =>
      '$one, $two and ${more.length} more',
    _ => '',
  };

  static (String, String) _words(List<Blocked> some) {
    final (id: _, :name, :isMine, :isShare) = some.first;
    const goesOn = 'so Null9 keeps it off. It goes on trying.';
    if (isMine) {
      return isShare
          ? (
              "The others can't see your screen",
              'Your screen did not pass the encryption check, $goesOn If this '
                  'lasts, stop sharing and share it again.',
            )
          : (
              "The others can't hear you",
              'Your sound did not pass the encryption check, $goesOn If this '
                  'lasts, join again.',
            );
    }
    final names = _all([for (final one in some) one.name]);
    final isOne = some.length == 1;
    final whose = isOne ? "$name's" : 'Their';
    final whom = isOne ? name : 'them';
    return isShare
        ? (
            isOne
                ? "You can't see $name's screen"
                : "You can't see the screens of $names",
            '$whose ${isOne ? 'screen' : 'screens'} did not pass the encryption '
                'check, $goesOn The others are not affected. If this lasts, ask '
                '$whom to share again.',
          )
        : (
            "You can't hear $names",
            '$whose sound did not pass the encryption check, $goesOn The others '
                'are not affected. If this lasts, ask $whom to leave and join '
                'again.',
          );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<CallState>(
    valueListenable: widget.session.callState,
    builder: (context, state, _) {
      final blocked = EncryptionStatus.of(state).blocked;
      _closed.retainAll([for (final one in blocked) one.id]);
      final open = blocked.where((one) => !_closed.contains(one.id));
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final isMine in [true, false])
            for (final isShare in [false, true])
              if ([
                    for (final one in open)
                      if (one.isMine == isMine && one.isShare == isShare) one,
                  ]
                  case final some when some.isNotEmpty)
                if (_words(some) case (final title, final text))
                  Padding(
                    padding: context.palette.notice,
                    child: CallMessage(
                      title: title,
                      text: text,
                      action: isMine && !isShare
                          ? OutlinedButton(
                              onPressed: widget.session.rejoinCall,
                              child: const Text('Join again'),
                            )
                          : null,
                      onClose: () => setState(
                        () => _closed.addAll([for (final one in some) one.id]),
                      ),
                    ),
                  ),
        ],
      );
    },
  );
}
