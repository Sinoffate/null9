import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/names.dart' show peopleText;
import '../permissions/navigation.dart';
import '../permissions/parts.dart';
import '../permissions/timeouts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import 'joining_page.dart';
import 'models.dart';

/// Turns on and off what the server on screen asks of people who join.
class CheckSettings extends StatefulWidget {
  const CheckSettings({super.key, required this.session});

  final Session session;

  @override
  State<CheckSettings> createState() => _CheckSettingsState();
}

class _CheckSettingsState extends State<CheckSettings> {
  static const _waits = [5, 10, 30, 60, 24 * 60];
  static const _usualWait = 10;

  final _rules = TextEditingController();
  final _question = TextEditingController();
  bool _hasRules = false;
  bool _needsApproval = false;
  bool _hasWait = false;
  int _minutes = _usualWait;

  /// What the server had when the fields were filled in. Null until it has said so.
  NewcomerChecks? _saved;

  /// What [_saved] goes with, to notice that someone changed it.
  Object? _seen;
  bool _isBusy = false;
  String? _problem;
  int _attempt = 0;

  Session get _session => widget.session;
  late final String _serverId = _session.serverId!;

  NewcomerChecks get _chosen => NewcomerChecks(
    hasRules: _hasRules,
    rules: _rules.text.trim(),
    needsApproval: _needsApproval,
    question: _question.text.trim(),
    waitMinutes: _hasWait ? _minutes : null,
  );

  bool get _isChanged => _saved?.asksAs(_chosen) == false;

  @override
  void initState() {
    super.initState();
    if (_session.mayLetIn) _session.newcomers.follow(_serverId);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(CheckSettings old) {
    super.didUpdateWidget(old);
    // Someone else may have changed them. What this person typed stays.
    if (identical(_seen, _session.server?.newcomerChecks)) return;
    if (!_isBusy && !_isChanged) unawaited(_load());
  }

  @override
  void dispose() {
    _rules.dispose();
    _question.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final attempt = ++_attempt;
    _seen = _session.server?.newcomerChecks;
    NewcomerChecks? found;
    String? problem;
    try {
      found = await _session.api.newcomers.checks(_serverId);
    } on ApiException catch (error) {
      problem = error.message;
    }
    if (!mounted || attempt != _attempt) return;
    setState(() {
      _problem = problem;
      if (found != null && !_isChanged) _fill(found);
    });
  }

  void _fill(NewcomerChecks checks) {
    _saved = checks;
    _hasRules = checks.hasRules;
    _rules.text = checks.rules;
    _needsApproval = checks.needsApproval;
    _question.text = checks.question;
    _hasWait = checks.waitMinutes != null;
    _minutes = checks.waitMinutes ?? _usualWait;
  }

  Future<void> _save() async {
    final chosen = _chosen;
    if (chosen.hasRules && chosen.rules.isEmpty) {
      return setState(() => _problem = 'Write the rules first.');
    }
    final waiting = _session.newcomers.newOn(_serverId);
    if (_saved!.needsApproval && !chosen.needsApproval && waiting > 0) {
      final isDone = await askFirst(
        context,
        _session,
        title: 'Let ${peopleText(waiting)} in?',
        text:
            '${peopleText(waiting)} asked to join. Without this check, '
            '${waiting == 1 ? 'that person gets' : 'they get'} in now.',
        action: 'Turn it off and let them in',
        onAction: () => _send(chosen),
      );
      if (isDone && mounted) _saidSaved();
      return;
    }
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await _send(chosen);
      if (mounted) _saidSaved();
    } on ApiException catch (error) {
      _problem = problemText(_session, error);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<void> _send(NewcomerChecks chosen) async {
    await _session.api.newcomers.setChecks(_serverId, chosen);
    _saved = chosen;
    await _session.reload();
  }

  void _saidSaved() {
    setState(() => _problem = null);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Saved. It counts for people who join from now on.'),
      ),
    );
  }

  /// Whether a check that was on is off now.
  bool get _turnsOff {
    final saved = _saved!;
    return saved.hasRules && !_hasRules ||
        saved.needsApproval && !_needsApproval ||
        saved.waitMinutes != null && !_hasWait;
  }

  Widget _check(
    String title,
    String detail, {
    required bool isOn,
    required void Function(bool isOn) onChanged,
  }) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(
      title,
      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
    ),
    subtitle: Text(detail),
    value: isOn,
    onChanged: _isBusy ? null : (isOn) => setState(() => onChanged(isOn)),
  );

  List<Widget> _form() => [
    _check(
      'Rules to accept',
      'They read your rules before anything else',
      isOn: _hasRules,
      onChanged: (isOn) => _hasRules = isOn,
    ),
    if (_hasRules)
      LabelledField(
        label: 'The rules',
        controller: _rules,
        lines: 6,
        longest: mostInRules,
        isEnabled: !_isBusy,
        onChanged: (_) => setState(() {}),
      ),
    _check(
      'A moderator lets them in',
      'Until then they see no channel, no list of people and no call',
      isOn: _needsApproval,
      onChanged: (isOn) => _needsApproval = isOn,
    ),
    if (_needsApproval)
      LabelledField(
        label: 'A question for them, if you want one',
        controller: _question,
        longest: mostInQuestion,
        isEnabled: !_isBusy,
        help:
            "Don't ask for an age, a real name, an address or anything else "
            'that is private.',
        onChanged: (_) => setState(() {}),
      ),
    _check(
      'Wait before writing',
      'They can read at once, but not write or join calls',
      isOn: _hasWait,
      onChanged: (isOn) => _hasWait = isOn,
    ),
    if (_hasWait)
      SizedBox(
        width: 240,
        child: DropdownButtonFormField<int>(
          key: ValueKey(_minutes),
          initialValue: _minutes,
          decoration: const InputDecoration(labelText: 'For how long'),
          items: [
            for (final minutes in {..._waits, _minutes}.toList()..sort())
              DropdownMenuItem(
                value: minutes,
                child: Text(minutesText(minutes)),
              ),
          ],
          onChanged: _isBusy
              ? null
              : (minutes) => setState(() => _minutes = minutes!),
        ),
      ),
    if (_turnsOff)
      const Muted('Whoever still waits only for that gets on at once.'),
    if (_problem case final problem?) Problem(problem),
    Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        OutlinedButton(
          onPressed: _hasRules || _needsApproval || _hasWait
              ? () => unawaited(showChecks(context, _session, _chosen))
              : null,
          child: const Text('Show how it looks'),
        ),
        FilledButton(
          onPressed: _isBusy || !_isChanged ? null : () => unawaited(_save()),
          child: const Text('Save'),
        ),
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 760),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          const PageHeading('New people'),
          const Muted(
            'Each of these is off until you turn it on. They count for people '
            'who join from now on.',
          ),
          if (_saved != null)
            ..._form()
          else if (_problem case final problem?)
            Note(
              text: problem,
              action: OutlinedButton(
                onPressed: () => unawaited(_load()),
                child: const Text('Try again'),
              ),
            )
          else
            const Text('Loading…'),
        ],
      ),
    ),
  );
}
