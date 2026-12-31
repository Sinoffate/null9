import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../recording/recording_parts.dart';
import '../screens/call_bar.dart';
import '../state/app_model.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import 'guest_layer.dart';
import 'guest_mark.dart';
import 'guest_visit.dart';
import 'guest_words.dart';

/// The call of a guest, or what is left to say about it, below the servers that they have
/// themselves. So the way out of the call is always in reach.
class GuestBar extends StatelessWidget {
  const GuestBar({
    super.key,
    required this.app,
    required this.visit,
    required this.call,
    required this.settings,
    this.onOpen,
    this.isTyping = false,
  });

  final AppModel app;
  final GuestVisit visit;
  final GuestCall? call;
  final Settings settings;

  /// Shows the page about it. Null while that has something else on it.
  final VoidCallback? onOpen;

  /// Whether the keyboard of a phone leaves little room.
  final bool isTyping;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: palette.bar,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: switch (call) {
            final call? => ListenableBuilder(
              listenable: Listenable.merge([
                call.session,
                call.session.calls.state,
                call.recordings,
              ]),
              builder: (context, _) => _inCall(context, call),
            ),
            null => _still(context),
          },
        ),
      ),
    );
  }

  Widget _line(
    BuildContext context, {
    required String title,
    String? detail,
    required List<Widget> buttons,
  }) {
    final palette = context.palette;
    return LayoutBuilder(
      builder: (context, box) {
        final words = Semantics(
          container: true,
          liveRegion: true,
          child: Row(
            spacing: 10,
            children: [
              if (box.maxWidth >= 300)
                Icon(guestIcon, size: 20, color: palette.listText),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: title,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      if (detail != null)
                        TextSpan(
                          text: ' $detail',
                          style: TextStyle(color: palette.listMuted),
                        ),
                    ],
                  ),
                  style: TextStyle(fontSize: 15, color: palette.listText),
                ),
              ),
            ],
          ),
        );
        final row = Wrap(spacing: 8, runSpacing: 6, children: buttons);
        return box.maxWidth < 620
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 6,
                children: [words, row],
              )
            : Row(
                spacing: 12,
                children: [
                  Expanded(child: words),
                  row,
                ],
              );
      },
    );
  }

  Widget _inCall(BuildContext context, GuestCall call) {
    final stay = visit.stay!;
    final channel = call.session.callChannel;
    final controls = channel == null
        ? const <CallControl>[]
        : callControls(call.actions(context, settings), call.session, channel);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        if (call.recordings.isShown)
          RecordingPanel(recordings: call.recordings),
        if (visit.notice != null) PassNote(visit: visit),
        _line(
          context,
          title: 'Guest in ${stay.channelName}',
          detail: 'until ${clockText(context, stay.expiresAt)}',
          buttons: [
            for (final control in controls)
              if (isTyping)
                CallButton(control, isIconOnly: true)
              else
                SizedBox(width: 76, child: CallButton(control)),
            if (onOpen case final open?)
              OutlinedButton(onPressed: open, child: const Text('Open')),
          ],
        ),
      ],
    );
  }

  Widget _still(BuildContext context) {
    final words = wordsAfter(context, visit);
    return _line(
      context,
      title: words.title,
      detail: words.text,
      buttons: visit.step == VisitStep.waiting
          ? [
              OutlinedButton(
                onPressed: () => unawaited(visit.leave()),
                child: const Text('Leave it'),
              ),
              FilledButton(
                onPressed: () {
                  onOpen?.call();
                  unawaited(visit.goBack());
                },
                child: const Text('Go back'),
              ),
            ]
          : [
              if (!visit.isOver) ...[
                if (onOpen case final open?)
                  OutlinedButton(onPressed: open, child: const Text('Open')),
              ] else
                FilledButton(
                  onPressed: app.closeVisit,
                  child: const Text('Close'),
                ),
            ],
    );
  }
}
