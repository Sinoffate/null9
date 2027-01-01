import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/parts.dart' show Muted;
import '../screens/call_places.dart';
import '../screens/menu_parts.dart';
import '../screens/parts.dart' show dayInWords;
import '../screens/typing_sign.dart';
import '../state/session.dart';
import '../state/timeline.dart';
import '../theme/palette.dart';
import 'channel_form.dart';
import 'form_draft.dart';
import 'form_window.dart';

const _icon = Icons.description_outlined;

/// The forms of [channel] that the person began, by their ids.
Map<String, FormDraft> _draftsOf(
  BuildContext context,
  Session session,
  Channel channel,
) => {
  for (final form in channel.forms)
    form.id: ?CallPlaces.of(context).settings
        .formDraft(session.signedInId, form.id),
};

/// "You began it at 14:12", or on which day.
String _beganText(BuildContext context, FormDraft draft) =>
    DateUtils.isSameDay(draft.began, DateTime.now())
    ? 'You began it at ${TimeOfDay.fromDateTime(draft.began).format(context)}'
    : 'You began it on ${dayInWords(draft.began)}';

/// Stands above the message box of a channel with a form. Who is typing is in the same line, and
/// how long slow mode still lasts.
class FormLine extends StatelessWidget {
  const FormLine({
    super.key,
    required this.session,
    required this.channel,
    required this.timeline,
    required this.slowLine,
    required this.onSent,
  });

  final Session session;
  final Channel channel;
  final Timeline timeline;

  /// Takes no room without a wait.
  final Widget slowLine;
  final VoidCallback onSent;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: CallPlaces.of(context).settings,
    builder: (context, _) {
      final drafts = _draftsOf(context, session, channel);
      return LayoutBuilder(
        builder: (context, box) {
          final isNarrow =
              box.maxWidth < MediaQuery.textScalerOf(context).scale(460);
          final typing = TypingSign(
            session: session,
            timeline: timeline,
            whenNobody: channel.forms.length == 1 && drafts.isNotEmpty
                ? _beganText(context, drafts.values.single)
                : '',
          );
          final row = Row(
            spacing: 12,
            children: [
              // With large text on a phone, it needs more than one line.
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth - 12),
                child: _FormButton(
                  session: session,
                  channel: channel,
                  drafts: drafts,
                  onSent: onSent,
                ),
              ),
              Expanded(
                child: isNarrow
                    ? typing
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          slowLine,
                          ListenableBuilder(
                            listenable: timeline.wait,
                            builder: (_, _) => timeline.wait.isOn
                                ? const SizedBox.shrink()
                                : typing,
                          ),
                        ],
                      ),
              ),
            ],
          );
          // On a phone, the words need the whole width.
          return isNarrow
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [slowLine, row],
                )
              : row;
        },
      );
    },
  );
}

/// Stands where the message box was, in a channel that takes nothing else.
class FormNeeded extends StatelessWidget {
  const FormNeeded({
    super.key,
    required this.session,
    required this.channel,
    required this.onSent,
  });

  final Session session;
  final Channel channel;
  final VoidCallback onSent;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: CallPlaces.of(context).settings,
    builder: (context, _) {
      final palette = context.palette;
      final button = _FormButton(
        session: session,
        channel: channel,
        drafts: _draftsOf(context, session, channel),
        onSent: onSent,
        isMain: true,
      );
      final words = Row(
        spacing: 12,
        children: [
          Icon(_icon, color: palette.muted),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'New messages here need the form',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
                Muted('Answers go into the thread of a message.'),
              ],
            ),
          ),
        ],
      );
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: palette.line),
          borderRadius: palette.corners,
        ),
        child: LayoutBuilder(
          builder: (context, box) =>
              box.maxWidth < MediaQuery.textScalerOf(context).scale(460)
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [words, button],
                )
              : Row(
                  spacing: 12,
                  children: [
                    Expanded(child: words),
                    button,
                  ],
                ),
        ),
      );
    },
  );
}

/// Opens the form, or a menu if there are several.
class _FormButton extends StatelessWidget {
  const _FormButton({
    required this.session,
    required this.channel,
    required this.drafts,
    required this.onSent,
    this.isMain = false,
  });

  final Session session;
  final Channel channel;
  final Map<String, FormDraft> drafts;
  final VoidCallback onSent;
  final bool isMain;

  Future<void> _open(BuildContext context, FormTitle form) async {
    if (await fillInForm(context, session, channel, form)) onSent();
  }

  Widget _button(String text, VoidCallback onPressed, {IconData? after}) {
    final label = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 6,
      children: [
        Flexible(child: Text(text)),
        if (after != null) Icon(after, size: 18),
      ],
    );
    return isMain
        ? FilledButton(onPressed: onPressed, child: label)
        : OutlinedButton.icon(
            onPressed: onPressed,
            icon: const Icon(_icon),
            label: label,
          );
  }

  @override
  Widget build(BuildContext context) {
    if (channel.forms case [final only]) {
      return _button(
        drafts.isEmpty ? 'Fill in the form' : 'Go on with the form',
        () => unawaited(_open(context, only)),
      );
    }
    return MenuAnchor(
      menuChildren: [
        for (final form in channel.forms)
          MenuRow(
            icon: _icon,
            text: drafts.containsKey(form.id)
                ? 'Go on with ${form.name}'
                : form.name,
            onPressed: () => unawaited(_open(context, form)),
          ),
      ],
      builder: (_, menu, _) => _button(
        'Fill in a form',
        () => menu.isOpen ? menu.close() : menu.open(),
        after: menu.isOpen ? Icons.expand_more : Icons.expand_less,
      ),
    );
  }
}
