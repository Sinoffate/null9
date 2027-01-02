import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../files/file_list.dart';
import '../message_body/message_body.dart';
import '../screens/message_tile.dart' show emojiOfMessage;
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'channel_form.dart';

/// The filled in form of [message], as a list of names and answers.
class FormView extends StatelessWidget {
  const FormView({
    super.key,
    required this.session,
    required this.message,
    required this.form,
  });

  final Session session;
  final Message message;

  /// The one in [message].
  final FilledForm form;

  /// What someone typed, with mentions and formatted text like in any message.
  Widget _written(FormAnswer answer) => MessageBody(
    text: answer.text,
    mentionName: session.nameOf,
    emoji: emojiOfMessage(session, message),
    hasMoments: session.triesLater,
    hasSpoilers: session.triesLater,
  );

  Widget _value(BuildContext context, FormAnswer answer) {
    if (answer.kind?.isWritten ?? false) return _written(answer);
    if (answer.kind != FieldKind.file) {
      return Text(
        StreamerScope.safeText(context, answer.text),
        style: const TextStyle(fontSize: 16),
      );
    }
    final files = [
      for (final file in message.files)
        if (file.id == answer.value) file,
    ];
    return files.isEmpty
        ? const Text('The file is gone', style: TextStyle(fontSize: 16))
        : FileList(
            api: session.api,
            files: files,
            author: session.nameOf(message.authorId),
          );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 13, color: palette.muted);
    final first = form.answers.firstOrNull;
    final title = first?.kind == FieldKind.line ? first : null;
    return Container(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.textScalerOf(context).scale(560),
      ),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Row(
            spacing: 6,
            children: [
              Icon(Icons.description_outlined, size: 16, color: palette.muted),
              Expanded(
                child: Text(
                  StreamerScope.safeText(context, form.name),
                  style: muted,
                ),
              ),
            ],
          ),
          if (title != null)
            Semantics(
              container: true,
              header: true,
              // Those who see it know it from the answer.
              label: title.name,
              child: DefaultTextStyle.merge(
                style: const TextStyle(fontWeight: FontWeight.bold),
                child: _written(title),
              ),
            ),
          for (final answer in form.answers)
            if (answer != title)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    StreamerScope.safeText(context, answer.name),
                    style: muted,
                  ),
                  _value(context, answer),
                ],
              ),
        ],
      ),
    );
  }
}
