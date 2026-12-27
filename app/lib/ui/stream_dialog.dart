import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../state/stream_password.dart';

/// Waits for OBS, and says how to set it up. Closes once the stream has begun. Closing it
/// before that ends the waiting.
class StreamDialog extends StatefulWidget {
  const StreamDialog({
    super.key,
    required this.calls,
    required this.password,
    this.kbps,
    this.limitsInWords,
  });

  final CallService calls;
  final StreamPassword password;

  /// The most that the person's connection should send. Null if that is not known.
  final int? kbps;

  /// What the server allows. Null if it has no limit.
  final String? limitsInWords;

  @override
  State<StreamDialog> createState() => _StreamDialogState();
}

class _StreamDialogState extends State<StreamDialog> {
  ({String text, bool isKept})? _password;
  bool _isShown = false;
  bool _isWaiting = false;
  String? _problem;

  /// What was copied last.
  String? _copied;

  @override
  void initState() {
    super.initState();
    unawaited(_start(widget.password.load));
  }

  @override
  void dispose() {
    if (_isWaiting) unawaited(widget.calls.stopShare());
    super.dispose();
  }

  Future<void> _start(
    Future<({String text, bool isKept})> Function() find,
  ) async {
    final password = await find();
    if (!mounted) return;
    setState(() {
      _password = password;
      _problem = null;
      _isWaiting = true;
    });
    try {
      final hasBegun = await widget.calls.startStream(
        password: password.text,
        onProblem: (problem) {
          if (mounted) setState(() => _problem = problem);
        },
      );
      // Another password is on its way.
      if (!hasBegun && _password != password) return;
      _isWaiting = false;
      if (mounted) Navigator.pop(context);
    } on CallException catch (error) {
      _isWaiting = false;
      if (mounted) setState(() => _problem = error.message);
    }
  }

  Future<void> _renew() async {
    setState(() => _password = null);
    await widget.calls.stopShare();
    if (mounted) await _start(widget.password.renew);
  }

  Future<void> _copy(String what, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) setState(() => _copied = what);
  }

  Widget _setting(String name, String? value, {bool isSecret = false}) => Row(
    spacing: 8,
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name),
            Text(
              value == null
                  ? '…'
                  : isSecret && !_isShown
                  ? 'Hidden'
                  : value,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ),
      if (isSecret)
        IconButton(
          tooltip: _isShown ? 'Hide' : 'Show',
          onPressed: () => setState(() => _isShown = !_isShown),
          icon: Icon(
            _isShown
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
          ),
        ),
      OutlinedButton(
        onPressed: value == null ? null : () => _copy(name, value),
        child: Text(
          _copied == name ? 'Copied' : 'Copy',
          semanticsLabel: _copied == name ? '$name copied' : 'Copy $name',
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final password = _password;
    final kbps = widget.kbps;
    return AlertDialog(
      title: const Text('Stream from OBS'),
      scrollable: true,
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Semantics(
              container: true,
              liveRegion: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  if (password == null || _isWaiting) ...[
                    const Text(
                      'Press Start Streaming in OBS. This window closes once '
                      'your stream begins.',
                    ),
                    const LinearProgressIndicator(
                      semanticsLabel: 'Waiting for OBS',
                    ),
                  ],
                  if (_problem case final problem?)
                    Text(
                      problem,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
            const Text(
              'The first time, enter this in OBS under Settings, Stream. '
              'Choose WHIP as the service.',
            ),
            _setting('Server', CallService.streamAddress),
            _setting('Bearer Token', password?.text, isSecret: true),
            Text(
              password != null && !password.isKept
                  ? 'Null9 cannot use the key store of your system, so OBS '
                        'needs a new token each time.'
                  : 'Keep the token to yourself. Whoever has it could stream '
                        'as you from this computer.',
            ),
            Text(
              [
                'Under Settings, Output, set Output Mode to Advanced, choose an '
                    'H.264 encoder, and set Keyframe Interval to 1 s.',
                if (kbps != null)
                  'A bitrate of up to $kbps Kbps suits your connection.',
                ?widget.limitsInWords,
              ].join(' '),
            ),
            const Text(
              'Do not add the sound of Null9 to your scene. Everyone in the '
              'call would hear themselves.',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: password == null ? null : _renew,
          child: const Text('New token'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if (password != null && !_isWaiting)
          FilledButton(
            onPressed: () => _start(() async => password),
            child: const Text('Try again'),
          ),
      ],
    );
  }
}
