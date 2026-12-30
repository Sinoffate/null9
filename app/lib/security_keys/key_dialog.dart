import 'package:material_ui/material_ui.dart';

import '../api/server_address.dart';
import '../screens/parts.dart';
import '../two_factor/models.dart';
import 'key_order.dart';
import 'key_reader.dart';

/// Lets a security key answer the server, to show that it is really the person. Null if
/// they changed their mind. Throws a [FormatException] with a message for them if no key
/// may answer.
Future<KeyProof?> proveWithKey(
  BuildContext context,
  ServerAddress server,
  KeyChallenge challenge,
) => _touch(context, KeyOrder.toSign(server, challenge.publicKey), challenge);

/// The same for a key that is new to the account.
Future<KeyProof?> addKey(
  BuildContext context,
  ServerAddress server,
  KeyChallenge challenge,
) => _touch(context, KeyOrder.toAdd(server, challenge.publicKey), challenge);

Future<KeyProof?> _touch(
  BuildContext context,
  KeyOrder order,
  KeyChallenge challenge,
) async {
  final reader = KeyReader.here;
  if (reader == null) {
    throw const FormatException(
      "This device can't use security keys. Type a code instead.",
    );
  }
  final answer = await showDialog<KeyAnswer>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _KeyDialog(reader: reader, order: order),
  );
  return answer == null ? null : KeyProof(challenge.id, answer.toJson(order));
}

/// Waits for the key, and asks for its PIN if it has one.
class _KeyDialog extends StatefulWidget {
  const _KeyDialog({required this.reader, required this.order});

  final KeyReader reader;
  final KeyOrder order;

  @override
  State<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<_KeyDialog> {
  final _pin = TextEditingController();
  bool _isWaiting = false;
  bool _asksForPin = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  @override
  void dispose() {
    if (_isWaiting) widget.reader.cancel();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _ask() async {
    if (_isWaiting) return;
    final pin = _pin.text;
    if (_asksForPin && pin.isEmpty) return;
    _isWaiting = true;
    _problem = null;
    if (mounted) setState(() {});
    KeyAnswer? answer;
    KeyException? problem;
    try {
      answer = await widget.reader.ask(
        widget.order,
        pin: _asksForPin ? pin : null,
      );
    } on KeyException catch (error) {
      problem = error;
    } on Object {
      // Such as a part of the system that is too old. Without an end to the waiting, this
      // window could not be closed.
      problem = const KeyException(KeyProblem.failed);
    }
    _isWaiting = false;
    if (!mounted) return;
    if (problem == null || problem.problem == KeyProblem.cancelled) {
      Navigator.pop(context, answer);
      return;
    }
    setState(() {
      switch (problem!.problem) {
        case KeyProblem.pinNeeded:
          _asksForPin = true;
        case KeyProblem.pinWrong:
          _pin.clear();
          _problem = problem.message;
        default:
          // The next one may be another key, with another PIN or none.
          _asksForPin = false;
          _pin.clear();
          _problem = problem.message;
      }
    });
  }

  /// The key ends it, so that the next question does not come too early.
  void _cancel() =>
      _isWaiting ? widget.reader.cancel() : Navigator.pop(context);

  String get _whatToDo {
    final which = widget.order.isNew
        ? 'the key that you want to add'
        : 'your security key';
    if (widget.reader.hasOwnWindow) {
      return 'Have $which ready, and follow what Windows shows.';
    }
    return widget.reader.canTap
        ? 'Plug in $which and touch it when it blinks, or hold it against the '
              'back of your phone.'
        : 'Plug in $which. Touch it when it blinks.';
  }

  @override
  Widget build(BuildContext context) {
    final showsPin = _asksForPin && !_isWaiting;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: AlertDialog(
        title: Text(
          widget.order.isNew ? 'Add a security key' : 'Use your security key',
        ),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              if (showsPin) ...[
                const Text('This key has a PIN. Null9 does not keep it.'),
                LabelledField(
                  label: 'PIN of the security key',
                  controller: _pin,
                  isSecret: true,
                  autofocus: true,
                  onSubmitted: _ask,
                ),
              ] else if (_isWaiting) ...[
                Semantics(liveRegion: true, child: Text(_whatToDo)),
                const LinearProgressIndicator(
                  semanticsLabel: 'Waiting for the key',
                ),
              ],
              if (_problem case final problem?) Problem(problem),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: _cancel, child: const Text('Cancel')),
          if (!_isWaiting)
            FilledButton(
              onPressed: _ask,
              child: Text(showsPin ? 'Continue' : 'Try again'),
            ),
        ],
      ),
    );
  }
}
