import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../screens/message_tile.dart' show timeOf;
import '../state/session.dart';
import '../theme/palette.dart';
import 'ai_frame.dart';
import 'models.dart';

/// "Today, 14:02", "Monday, 14:02" and so on, in the words of the system.
String _dayAndTime(BuildContext context, DateTime at) {
  final time = timeOf(context, at);
  return DateUtils.isSameDay(at, DateTime.now())
      ? time
      : '${MaterialLocalizations.of(context).formatFullDate(at)}, $time';
}

/// Says beside the name of a channel that the AI is allowed there.
class AiSign extends StatelessWidget {
  const AiSign({super.key, required this.ai, required this.channel});

  final ServerAi ai;
  final Channel channel;

  @override
  Widget build(BuildContext context) => Semantics(
    hint: 'Says what that means',
    child: OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        // The command line turns the colours of its header around.
        foregroundColor: DefaultTextStyle.of(context).style.color,
      ),
      onPressed: () => unawaited(showAiSign(context, ai, channel)),
      icon: const Icon(aiIcon, size: 18),
      label: const Text('AI allowed here'),
    ),
  );
}

/// The same above the field of a thread. Someone can open a thread without seeing its channel.
class AiThreadSign extends StatelessWidget {
  const AiThreadSign({super.key, required this.ai, required this.channel});

  final ServerAi ai;
  final Channel channel;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: TextButton.icon(
      style: TextButton.styleFrom(
        foregroundColor: context.palette.text,
        padding: const EdgeInsets.symmetric(horizontal: 4),
      ),
      onPressed: () => unawaited(showAiSign(context, ai, channel)),
      icon: const Icon(aiIcon, size: 18),
      label: const Text(
        'The AI can read this thread',
        style: TextStyle(decoration: TextDecoration.underline),
      ),
    ),
  );
}

/// What the host calls the model, marked as their words.
class _HostsWords extends StatelessWidget {
  const _HostsWords(this.words);

  final String words;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.main,
        borderRadius: palette.corners,
        border: Border.all(color: palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'The host calls the model',
            style: TextStyle(fontSize: 14, color: palette.muted),
          ),
          Text('“$words”', style: const TextStyle(fontSize: 16)),
        ],
      ),
    );
  }
}

class _Words extends StatelessWidget {
  const _Words(this.text, {this.isMuted = false});

  final String text;
  final bool isMuted;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: isMuted ? 15 : 16,
      height: 1.4,
      color: isMuted ? context.palette.muted : null,
    ),
  );
}

Future<void> showAiSign(
  BuildContext context,
  ServerAi ai,
  Channel channel,
) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    scrollable: true,
    title: const Text('AI allowed here'),
    content: SizedBox(
      width: 400,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          const _Words(
            'If someone writes @ai, their question and the thread it is in go '
            'to a model that the host of this server runs. The host decides '
            "where that is. Null9 can't check it.",
          ),
          const _Words(
            "The rest of the channel isn't sent, and never a call or a private "
            'message. Names are left out.',
            isMuted: true,
          ),
          _HostsWords(ai.words),
          if (channel.ai case final allowed?)
            _Words(
              allowed.allowedByName == null
                  ? 'It counts from ${_dayAndTime(context, allowed.since)} on.'
                  : 'Allowed by ${allowed.allowedByName}. It counts from '
                        '${_dayAndTime(context, allowed.since)} on.',
              isMuted: true,
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  ),
);

/// Says where a question goes, before someone's first one. Answers whether they ask.
Future<bool> askAiFirst(
  BuildContext context,
  ServerAi ai,
  Channel channel,
) async {
  Widget point(IconData icon, String title, [String? about]) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 10,
    children: [
      Icon(icon, size: 20, color: context.palette.muted),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Words(title),
            if (about != null) _Words(about, isMuted: true),
          ],
        ),
      ),
    ],
  );
  final asks = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Ask the AI?'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 14,
          children: [
            const _Words(
              'Your question, and the thread it is in, go to a model that the host '
              "of this server runs. The host decides where that is. Null9 can't "
              'check it.',
            ),
            _HostsWords(ai.words),
            point(
              Icons.visibility_outlined,
              'Everyone in ${channel.name} sees your question and the answer',
            ),
            point(
              Icons.people_outline,
              'Names are left out',
              'But a name that you write in the question goes along',
            ),
            point(
              Icons.warning_amber_rounded,
              'The answer can be wrong',
              'Think twice before you run a command from it',
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Back to my question'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.pop(context, true),
          icon: const Icon(Icons.send_outlined, size: 18),
          label: const Text('Ask'),
        ),
      ],
    ),
  );
  return asks ?? false;
}

/// Whether a question can go out in [channel]. Before someone's first one, and after the host
/// changed the model, it says where the question goes and asks them.
Future<bool> knowsWhereItGoes(
  BuildContext context,
  Session session,
  Channel? channel,
) async {
  final ai = session.aiIn(channel);
  final serverId = session.server?.id;
  if (ai == null || serverId == null) return true;
  if (!session.aiNotices.isNeeded(serverId, ai)) return true;
  if (!await askAiFirst(context, ai, channel!)) return false;
  session.aiNotices.read(serverId, ai);
  return true;
}
