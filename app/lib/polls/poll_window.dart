import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/timeouts.dart' show minutesText;
import '../random_id.dart';
import '../screens/mentions.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../state/timeline.dart';
import '../theme/palette.dart';
import 'poll_draft.dart';
import 'poll_times.dart';

/// Has the person make a poll in [timeline]. Answers whether they sent one.
Future<bool> makePoll(
  BuildContext context,
  Session session,
  Timeline timeline,
) async {
  final isPhone = MediaQuery.sizeOf(context).width < phoneWidth;
  final isSent = await showDialog<bool>(
    context: context,
    builder: (_) {
      final window = _PollWindow(session: session, timeline: timeline);
      return isPhone
          ? Dialog.fullscreen(child: SafeArea(child: window))
          : Dialog(child: SizedBox(width: 500, child: window));
    },
  );
  return isSent ?? false;
}

const _hour = 60;
const _day = 24 * _hour;
const _lengths = [_hour, 4 * _hour, _day, 3 * _day, 7 * _day, 14 * _day];
const _mostAnswers = 10;

class _PollWindow extends StatefulWidget {
  const _PollWindow({required this.session, required this.timeline});

  final Session session;
  final Timeline timeline;

  @override
  State<_PollWindow> createState() => _PollWindowState();
}

/// One answer as someone types it.
class _AnswerField {
  _AnswerField(String text) : text = TextEditingController(text: text);

  final TextEditingController text;
  final focus = FocusNode();

  void dispose() {
    text.dispose();
    focus.dispose();
  }
}

class _PollWindowState extends State<_PollWindow> {
  late final PollDraft _draft = widget.timeline.draftPoll;
  late final _question = TextEditingController(text: _draft.question);
  late final _answers = [
    for (final answer in _draft.answers) _AnswerField(answer),
  ];
  bool _isSending = false;
  String? _problem;

  @override
  void dispose() {
    _question.dispose();
    for (final answer in _answers) {
      answer.dispose();
    }
    super.dispose();
  }

  /// Writes everything down, so that it is still there when the window opens again.
  void _changed() => setState(() {
    _problem = null;
    _draft
      ..question = _question.text
      ..answers = [for (final answer in _answers) answer.text.text]
      // It is another poll than the one that may have reached the server.
      ..nonce = randomId();
  });

  void _add() {
    final added = _AnswerField('');
    _answers.add(added);
    _changed();
    added.focus.requestFocus();
  }

  void _remove(_AnswerField answer) {
    _answers.remove(answer);
    _changed();
    // Its field still uses it until the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => answer.dispose());
  }

  /// Goes to the answer after this one, and makes one if there is none.
  void _next(int at) {
    if (at + 1 < _answers.length) {
      _answers[at + 1].focus.requestFocus();
    } else if (_answers.length < _mostAnswers) {
      _add();
    }
  }

  Future<void> _send() async {
    setState(() {
      _isSending = true;
      _problem = null;
    });
    final question = writeMentions(
      _draft.question.trim(),
      widget.session.members,
    );
    try {
      await widget.timeline.sendPoll(question);
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _problem = error.message;
      });
    }
  }

  void _throwAway() {
    widget.timeline.draftPoll = PollDraft();
    Navigator.pop(context);
  }

  Widget _answer(int at) {
    final answer = _answers[at];
    return Semantics(
      key: ObjectKey(answer),
      label: 'Answer ${at + 1}',
      child: TextField(
        controller: answer.text,
        focusNode: answer.focus,
        enabled: !_isSending,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.next,
        // Otherwise the field would also move the focus on by itself.
        onEditingComplete: () {},
        onSubmitted: (_) => _next(at),
        onChanged: (_) => _changed(),
        decoration: InputDecoration(
          suffixIcon: _answers.length > 2
              ? IconButton(
                  tooltip: 'Remove answer ${at + 1}',
                  iconSize: 18,
                  icon: const Icon(Icons.close),
                  onPressed: _isSending ? null : () => _remove(answer),
                )
              : null,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final muted = context.palette.muted;
    const label = TextStyle(fontSize: 15);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 16, 8),
          child: Row(
            children: [
              Expanded(child: Text('Make a poll', style: windowTitle(context))),
              IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ExcludeSemantics(
                  child: Text('Your question', style: label),
                ),
                const SizedBox(height: 6),
                Semantics(
                  label: 'Your question',
                  child: TextField(
                    controller: _question,
                    autofocus: true,
                    enabled: !_isSending,
                    textCapitalization: TextCapitalization.sentences,
                    textInputAction: TextInputAction.next,
                    onEditingComplete: () {},
                    onSubmitted: (_) => _answers.first.focus.requestFocus(),
                    onChanged: (_) => _changed(),
                  ),
                ),
                const SizedBox(height: 14),
                const Text('Answers, 2 to $_mostAnswers', style: label),
                const SizedBox(height: 6),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    for (var at = 0; at < _answers.length; at++) _answer(at),
                    if (_answers.length < _mostAnswers)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: OutlinedButton.icon(
                          onPressed: _isSending ? null : _add,
                          icon: const Icon(Icons.add),
                          label: const Text('Add an answer'),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('People can choose several'),
                  value: _draft.several,
                  onChanged: _isSending
                      ? null
                      : (several) {
                          _draft.several = several;
                          _changed();
                        },
                ),
                const SizedBox(height: 4),
                const ExcludeSemantics(child: Text('Ends', style: label)),
                const SizedBox(height: 6),
                Semantics(
                  label: 'Ends',
                  child: DropdownButtonFormField<int>(
                    initialValue: _draft.minutes,
                    isExpanded: true,
                    items: [
                      for (final minutes in _lengths)
                        DropdownMenuItem(
                          value: minutes,
                          child: Text(
                            'After ${minutesText(minutes)}, '
                            '${endingText(context, minutes)}',
                          ),
                        ),
                    ],
                    onChanged: _isSending
                        ? null
                        : (minutes) {
                            _draft.minutes = minutes ?? _draft.minutes;
                            _changed();
                          },
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Everyone who can read this channel sees who chose what. A '
                  "poll can't be changed once it is sent.",
                  style: TextStyle(fontSize: 15, height: 1.4, color: muted),
                ),
                if (_draft.hasTwins)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Problem('Two answers are the same.'),
                  ),
                if (_problem case final problem?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Problem(problem),
                  ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 20),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: _isSending ? null : _throwAway,
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: _isSending || !_draft.isReady
                    ? null
                    : () => unawaited(_send()),
                child: const Text('Send the poll'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
