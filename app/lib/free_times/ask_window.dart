import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../random_id.dart';
import '../screens/call_places.dart';
import '../screens/mentions.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../state/timeline.dart';
import '../theme/palette.dart';
import 'day_picker.dart';
import 'free_draft.dart';

/// Has the person ask in [timeline] when people are free. Answers whether they did.
Future<bool> askForFreeTimes(
  BuildContext context,
  Session session,
  Timeline timeline,
) async {
  final isSent = await showCallWindow<bool>(
    context,
    _AskWindow(session: session, timeline: timeline),
  );
  return isSent ?? false;
}

class _AskWindow extends StatefulWidget {
  const _AskWindow({required this.session, required this.timeline});

  final Session session;
  final Timeline timeline;

  @override
  State<_AskWindow> createState() => _AskWindowState();
}

class _AskWindowState extends State<_AskWindow> {
  static const _day = 24 * 60;

  /// As on the server.
  static const _longestTitle = 100;

  late final FreeDraft _draft = widget.timeline.draftFree;
  late final _title = TextEditingController(text: _draft.title);
  bool _isSending = false;
  String? _problem;

  Session get _session => widget.session;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _change(VoidCallback change) => setState(() {
    change();
    _problem = null;
    // It is another question than the one that may have reached the server.
    _draft.nonce = randomId();
  });

  Future<void> _send() async {
    setState(() {
      _isSending = true;
      _problem = null;
    });
    final title = writeMentions(_draft.title.trim(), _session.members);
    try {
      await widget.timeline.sendFreeTimes(title);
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
    widget.timeline.draftFree = FreeDraft();
    Navigator.pop(context);
  }

  String _clock(int minutes, {bool isEnd = false}) =>
      isEnd && minutes == _day && MediaQuery.alwaysUse24HourFormatOf(context)
      ? '24:00'
      : TimeOfDay(
          hour: minutes ~/ 60 % 24,
          minute: minutes % 60,
        ).format(context);

  Widget _hour(
    String label,
    int value,
    List<int> all,
    String Function(int minutes) text,
    ValueChanged<int> onChanged,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 6,
    children: [
      ExcludeSemantics(
        child: Text(label, style: const TextStyle(fontSize: 15)),
      ),
      Semantics(
        label: label,
        child: DropdownButtonFormField<int>(
          key: ValueKey((label, value, all.first)),
          initialValue: value,
          isExpanded: true,
          menuMaxHeight: 320,
          items: [
            for (final minutes in all)
              DropdownMenuItem(
                value: minutes,
                child: Text(text(minutes), overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: _isSending
              ? null
              : (minutes) => _change(() => onChanged(minutes!)),
        ),
      ),
    ],
  );

  Widget _fields() {
    final now = _session.events.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    final FreeDraft(:from, :to) = _draft;
    final end = to > from ? to : to + _day;
    final channel = _session.channelHere(widget.timeline.channelId)?.name;
    final hours = [
      _hour(
        'From',
        from,
        [for (var at = 0; at < _day; at += 30) at],
        _clock,
        (minutes) => _draft.from = minutes,
      ),
      _hour(
        'To',
        end,
        [for (var at = from + 30; at <= from + _day; at += 30) at],
        (minutes) =>
            '${_clock(minutes, isEnd: true)}'
            '${minutes > _day ? ', the next day' : ''}',
        (minutes) => _draft.to = minutes % _day,
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            const ExcludeSemantics(
              child: Text('What is it for?', style: TextStyle(fontSize: 15)),
            ),
            Semantics(
              label: 'What is it for?',
              child: TextField(
                controller: _title,
                autofocus: true,
                enabled: !_isSending,
                textCapitalization: TextCapitalization.sentences,
                // The server counts characters in another way than people do.
                inputFormatters: [
                  TextInputFormatter.withFunction(
                    (old, now) =>
                        now.text.runes.length > _longestTitle ? old : now,
                  ),
                ],
                onChanged: (title) => _change(() => _draft.title = title),
              ),
            ),
          ],
        ),
        DayPicker(
          days: _draft.days,
          first: today,
          last: DateTime.utc(now.year, now.month, now.day + 364),
          today: today,
          onChanged: _isSending
              ? null
              : (days) => _change(() => _draft.days = days),
        ),
        if (hasLargeText(context))
          ...hours
        else
          Row(
            spacing: 12,
            children: [for (final hour in hours) Expanded(child: hour)],
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Icon(Icons.info_outline, size: 18, color: context.palette.muted),
            Expanded(
              child: Muted(
                'These are your times. Others see them in theirs. Everyone who '
                'can see ${channel ?? 'this channel'} sees who is free when.',
                size: 15,
              ),
            ),
          ],
        ),
        if (_dayProblem(now) case final problem?) Problem(problem),
        if (_problem case final problem?) Problem(problem),
      ],
    );
  }

  String? _dayProblem(DateTime now) {
    final asked = _draft.asked;
    if (asked.length < _draft.days.length) {
      return 'On one of the days the clocks skip these hours.';
    }
    // Only today can be over already.
    return asked.any((day) => !day.endsAt.isAfter(now))
        ? 'These hours are over today.'
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final maySend =
        !_isSending &&
        _draft.title.trim().isNotEmpty &&
        _draft.days.isNotEmpty &&
        _dayProblem(_session.events.now()) == null;
    return CallWindow(
      title: 'Find a time',
      actions: [
        OutlinedButton(
          onPressed: _isSending ? null : _throwAway,
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: maySend ? () => unawaited(_send()) : null,
          child: const Text('Ask the channel'),
        ),
      ],
      children: [_fields()],
    );
  }
}
