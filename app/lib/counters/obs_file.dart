import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/parts.dart' show Muted;
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import 'counter_words.dart';
import 'kept_counters.dart';

/// Has the person keep the number of [counter] in a text file, for a program such as OBS.
Future<void> showObsFile(
  BuildContext context, {
  required KeptCounters kept,
  required Channel channel,
  required Counter counter,
}) => showCallWindow<void>(
  context,
  _FileWindow(kept: kept, channel: channel, counter: counter),
);

class _FileWindow extends StatefulWidget {
  const _FileWindow({
    required this.kept,
    required this.channel,
    required this.counter,
  });

  final KeptCounters kept;
  final Channel channel;
  final Counter counter;

  @override
  State<_FileWindow> createState() => _FileWindowState();
}

class _FileWindowState extends State<_FileWindow> {
  CounterFileText _text = CounterFileText.nameAndNumber;
  bool _isBusy = false;
  bool _isCopied = false;
  String? _problem;

  Counter get _counter => widget.counter;

  Future<void> _keep() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final kept = widget.kept;
    await kept.startFile(widget.channel.id, _counter, _text);
    final problem = kept.problemOf(_counter.id);
    // Otherwise it would go on trying without anyone having agreed.
    if (problem != null) kept.stopFile(_counter.id);
    if (!mounted) return;
    if (problem == null) return Navigator.pop(context);
    setState(() {
      _isBusy = false;
      _problem = "The file can't be written. $problem";
    });
  }

  /// The whole path, which a window for opening files takes.
  Future<void> _copy() async {
    final path = await widget.kept.wholePathFor(_counter);
    if (path == null) return;
    await Clipboard.setData(ClipboardData(text: path));
    if (mounted) setState(() => _isCopied = true);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CallWindow(
      title: 'Text file for OBS',
      close: 'Cancel',
      width: 430,
      actions: [
        FilledButton(
          onPressed: _isBusy ? null : _keep,
          child: const Text('Keep the file'),
        ),
      ],
      children: [
        RadioGroup<CounterFileText>(
          groupValue: _text,
          onChanged: (text) => setState(() => _text = text!),
          child: Column(
            children: [
              for (final text in CounterFileText.values)
                RadioListTile(
                  contentPadding: EdgeInsets.zero,
                  value: text,
                  title: Text(text.title),
                  subtitle: Text(
                    text.of(counterName(context, _counter), _counter.number),
                  ),
                ),
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            const Text('The file', style: TextStyle(fontSize: 15)),
            Container(
              padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
              decoration: BoxDecoration(
                border: Border.all(color: palette.line),
                borderRadius: palette.corners,
              ),
              child: Row(
                spacing: 8,
                children: [
                  Expanded(child: Text(widget.kept.fileFor(_counter).path)),
                  TextButton(
                    onPressed: () => unawaited(_copy()),
                    child: Text(_isCopied ? 'Copied' : 'Copy'),
                  ),
                ],
              ),
            ),
          ],
        ),
        const Muted(
          'In OBS, add a "Text" source, choose "Read from file", and pick this '
          'file. It changes while Null9 runs.',
        ),
        if (_problem case final problem?) Problem(problem),
      ],
    );
  }
}
