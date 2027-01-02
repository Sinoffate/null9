import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';

/// Whether [CallLineRow] has anything to show.
bool hasLineRow(Session session, Channel channel) =>
    session.lineOf(channel) != null || session.mayWriteLine(channel);

/// What is going on in a voice channel, on its page below the title. Someone in the call
/// writes it here.
class CallLineRow extends StatefulWidget {
  const CallLineRow({super.key, required this.session, required this.channel});

  final Session session;
  final Channel channel;

  @override
  State<CallLineRow> createState() => _CallLineRowState();
}

class _CallLineRowState extends State<CallLineRow> {
  /// As on the server.
  static const _longest = 60;

  final _words = TextEditingController();
  bool _isWriting = false;
  bool _isBusy = false;
  String? _problem;

  Session get _session => widget.session;
  Channel get _channel => widget.channel;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  void _write() {
    final old = _session.lineOf(_channel)?.text ?? '';
    _words.value = TextEditingValue(
      text: old,
      selection: TextSelection(baseOffset: 0, extentOffset: old.length),
    );
    setState(() {
      _isWriting = true;
      _problem = null;
    });
  }

  void _close() => setState(() {
    _isWriting = false;
    _problem = null;
  });

  Future<void> _save() async {
    if (await _try(
      () => _session.writeLine(_channel, _words.text.trim()),
      'That was not saved. Try again.',
    )) {
      _close();
    }
  }

  void _remove() => unawaited(
    _try(
      () => _session.removeLine(_channel),
      'That was not removed. Try again.',
    ),
  );

  /// Answers with whether [work] went well, and this is still on screen.
  Future<bool> _try(Future<void> Function() work, String problem) async {
    if (_isBusy) return false;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    String? failure;
    try {
      await work();
    } on ApiException catch (error) {
      failure = switch (error.problem) {
        ApiProblem.forbidden ||
        ApiProblem.refused ||
        ApiProblem.tooFast => error.message,
        _ => problem,
      };
    }
    if (!mounted) return false;
    setState(() {
      _isBusy = false;
      _problem = failure;
    });
    return failure == null;
  }

  @override
  Widget build(BuildContext context) {
    final mayWrite = _session.mayWriteLine(_channel);
    final problem = _problem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        // Whoever can't write any more, such as after the call, sees what is there.
        if (_isWriting && mayWrite)
          _field(context)
        else ...[
          _line(context, mayWrite: mayWrite),
          if (problem != null) Problem(problem),
        ],
      ],
    );
  }

  Widget _line(BuildContext context, {required bool mayWrite}) {
    final palette = context.palette;
    final line = _session.lineOf(_channel);
    if (line == null) {
      if (!mayWrite) return const SizedBox.shrink();
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          onPressed: _write,
          style: TextButton.styleFrom(
            foregroundColor: palette.text,
            padding: const EdgeInsets.only(right: 8),
          ),
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: const Text('Say what is going on'),
        ),
      );
    }
    return Row(
      children: [
        Flexible(
          child: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                StreamerScope.safeText(context, line.text),
                style: const TextStyle(fontSize: 16),
              ),
              Muted(_session.nameIn(_channel.id, line.userId)),
            ],
          ),
        ),
        if (mayWrite)
          IconButton(
            tooltip: 'Change what is going on',
            onPressed: _write,
            icon: const Icon(Icons.edit_outlined, size: 18),
          ),
        if (_channel.may('manage_channels'))
          IconButton(
            tooltip: 'Remove what is going on',
            onPressed: _isBusy ? null : _remove,
            icon: const Icon(Icons.close, size: 18),
          ),
      ],
    );
  }

  Widget _field(BuildContext context) {
    final save = FilledButton(
      onPressed: _isBusy ? null : _save,
      child: const Text('Save'),
    );
    final cancel = TextButton(onPressed: _close, child: const Text('Cancel'));
    final about = switch (_problem) {
      final problem? => Problem(problem),
      null => Muted(
        'Everyone who sees ${_channel.name} can read it, and whoever runs this '
        'server. It goes when the call ends.',
      ),
    };
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
      child: LayoutBuilder(
        builder: (context, box) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            // The label stands on the upper edge of the field.
            const SizedBox.shrink(),
            ListenableBuilder(
              listenable: _words,
              builder: (context, _) => TextField(
                controller: _words,
                autofocus: true,
                inputFormatters: upTo(_longest),
                onSubmitted: (_) => unawaited(_save()),
                decoration: InputDecoration(
                  labelText: 'What is going on?',
                  suffixText: '${_words.text.runes.length} of $_longest',
                ),
              ),
            ),
            if (box.maxWidth < 480) ...[
              about,
              Row(
                spacing: 10,
                children: [
                  Expanded(child: cancel),
                  Expanded(child: save),
                ],
              ),
            ] else
              Row(
                spacing: 10,
                children: [
                  Expanded(child: about),
                  cancel,
                  save,
                ],
              ),
          ],
        ),
      ),
    );
  }
}
