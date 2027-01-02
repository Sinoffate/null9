import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart' show Muted;
import '../permissions/timeouts.dart' show minutesText, momentText;
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/settings.dart';
import 'call_timer.dart';
import 'call_timers.dart';

const _minutes = 'timer.minutes';
const _pause = 'timer.break';
const _rounds = 'timer.rounds';

/// What the person used last. The name isn't kept, because the next timer is for something
/// else.
TimerPlan lastPlan(Settings settings) => TimerPlan(
  round: Duration(
    minutes: (settings.choice<int>(_minutes) ?? 15).clamp(
      TimerPlan.shortestRound.inMinutes,
      TimerPlan.longestRound.inMinutes,
    ),
  ),
  pause: Duration(
    minutes: (settings.choice<int>(_pause) ?? 5).clamp(
      0,
      TimerPlan.longestPause.inMinutes,
    ),
  ),
  rounds: (settings.choice<int>(_rounds) ?? 1).clamp(1, TimerPlan.mostRounds),
);

void _keep(Settings settings, TimerPlan plan) {
  settings
    ..setChoice(_minutes, plan.round.inMinutes)
    ..setChoice(_rounds, plan.rounds);
  if (plan.rounds > 1) settings.setChoice(_pause, plan.pause.inMinutes);
}

/// Asks how long the timer is, and starts it for everyone in the call.
Future<void> showStartTimer(BuildContext context) =>
    showCallWindow(context, const StartTimerWindow());

class StartTimerWindow extends StatefulWidget {
  const StartTimerWindow({super.key});

  @override
  State<StartTimerWindow> createState() => _StartTimerWindowState();
}

class _StartTimerWindowState extends State<StartTimerWindow> {
  static const _offered = [5, 10, 15, 25, 45];
  static const _pauses = [0, 1, 2, 3, 5, 10, 15, 20, 30, 45, 60];

  late final CallPlaces _places = CallPlaces.of(context);
  CallTimers get _timers => _places.session.timer;

  late final TimerPlan _last = lastPlan(_places.settings);

  /// Null for a number that the person types.
  late int? _length = _offered.contains(_last.round.inMinutes)
      ? _last.round.inMinutes
      : null;
  late final _other = TextEditingController(
    text: _length == null ? '${_last.round.inMinutes}' : '',
  );
  final _name = TextEditingController();
  late bool _repeats = _last.rounds > 1;
  late int _pauseMinutes = _pauses.lastWhere(
    (one) => one <= _last.pause.inMinutes,
  );
  late int _roundCount = _last.rounds > 1 ? _last.rounds : 4;
  Timer? _clock;
  String? _problem;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    // So that the time that it ends at stays right while the window is open.
    _clock = Timer.periodic(
      const Duration(seconds: 15),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _clock?.cancel();
    _other.dispose();
    _name.dispose();
    super.dispose();
  }

  /// Null while the typed number makes no sense.
  TimerPlan? get _plan {
    final minutes = _length ?? int.tryParse(_other.text);
    if (minutes == null ||
        minutes < TimerPlan.shortestRound.inMinutes ||
        minutes > TimerPlan.longestRound.inMinutes) {
      return null;
    }
    return TimerPlan(
      round: Duration(minutes: minutes),
      pause: Duration(minutes: _repeats ? _pauseMinutes : 0),
      rounds: _repeats ? _roundCount : 1,
      name: _name.text.trim(),
    );
  }

  Future<void> _start() async {
    final plan = _plan;
    if (plan == null || _isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final problem = await _timers.start(plan);
    if (problem == null) _keep(_places.settings, plan);
    if (!mounted) return;
    if (problem == null) return Navigator.pop(context);
    setState(() {
      _isBusy = false;
      _problem = problem;
    });
  }

  Widget _labelled(String label, Widget child) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [Text(label), child],
  );

  Widget _choices() => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final minutes in _offered)
        ChoiceChip(
          label: Text('$minutes min', semanticsLabel: '$minutes minutes'),
          selected: _length == minutes,
          onSelected: (_) => setState(() => _length = minutes),
        ),
      ChoiceChip(
        label: const Text('Other…'),
        selected: _length == null,
        onSelected: (_) => setState(() => _length = null),
      ),
    ],
  );

  Widget _picker(
    String label,
    int value,
    Iterable<int> all,
    String Function(int) inWords,
    ValueChanged<int> onChanged,
  ) => Expanded(
    child: DropdownButtonFormField<int>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final one in all)
          DropdownMenuItem(value: one, child: Text(inWords(one))),
      ],
      onChanged: (picked) => setState(() => onChanged(picked!)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final channel = _places.session.callChannel?.name ?? 'the call';
    final plan = _plan;
    final ends = plan == null
        ? null
        : momentText(context, DateTime.now().add(plan.length));
    return CallWindow(
      title: 'Start a timer',
      close: 'Cancel',
      width: 430,
      actions: [
        FilledButton(
          onPressed: plan == null || _isBusy ? null : _start,
          child: const Text('Start'),
        ),
      ],
      children: [
        _labelled('How long', _choices()),
        if (_length == null)
          TextField(
            controller: _other,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(3),
            ],
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _start(),
            decoration: InputDecoration(
              labelText: 'Minutes',
              errorText: plan == null && _other.text.isNotEmpty
                  ? 'From 1 to ${TimerPlan.longestRound.inMinutes}'
                  : null,
            ),
          ),
        TextField(
          controller: _name,
          // The server counts characters in another way than people do.
          inputFormatters: [
            TextInputFormatter.withFunction(
              (old, now) =>
                  now.text.runes.length > TimerPlan.longestName ? old : now,
            ),
          ],
          onSubmitted: (_) => _start(),
          decoration: const InputDecoration(labelText: 'What for, if you like'),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Repeat, with a break between'),
          value: _repeats,
          onChanged: (repeats) => setState(() => _repeats = repeats),
        ),
        if (_repeats)
          Row(
            spacing: 12,
            children: [
              _picker(
                'Break',
                _pauseMinutes,
                _pauses,
                (minutes) => minutes == 0 ? 'None' : minutesText(minutes),
                (minutes) => _pauseMinutes = minutes,
              ),
              _picker(
                'Rounds',
                _roundCount,
                [for (var n = 2; n <= TimerPlan.mostRounds; n++) n],
                (rounds) => '$rounds',
                (rounds) => _roundCount = rounds,
              ),
            ],
          ),
        Muted(
          'Everyone in $channel sees it, and hears a sound when it ends. '
          '${ends == null ? '' : 'It ends ${ends[0].toLowerCase()}${ends.substring(1).replaceFirst(' ', ' at ')}. '}'
          'The sound is not part of the call.',
        ),
        if (_problem case final problem?) Problem(problem),
      ],
    );
  }
}
