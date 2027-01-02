import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart' show Muted;
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import '../tournaments/tournament_parts.dart' show Choices;
import 'prediction.dart';

/// Has the person ask for a prediction, and [ask] send it. That answers with what went wrong,
/// if anything did. True once it is asked.
Future<bool> askForPrediction(
  BuildContext context, {
  required bool isInCall,
  required String? streamId,
  required Future<String?> Function(NewPrediction asked) ask,
}) async =>
    await showCallWindow<bool>(
      context,
      AskWindow(isInCall: isInCall, streamId: streamId, ask: ask),
      // A click beside it must not throw the question away.
      closesBeside: false,
      keepsCall: true,
    ) ??
    false;

class AskWindow extends StatefulWidget {
  const AskWindow({
    super.key,
    required this.isInCall,
    required this.streamId,
    required this.ask,
  }) : assert(isInCall || streamId != null, 'Nobody could guess');

  /// Whether this device is in the call of the channel. Without that, the prediction is only
  /// for the stream.
  final bool isInCall;

  /// The stream of this device in that channel.
  final String? streamId;
  final Future<String?> Function(NewPrediction asked) ask;

  @override
  State<AskWindow> createState() => _AskWindowState();
}

/// One answer as someone types it.
class _AnswerField {
  final text = TextEditingController();
  final focus = FocusNode();

  void dispose() {
    text.dispose();
    focus.dispose();
  }
}

class _AskWindowState extends State<AskWindow> {
  static const _times = {
    60: 'In 1 minute',
    120: 'In 2 minutes',
    null: 'When I say so',
  };

  final _question = TextEditingController();
  final _answers = [_AnswerField(), _AnswerField()];
  int? _seconds = 60;
  bool _isForStream = true;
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

  List<String> get _written => [
    for (final answer in _answers)
      if (answer.text.text.trim() case final text when text.isNotEmpty) text,
  ];

  bool get _hasTwins {
    final written = _written;
    return {for (final one in written) one.toLowerCase()}.length <
        written.length;
  }

  bool get _isReady =>
      _question.text.trim().isNotEmpty && _written.length >= 2 && !_hasTwins;

  void _changed([VoidCallback? change]) => setState(() {
    change?.call();
    _problem = null;
  });

  void _add() {
    final added = _AnswerField();
    _changed(() => _answers.add(added));
    added.focus.requestFocus();
  }

  void _remove(_AnswerField answer) {
    _changed(() => _answers.remove(answer));
    // Its field still uses it until the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => answer.dispose());
  }

  /// Goes to the answer after this one, and makes one if there is none.
  void _next(int at) {
    if (at + 1 < _answers.length) {
      _answers[at + 1].focus.requestFocus();
    } else if (_answers.length < NewPrediction.mostAnswers) {
      _add();
    }
  }

  Future<void> _send() async {
    _changed(() => _isSending = true);
    final problem = await widget.ask(
      NewPrediction(
        question: _question.text.trim(),
        answers: _written,
        seconds: _seconds,
        streamId: !widget.isInCall || _isForStream ? widget.streamId : null,
      ),
    );
    if (!mounted) return;
    if (problem == null) return _leave();
    setState(() {
      _isSending = false;
      _problem = problem;
    });
  }

  /// Closes this window, and nothing else if the person closed it in the same moment.
  void _leave() {
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    if (route.isCurrent) return Navigator.pop(context, true);
    Navigator.of(context).removeRoute(route, true);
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
        inputFormatters: noLongerThan(NewPrediction.longestAnswer),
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
  Widget build(BuildContext context) => CallWindow(
    title: 'Ask for a prediction',
    width: 490,
    actions: [
      OutlinedButton(
        onPressed: _isSending ? null : () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _isReady && !_isSending ? () => unawaited(_send()) : null,
        child: const Text('Ask'),
      ),
    ],
    children: [
      LabelledField(
        label: 'Question',
        controller: _question,
        autofocus: true,
        isEnabled: !_isSending,
        longest: NewPrediction.longestQuestion,
        onChanged: (_) => _changed(),
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          const Text(
            'Answers, 2 to ${NewPrediction.mostAnswers}',
            style: TextStyle(fontSize: 15),
          ),
          for (var at = 0; at < _answers.length; at++) _answer(at),
          if (_answers.length < NewPrediction.mostAnswers)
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
      if (_hasTwins) const Problem('Two answers are the same.'),
      Choices<int?>(
        label: 'It closes',
        all: _times,
        chosen: _seconds,
        onChosen: (seconds) {
          if (!_isSending) _changed(() => _seconds = seconds);
        },
      ),
      if (widget.isInCall && widget.streamId != null)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Also for my stream'),
          subtitle: Text(
            'Everyone who watches can guess',
            style: TextStyle(color: context.palette.muted),
          ),
          value: _isForStream,
          onChanged: _isSending
              ? null
              : (isForStream) => _changed(() => _isForStream = isForStream),
        ),
      const Muted(
        "You say what happened, so you can't guess yourself. If it is about a "
        'person, ask them first. Whoever runs the server can read the question '
        'and the guesses.',
        size: 15,
      ),
      if (_problem case final problem?) Problem(problem),
    ],
  );
}
