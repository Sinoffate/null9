import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../screens/call_places.dart';
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'decision_words.dart';
import 'decisions_scope.dart';

/// Has the person mark [message] as what was decided in [channel]. With [old], they change
/// what they said about it before.
Future<void> askWhatWasDecided(
  BuildContext context,
  Session session,
  Channel channel,
  Message message, {
  Decision? old,
}) async {
  final show = context.getInheritedWidgetOfExactType<DecisionsScope>()?.show;
  final other = await showCallWindow<String>(
    context,
    _DecisionWindow(
      session: session,
      channel: channel,
      message: message,
      old: old,
    ),
  );
  if (other != null) show?.call(channel, id: other);
}

/// Answers with the id of a decision to show.
class _DecisionWindow extends StatefulWidget {
  const _DecisionWindow({
    required this.session,
    required this.channel,
    required this.message,
    required this.old,
  });

  final Session session;
  final Channel channel;
  final Message message;
  final Decision? old;

  @override
  State<_DecisionWindow> createState() => _DecisionWindowState();
}

class _DecisionWindowState extends State<_DecisionWindow> {
  late final _line = TextEditingController(text: widget.old?.mark.line);
  late String? _replaces = widget.old?.replaces;
  bool _isSending = false;
  String? _problem;

  /// What someone else said about the message a moment before.
  DecisionMark? _other;

  Session get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _session.decisions
      ..addListener(_onList)
      ..lists.show(widget.channel.id);
    _loadMore();
  }

  @override
  void dispose() {
    _session.decisions
      ..removeListener(_onList)
      ..lists.hide(widget.channel.id);
    _line.dispose();
    super.dispose();
  }

  /// Any of them can be replaced, however old it is.
  void _loadMore() => _session.decisions.more(widget.channel.id);

  void _onList() {
    _loadMore();
    final page = _session.decisions.lists[widget.channel.id];
    setState(() {
      if (page != null &&
          !page.hasMore &&
          !_standing.any((one) => one.id == _replaces)) {
        _replaces = null;
      }
    });
  }

  /// The older decisions that this one can replace.
  Iterable<Decision> get _standing {
    final old = widget.old;
    final all = _session.decisions.lists[widget.channel.id]?.decisions;
    return (all ?? const <Decision>[]).where(
      (one) =>
          (one.mark.replacedBy == null || one.id == old?.replaces) &&
          (old == null || one.seq < old.seq),
    );
  }

  Future<void> _send() async {
    if (_isSending) return;
    setState(() {
      _isSending = true;
      _problem = null;
    });
    try {
      await _session.decide(
        widget.message,
        line: _line.text.trim(),
        replaces: _replaces,
      );
      if (mounted) Navigator.pop(context);
    } on ApiException catch (error) {
      final other = error.problem == ApiProblem.conflict
          ? await _markOfOther()
          : null;
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _problem = error.message;
        _other = other;
      });
      // What it should replace may have changed.
      _session.decisions.lists.changed(widget.channel.id);
    }
  }

  Future<DecisionMark?> _markOfOther() async {
    try {
      final now = await _session.api.message(widget.message.id);
      final mark = now.decision;
      return mark?.markedBy == _session.account.id ? null : mark;
    } on ApiException {
      return null;
    }
  }

  Widget _source(BuildContext context) {
    final palette = context.palette;
    final message = widget.message;
    final isMine = message.authorId == _session.account.id;
    final at = message.createdAt;
    final when = DateUtils.isSameDay(at, DateTime.now())
        ? timeOf(context, at)
        : dayInWords(at, withYear: at.year != DateTime.now().year);
    return Container(
      padding: const EdgeInsets.only(left: 12),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: palette.line, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            isMine
                ? 'From your message, $when'
                : 'From the message of ${message.authorName}, $when',
            style: TextStyle(fontSize: 14, color: palette.muted),
          ),
          Text(
            wordsOf(_session, message),
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16),
          ),
        ],
      ),
    );
  }

  Widget _field(String label, Widget field) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 6,
    children: [
      ExcludeSemantics(
        child: Text(label, style: const TextStyle(fontSize: 15)),
      ),
      Semantics(label: label, child: field),
    ],
  );

  Widget _replaced() {
    final offered = {
      for (final one in _standing)
        one.id:
            '${titleOf(_session, one) ?? 'A decision without words'}, '
            '${dayMarked(one)}',
    };
    if (_replaces case final id?) {
      // It is on its way.
      offered.putIfAbsent(id, () => 'An older decision');
    }
    return DropdownButtonFormField<String?>(
      key: ValueKey(_replaces),
      initialValue: _replaces,
      isExpanded: true,
      items: [
        const DropdownMenuItem(child: Text('Nothing')),
        for (final MapEntry(key: id, value: words) in offered.entries)
          DropdownMenuItem(
            value: id,
            child: Text(words, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: _isSending ? null : (id) => setState(() => _replaces = id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (_other case final other?) {
      return CallWindow(
        title: 'This is marked already',
        width: 430,
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, other.id),
            child: const Text('Show it'),
          ),
        ],
        children: [
          Text(
            other.line.isEmpty
                ? '${other.markedByName} marked it.'
                : '${other.markedByName} marked it as "${other.line}".',
            style: const TextStyle(fontSize: 16, height: 1.4),
          ),
        ],
      );
    }
    final isNew = widget.old == null;
    return PopScope(
      canPop: !_isSending,
      child: CallWindow(
        title: isNew ? 'Mark as decided' : 'Change the decision',
        actions: [
          OutlinedButton(
            onPressed: _isSending ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _isSending ? null : _send,
            child: Text(isNew ? 'Mark it' : 'Save'),
          ),
        ],
        children: [
          _source(context),
          _field(
            'What was decided',
            TextField(
              controller: _line,
              autofocus: true,
              enabled: !_isSending,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              inputFormatters: [
                LengthLimitingTextInputFormatter(longestDecision),
              ],
              onSubmitted: (_) => unawaited(_send()),
              decoration: const InputDecoration(
                helperText:
                    'You can leave it empty. Then the message stands in the '
                    'list.',
                helperMaxLines: 3,
              ),
            ),
          ),
          _field('This replaces', _replaced()),
          _Hint(
            icon: Icons.info_outline,
            text:
                'Everyone who can see ${widget.channel.name} sees it. Nobody '
                'is notified.',
            colour: palette.muted,
          ),
          if (_problem case final problem?)
            Note(
              title: isNew ? 'It was not marked.' : 'It was not changed.',
              text: problem,
              isError: true,
              isBelow: true,
              action: Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton(
                  onPressed: _send,
                  child: const Text('Try again'),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({required this.icon, required this.text, required this.colour});

  final IconData icon;
  final String text;
  final Color colour;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 10,
    children: [
      Icon(icon, size: 18, color: colour),
      Expanded(
        child: Text(text, style: TextStyle(fontSize: 15, color: colour)),
      ),
    ],
  );
}
