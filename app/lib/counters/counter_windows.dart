import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/parts.dart' show Muted;
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/covered.dart';
import '../theme/palette.dart';
import 'counter_words.dart';
import 'counters_scope.dart';

/// Has the person add a counter in [channel]. True once it is there.
Future<bool> showAddCounter(
  BuildContext context,
  Session session,
  Channel channel,
) async =>
    await showCallWindow<bool>(
      context,
      _CounterWindow(session: session, channel: channel),
      closesBeside: false,
    ) ??
    false;

/// The same, and then says so with a way to look at it.
Future<void> addCounterIn(
  BuildContext context,
  Session session,
  Channel channel,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final show = CountersScope.of(context)?.show;
  if (!await showAddCounter(context, session, channel)) return;
  messenger
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: const Text('Counter added'),
        action: show == null
            ? null
            : SnackBarAction(label: 'Show', onPressed: () => show(channel)),
        persist: false,
      ),
    );
}

Future<void> showChangeCounter(
  BuildContext context,
  Session session,
  Counter counter,
) => showCallWindow<void>(
  context,
  _CounterWindow(session: session, counter: counter),
  closesBeside: false,
);

Future<void> showRemoveCounter(
  BuildContext context,
  Session session,
  Counter counter,
) => showCallWindow<void>(
  context,
  _RemoveWindow(session: session, counter: counter),
);

/// Adds a counter in [channel], or changes [counter].
class _CounterWindow extends StatefulWidget {
  const _CounterWindow({required this.session, this.channel, this.counter})
    : assert((channel == null) != (counter == null), 'one of them');

  final Session session;
  final Channel? channel;
  final Counter? counter;

  @override
  State<_CounterWindow> createState() => _CounterWindowState();
}

class _CounterWindowState extends State<_CounterWindow> {
  late final _name = TextEditingController(text: widget.counter?.name);
  late final _number = TextEditingController(
    text: '${widget.counter?.number ?? 0}',
  );
  bool _isBusy = false;
  String? _problem;

  /// What is in the window, if it can be sent.
  (String, int)? get _typed {
    final name = _name.text.trim();
    final number = int.tryParse(_number.text);
    return name.isEmpty || number == null ? null : (name, number);
  }

  bool get _canSend => switch (_typed) {
    null => false,
    (final name, final number) =>
      name != widget.counter?.name || number != widget.counter?.number,
  };

  @override
  void dispose() {
    _name.dispose();
    _number.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_isBusy || !_canSend) return;
    final (name, number) = _typed!;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final api = widget.session.api;
    try {
      if (widget.counter case final old?) {
        // Others may have counted since this opened, so leave out what stays.
        await api.changeCounter(
          old.id,
          name: name == old.name ? null : name,
          number: number == old.number ? null : number,
        );
      } else {
        await api.addCounter(widget.channel!.id, name: name, number: number);
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem =
            widget.counter == null && error.problem == ApiProblem.conflict
            ? mostCountersText
            : counterProblem(
                error,
                what: widget.counter == null ? 'Not added' : 'Not saved',
              );
      });
    }
  }

  Widget _nameField() => LabelledField(
    label: 'Name',
    controller: _name,
    autofocus: true,
    isEnabled: !_isBusy,
    longest: Counter.longestName,
    onChanged: (_) => setState(() {}),
    onSubmitted: () => unawaited(_send()),
  );

  @override
  Widget build(BuildContext context) {
    final channel = widget.channel;
    return CallWindow(
      title: channel == null ? 'Change the counter' : 'New counter',
      close: 'Cancel',
      width: 430,
      actions: [
        FilledButton(
          onPressed: _canSend && !_isBusy ? _send : null,
          child: Text(channel == null ? 'Save' : 'Add'),
        ),
      ],
      children: [
        if (widget.counter case final old?
            when counterName(context, old) != old.name)
          // What is sent stays the name itself.
          Covered(what: 'The name', child: _nameField())
        else
          _nameField(),
        LabelledField(
          label: channel == null ? 'Number' : 'Starts at',
          controller: _number,
          isEnabled: !_isBusy,
          keyboardType: TextInputType.number,
          formatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter('${Counter.most}'.length),
          ],
          onChanged: (_) => setState(() {}),
          onSubmitted: () => unawaited(_send()),
        ),
        if (channel != null)
          Muted('Everyone who can write in ${channel.name} can count.'),
        if (_problem case final problem?) Problem(problem),
      ],
    );
  }
}

class _RemoveWindow extends StatefulWidget {
  const _RemoveWindow({required this.session, required this.counter});

  final Session session;
  final Counter counter;

  @override
  State<_RemoveWindow> createState() => _RemoveWindowState();
}

class _RemoveWindowState extends State<_RemoveWindow> {
  bool _isBusy = false;
  String? _problem;

  Future<void> _remove() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await widget.session.api.removeCounter(widget.counter.id);
      if (mounted) Navigator.pop(context);
    } on ApiException catch (error) {
      if (!mounted) return;
      // Someone else was faster.
      if (error.problem == ApiProblem.notFound) return Navigator.pop(context);
      setState(() {
        _isBusy = false;
        _problem = counterProblem(error, what: 'Not removed');
      });
    }
  }

  @override
  Widget build(BuildContext context) => CallWindow(
    title: 'Remove ${counterName(context, widget.counter)}?',
    close: 'Keep it',
    width: 430,
    actions: [
      FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: context.palette.leave,
          foregroundColor: context.palette.onLeave,
        ),
        onPressed: _isBusy ? null : _remove,
        child: const Text('Remove'),
      ),
    ],
    children: [
      ListenableBuilder(
        listenable: widget.session.counters,
        builder: (context, _) {
          final now = widget.session.counters.find(widget.counter.id);
          return Text(
            'It stands at ${(now ?? widget.counter).number}. Everyone loses it, '
            "and it can't be brought back.",
            style: const TextStyle(fontSize: 16),
          );
        },
      ),
      if (_problem case final problem?) Problem(problem),
    ],
  );
}
