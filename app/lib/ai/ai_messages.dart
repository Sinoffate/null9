import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/ranks.dart';
import '../screens/menu_parts.dart';
import '../screens/message_tile.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../state/timeline.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'ai_frame.dart';
import 'ai_signs.dart';
import 'models.dart';

/// A line that the server itself wrote in a channel. It has no picture and no name, so that
/// it doesn't look like a person's.
class ServerLine extends StatelessWidget {
  const ServerLine({super.key, required this.message});

  final Message message;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        SizedBox(
          width: palette.picture,
          child: ExcludeSemantics(
            child: Icon(
              message.kind == MessageKind.server ? Icons.info_outline : aiIcon,
              size: 20,
              color: palette.muted,
            ),
          ),
        ),
        Expanded(
          child: Text.rich(
            TextSpan(
              text: message.isDeleted
                  ? 'This message was deleted.'
                  : StreamerScope.safeText(context, message.body),
              children: [
                TextSpan(
                  text: '  ${timeOf(context, message.createdAt)}',
                  style: const TextStyle(fontSize: 13),
                ),
              ],
            ),
            style: TextStyle(fontSize: 15, height: 1.4, color: palette.muted),
          ),
        ),
      ],
    );
  }
}

String _asker(Session session, String? id, String? name) => id == null
    ? 'someone who left'
    : id == session.account.id
    ? 'you'
    : name ?? session.nameOf(id);

/// What the AI wrote, as plain text. Nothing in it can be pressed.
class AiAnswerTile extends StatelessWidget {
  const AiAnswerTile({
    super.key,
    required this.session,
    required this.message,
    required this.answer,
    this.onDelete,
  });

  final Session session;
  final Message message;
  final AiAnswer answer;

  /// Null when this person may not.
  final VoidCallback? onDelete;

  Future<void> _showGiven(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final List<({String id, int seq})> given;
    try {
      given = await session.api.ai.given(message.id);
    } on ApiException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
      return;
    }
    if (!context.mounted) return;
    final others = given.length - 1;
    final shows = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('What the AI was given'),
        content: SizedBox(
          width: 400,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              Text(switch (others) {
                <= 0 => 'The question. Nothing else.',
                1 => 'The question, and 1 other message of this thread. Nothing else.',
                _ =>
                  'The question, and $others other messages of this thread. '
                      'Nothing else.',
              }, style: const TextStyle(fontSize: 16)),
              Text(
                'It got no names. It reads "Person 1" and "Person 2", in the order '
                'in which people wrote.',
                style: TextStyle(fontSize: 15, color: context.palette.muted),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Show them'),
          ),
        ],
      ),
    );
    if (shows ?? false) {
      session.thread?.marked = {for (final one in given) one.id};
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final small = TextStyle(fontSize: 14, color: palette.muted);
    final asker = _asker(session, answer.askedBy, answer.askedByName);
    final time = timeOf(context, message.createdAt);
    final isMine = answer.askedBy == session.account.id;
    final isTouch = defaultTargetPlatform == TargetPlatform.android;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Answer of the AI, asked by $asker, $time',
      // Tells only whoever asked that it is here.
      liveRegion: isMine,
      child: ReadableWidth(
        child: AiFrame(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ColoredBox(
                color: palette.panel,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
                  child: Row(
                    spacing: 8,
                    children: [
                      const ExcludeSemantics(child: Icon(aiIcon, size: 20)),
                      Expanded(
                        // The label says it already.
                        child: ExcludeSemantics(
                          child: Wrap(
                            spacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              const Text(
                                'AI',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text('asked by $asker, $time', style: small),
                            ],
                          ),
                        ),
                      ),
                      MenuAnchor(
                        menuChildren: menuGroups([
                          [
                            MenuRow(
                              icon: Icons.copy_outlined,
                              text: 'Copy text',
                              onPressed: () => Clipboard.setData(
                                ClipboardData(text: answer.text),
                              ),
                            ),
                            MenuRow(
                              icon: Icons.info_outline,
                              text: 'What the AI was given',
                              onPressed: () => unawaited(_showGiven(context)),
                            ),
                          ],
                          [
                            if (onDelete case final delete?)
                              MenuRow(
                                icon: Icons.delete_outline,
                                text: 'Delete',
                                onPressed: delete,
                                isHarmful: true,
                              ),
                          ],
                        ]),
                        builder: (context, menu, _) => IconButton(
                          tooltip: 'Answer options',
                          color: palette.muted,
                          style: isTouch ? null : flatIconButton,
                          icon: const Icon(Icons.more_horiz),
                          onPressed: () =>
                              menu.isOpen ? menu.close() : menu.open(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    // Never through the formatting of messages.
                    Text(
                      StreamerScope.safeText(context, answer.text),
                      style: const TextStyle(fontSize: 16, height: 1.5),
                    ),
                    if (answer.changed case final changed?)
                      Text(
                        '${changed.name} changed '
                        '${changed.messageId == answer.questionId ? 'their question' : 'a message that the AI was given'} '
                        'at ${timeOf(context, changed.at)}. This answers the older '
                        'words.',
                        style: const TextStyle(fontSize: 14),
                      ),
                    if (answer.isCutOff)
                      Text(
                        'The answer was longer. Its end is missing.',
                        style: small,
                      ),
                    Text(
                      'A program wrote this. It can be wrong.',
                      style: small,
                    ),
                    if (onDelete case final delete? when answer.changed != null)
                      OutlinedButton.icon(
                        onPressed: delete,
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: const Text('Delete the answer'),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What became of a question that has no answer yet, or will get none.
class AiQuestionState extends StatefulWidget {
  const AiQuestionState({
    super.key,
    required this.session,
    required this.question,
    required this.mayStop,
  });

  final Session session;
  final Message question;

  /// Whether this person may take the question of someone else out of the line.
  final bool mayStop;

  @override
  State<AiQuestionState> createState() => _AiQuestionStateState();
}

class _AiQuestionStateState extends State<AiQuestionState> {
  bool _isBusy = false;
  late final _line = widget.session.aiLine;
  late final _channelId = widget.question.channelId;

  @override
  void initState() {
    super.initState();
    _line.show(_channelId);
  }

  @override
  void dispose() {
    _line.hide(_channelId);
    super.dispose();
  }

  Future<void> _askAgain() async {
    final session = widget.session;
    final channel = session.channelOf(_channelId);
    if (!await knowsWhereItGoes(context, session, channel) || !mounted) return;
    await _do(session.api.ai.askAgain);
  }

  Future<void> _do(Future<void> Function(String id) action) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isBusy = true);
    try {
      await action(widget.question.id);
    } on ApiException catch (error) {
      if (!mounted) return;
      final problem = aiProblem(context, error);
      messenger.showSnackBar(
        SnackBar(content: Text('${problem.title}. ${problem.text}')),
      );
    }
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _line,
    builder: (context, _) {
      final palette = context.palette;
      final session = widget.session;
      final question = widget.question;
      final isMine = question.authorId == session.account.id;
      final state = question.aiState;
      final waiting = _line.find(_channelId, question.id);
      final title = switch (state) {
        AiState.waiting => switch (waiting) {
          null => 'Waiting for the AI',
          AiWaiting(isAnswering: true) => 'The AI is answering…',
          AiWaiting(ahead: 0) => 'This question is next',
          AiWaiting(ahead: 1) => '1 question is before this one',
          AiWaiting(:final ahead) => '$ahead questions are before this one',
        },
        AiState.stopped => 'The question was stopped',
        AiState.dropped => "This won't be answered",
        AiState.noAnswer => 'No answer came',
        AiState.nothingSaid => 'The AI had nothing to say',
        AiState.lost => 'The question got lost',
        AiState.answered || null => null,
      };
      if (title == null) return const SizedBox.shrink();
      final asked =
          'Asked by ${_asker(session, question.authorId, question.authorName)}, '
          '${timeOf(context, question.createdAt)}';
      final about = switch (state) {
        AiState.dropped =>
          'Something it needed is gone, or the AI was turned off here. $asked',
        AiState.lost => 'The server was restarted. $asked',
        _ => asked,
      };
      final isWaiting = state == AiState.waiting;
      final canAgain =
          isMine &&
          !isWaiting &&
          asksAi(question.body) &&
          session.aiIn(session.channelOf(_channelId)) != null;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: AiFrame(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                const ExcludeSemantics(child: Icon(aiIcon, size: 20)),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Semantics(
                        // The countdown would talk without end.
                        liveRegion:
                            isMine &&
                            (!isWaiting || (waiting?.isAnswering ?? false)),
                        child: Text(
                          title,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      Text(
                        about,
                        style: TextStyle(fontSize: 14, color: palette.muted),
                      ),
                      if (isWaiting && (isMine || widget.mayStop))
                        OutlinedButton(
                          onPressed: _isBusy
                              ? null
                              : () => _do(session.api.ai.stop),
                          child: const Text('Stop asking'),
                        ),
                      if (canAgain)
                        OutlinedButton(
                          onPressed: _isBusy ? null : _askAgain,
                          child: const Text('Ask again'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Why the server took no question, in words for the person who asked.
({String title, String text}) aiProblem(
  BuildContext context,
  ApiException error,
) => switch (error.code) {
  'ai_waiting' => (
    title: 'Your last question is still waiting',
    text: 'You can ask the next one once it is answered.',
  ),
  'ai_busy' => (
    title: 'Too many people are asking right now',
    text: 'Try again in a few minutes.',
  ),
  'ai_too_many' => (
    title: 'You have asked 20 questions in the last hour',
    text: switch (error.waitSeconds) {
      final seconds? =>
        'You can ask again at '
            '${timeOf(context, DateTime.now().add(Duration(seconds: seconds + 59)))}.',
      null => 'Try again later.',
    },
  ),
  _ => (title: 'The AI was not asked', text: error.message),
};

/// Says above the field why the question in it was not sent.
class AiRefusal extends StatelessWidget {
  const AiRefusal(this.error, {super.key});

  final ApiException error;

  @override
  Widget build(BuildContext context) {
    final (:title, :text) = aiProblem(context, error);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: context.palette.panel,
          borderRadius: context.palette.corners,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            const ExcludeSemantics(child: Icon(Icons.schedule, size: 20)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    '$text Your question is still in the field.',
                    style: TextStyle(
                      fontSize: 14,
                      color: context.palette.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Above the field while the messages that an answer was given are marked.
class AiMarkedNote extends StatelessWidget {
  const AiMarkedNote(this.timeline, {super.key});

  final Timeline timeline;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Expanded(
        child: Text(
          'The marked messages were given to the AI.',
          style: TextStyle(fontSize: 14),
        ),
      ),
      TextButton(
        onPressed: () => timeline.marked = const {},
        child: const Text('Done'),
      ),
    ],
  );
}
