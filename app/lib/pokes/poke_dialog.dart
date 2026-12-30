import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../screens/parts.dart';
import '../state/session.dart';

const pokeIcon = Icons.touch_app_outlined;

/// Pokes someone, with a few words if the person wants to add them. True once it is done.
Future<bool> showPokeDialog(
  BuildContext context,
  Session session, {
  required String serverId,
  required String userId,
  required String name,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _PokeDialog(
        name: name,
        send: (message) => session.api.poke(serverId, userId, message: message),
      ),
    ) ??
    false;

class _PokeDialog extends StatefulWidget {
  const _PokeDialog({required this.name, required this.send});

  final String name;
  final Future<void> Function(String message) send;

  @override
  State<_PokeDialog> createState() => _PokeDialogState();
}

class _PokeDialogState extends State<_PokeDialog> {
  /// As on the server.
  static const _longest = 100;

  final _message = TextEditingController();
  bool _isBusy = false;
  String? _problem;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await widget.send(_message.text.trim());
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Poke ${widget.name}'),
    scrollable: true,
    content: SizedBox(
      width: 420,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          const Text(
            'A window opens in their Null9, and it flashes on their taskbar.',
          ),
          TextField(
            controller: _message,
            autofocus: true,
            // The server counts characters in another way than people do.
            inputFormatters: [
              LengthLimitingTextInputFormatter(_longest),
              TextInputFormatter.withFunction(
                (old, now) => now.text.runes.length > _longest ? old : now,
              ),
            ],
            onSubmitted: (_) => _send(),
            decoration: const InputDecoration(
              labelText: 'Message, if you want to add one',
            ),
          ),
          if (_problem case final problem?) Problem(problem),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _isBusy ? null : _send,
        child: const Text('Poke'),
      ),
    ],
  );
}
