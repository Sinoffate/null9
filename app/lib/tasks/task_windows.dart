import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'channel_tasks.dart';
import 'task.dart';
import 'task_fields.dart';
import 'task_words.dart';

/// Has the person make a task in [channel], from [message] if there is one. Answers with
/// the task, or null if they made none.
Future<Task?> makeTask(
  BuildContext context,
  Session session,
  Channel channel, {
  Message? message,
}) => _showWindow(
  context,
  (_) => _MakeWindow(session: session, channel: channel, message: message),
);

/// Has the person write another title for [task].
Future<void> changeTitle(BuildContext context, Session session, Task task) =>
    _showWindow<void>(
      context,
      (_) => _TitleWindow(session: session, task: task),
    );

Future<T?> _showWindow<T>(BuildContext context, WidgetBuilder build) {
  final isPhone = MediaQuery.sizeOf(context).width < phoneWidth;
  return showDialog<T>(
    context: context,
    builder: (context) => isPhone
        ? Dialog.fullscreen(child: SafeArea(child: build(context)))
        : Dialog(child: SizedBox(width: 470, child: build(context))),
  );
}

/// The words of the message that a task comes from.
class TaskSource extends StatelessWidget {
  const TaskSource({super.key, required this.session, required this.message});

  final Session session;
  final Message message;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final name = message.authorId == session.account.id
        ? 'your message'
        : 'the message of ${message.authorName}';
    final text = titleFrom(message, session.usernameOf);
    final at = message.createdAt;
    final now = DateTime.now();
    final when = DateUtils.isSameDay(at, now)
        ? timeOf(context, at)
        : dayInWords(at, withYear: at.year != now.year);
    return Container(
      padding: const EdgeInsets.only(left: 12, top: 2, bottom: 2),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: palette.line, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            'From $name, $when',
            style: TextStyle(fontSize: 14, color: palette.muted),
          ),
          Text(
            message.isDeleted
                ? 'This message was deleted.'
                : text.isEmpty
                ? message.files.firstOrNull?.name ?? ''
                : StreamerScope.safeText(context, text),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 15),
          ),
        ],
      ),
    );
  }
}

/// The frame of these windows: a title, what can be filled in, and the buttons.
class _Window extends StatelessWidget {
  const _Window({
    required this.title,
    required this.children,
    required this.buttons,
  });

  final String title;
  final List<Widget> children;
  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 16, 8),
        child: Row(
          children: [
            Expanded(child: Text(title, style: windowTitle(context))),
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
            children: children,
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 14, 24, 20),
        child: Wrap(
          alignment: WrapAlignment.end,
          spacing: 10,
          runSpacing: 8,
          children: buttons,
        ),
      ),
    ],
  );
}

class _TitleField extends StatelessWidget {
  const _TitleField({
    required this.controller,
    required this.isEnabled,
    required this.onChanged,
    required this.onDone,
  });

  final TextEditingController controller;
  final bool isEnabled;
  final VoidCallback onChanged;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'What is to be done',
    child: TextField(
      controller: controller,
      autofocus: true,
      enabled: isEnabled,
      textCapitalization: TextCapitalization.sentences,
      textInputAction: TextInputAction.done,
      inputFormatters: [
        FilteringTextInputFormatter.singleLineFormatter,
        const TaskLimit(longestTask),
      ],
      onChanged: (_) => onChanged(),
      onSubmitted: (_) => onDone(),
    ),
  );
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 6),
    child: ExcludeSemantics(
      child: Text(text, style: const TextStyle(fontSize: 15)),
    ),
  );
}

class _MakeWindow extends StatefulWidget {
  const _MakeWindow({
    required this.session,
    required this.channel,
    required this.message,
  });

  final Session session;
  final Channel channel;
  final Message? message;

  @override
  State<_MakeWindow> createState() => _MakeWindowState();
}

class _MakeWindowState extends State<_MakeWindow> {
  late final _title = TextEditingController(
    text: switch (widget.message) {
      final message? => titleFrom(message, widget.session.usernameOf),
      null => '',
    },
  );
  TaskPerson _person;
  DateTime? _due;
  bool _isBusy = false;
  String? _problem;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  bool get _isReady => !_isBusy && _title.text.trim().isNotEmpty;

  Future<void> _make() async {
    if (!_isReady) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      final made = await widget.session.tasks.make(
        widget.channel.id,
        title: _title.text.trim(),
        messageId: widget.message?.id,
        assignedTo: _person?.id,
        due: _due,
      );
      if (mounted) Navigator.pop(context, made);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = taskProblem(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = context.palette.muted;
    final seen = 'Everyone who can see ${widget.channel.name} sees the task.';
    return _Window(
      title: 'Make a task',
      buttons: [
        OutlinedButton(
          onPressed: _isBusy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _isReady ? () => unawaited(_make()) : null,
          child: const Text('Make the task'),
        ),
      ],
      children: [
        if (widget.message case final message?)
          TaskSource(session: widget.session, message: message),
        const _Label('What is to be done'),
        _TitleField(
          controller: _title,
          isEnabled: !_isBusy,
          onChanged: () => setState(() => _problem = null),
          onDone: () => unawaited(_make()),
        ),
        const _Label('Who does it'),
        PersonField(
          session: widget.session,
          channel: widget.channel,
          person: _person,
          onChosen: _isBusy
              ? null
              : (person) => setState(() => _person = person),
        ),
        const _Label('By when'),
        DayChips(
          day: _due,
          onChosen: _isBusy ? null : (day) => setState(() => _due = day),
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Icon(Icons.info_outline, size: 18, color: muted),
            Expanded(
              child: Text(
                widget.message == null
                    ? seen
                    : '$seen If the message is deleted, words taken from it go '
                          'from the task too.',
                style: TextStyle(fontSize: 15, height: 1.4, color: muted),
              ),
            ),
          ],
        ),
        if (_problem case final problem?)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Problem(problem),
          ),
      ],
    );
  }
}

class _TitleWindow extends StatefulWidget {
  const _TitleWindow({required this.session, required this.task});

  final Session session;
  final Task task;

  @override
  State<_TitleWindow> createState() => _TitleWindowState();
}

class _TitleWindowState extends State<_TitleWindow> {
  late Task _from = widget.task;
  late final _title = TextEditingController(text: widget.task.title);
  bool _isBusy = false;
  String? _problem;

  /// Set while someone else's title and the person's own stand side by side.
  TaskChanged? _other;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  String get _written => _title.text.trim();

  Future<void> _save() async {
    if (_isBusy || _written.isEmpty) return;
    if (_written == _from.title) return Navigator.pop(context);
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await widget.session.tasks.change(_from, title: _written);
      if (mounted) return Navigator.pop(context);
    } on TaskChanged catch (error) {
      if (!mounted) return;
      if (error.now.isDone) {
        _problem = 'Someone ticked this task off. Open it again first.';
      } else {
        _other = error;
        _from = error.now;
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      _problem = taskProblem(error);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Widget _version(String label, String title, {required bool isFramed}) =>
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          border: Border.all(
            color: isFramed ? context.palette.line : Colors.transparent,
          ),
          borderRadius: context.palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Text(
              label,
              style: TextStyle(fontSize: 14, color: context.palette.muted),
            ),
            Text(
              title,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    if (_other case final other?) {
      return _Window(
        title: 'This task just changed',
        buttons: [
          OutlinedButton(
            onPressed: _isBusy ? null : () => Navigator.pop(context),
            child: const Text('Keep how it is now'),
          ),
          FilledButton(
            onPressed: _isBusy ? null : () => unawaited(_save()),
            child: const Text('Use mine'),
          ),
        ],
        children: [
          Text(
            '${other.byName ?? 'Someone'} changed it while you were typing.',
            style: TextStyle(fontSize: 15, color: context.palette.muted),
          ),
          const SizedBox(height: 10),
          _version('Now', titleOf(context, other.now), isFramed: false),
          _version(
            'Yours',
            StreamerScope.safeText(context, _written),
            isFramed: true,
          ),
          if (problem != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Problem(problem),
            ),
        ],
      );
    }
    return _Window(
      title: 'Change the task',
      buttons: [
        OutlinedButton(
          onPressed: _isBusy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _isBusy || _written.isEmpty
              ? null
              : () => unawaited(_save()),
          child: const Text('Save'),
        ),
      ],
      children: [
        const _Label('What is to be done'),
        _TitleField(
          controller: _title,
          isEnabled: !_isBusy,
          onChanged: () => setState(() => _problem = null),
          onDone: () => unawaited(_save()),
        ),
        if (problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Problem(problem),
          ),
      ],
    );
  }
}
