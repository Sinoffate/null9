import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../api/server_address.dart';
import '../screens/parts.dart';
import '../streamer_mode/covered.dart';
import '../two_factor/models.dart';
import 'card_order.dart';
import 'card_reader.dart';
import 'certificate.dart';

/// Lets a smart card sign for the server, to show that it is really the person. Null if
/// they changed their mind. Throws a [FormatException] with a message for them if no card
/// may sign.
Future<CardProof?> proveWithCard(
  BuildContext context,
  ServerAddress server,
  CardChallenge challenge,
  CardPurpose purpose,
) async {
  final order = CardOrder(server, challenge, purpose);
  final answer = await _sign(context, order);
  if (answer == null) return null;
  final id = order.idOf(answer.publicKey);
  return id == null ? null : CardProof(challenge.id, id, answer.signature);
}

/// The same for a card that is new to the account.
Future<NewCard?> addCard(
  BuildContext context,
  ServerAddress server,
  CardChallenge challenge,
) async {
  final order = CardOrder(server, challenge, CardPurpose.add);
  final answer = await _sign(context, order);
  return answer == null
      ? null
      : NewCard(challenge.id, answer.publicKey, answer.signature);
}

Future<CardAnswer?> _sign(BuildContext context, CardOrder order) {
  final reader = CardReader.here;
  if (reader == null) {
    throw const FormatException(
      "This device can't use smart cards. Type a code instead.",
    );
  }
  return showDialog<CardAnswer>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _CardDialog(reader: reader, order: order),
  );
}

/// Waits for the card, and asks for its PIN, and which certificate to add if it has several.
class _CardDialog extends StatefulWidget {
  const _CardDialog({required this.reader, required this.order});

  final CardReader reader;
  final CardOrder order;

  @override
  State<_CardDialog> createState() => _CardDialogState();
}

class _CardDialogState extends State<_CardDialog> {
  final _pin = TextEditingController();
  bool _isWaiting = false;
  bool _asksForPin = false;
  List<CardCertificate> _choices = const [];
  Uint8List? _chosen;
  String? _pinNote;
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
    CardAnswer? answer;
    CardException? problem;
    try {
      answer = await widget.reader.ask(
        widget.order,
        pin: _asksForPin ? pin : null,
        chosen: _chosen,
      );
    } on CardException catch (error) {
      problem = error;
    } on Object {
      // Such as a part of the system that is too old. Without an end to the waiting, this
      // window could not be closed.
      problem = const CardException(CardProblem.failed);
    }
    _isWaiting = false;
    if (!mounted) return;
    if (problem == null || problem.problem == CardProblem.cancelled) {
      Navigator.pop(context, answer);
      return;
    }
    setState(() {
      switch (problem!.problem) {
        case CardProblem.choose:
          _choices = problem.choices;
        case CardProblem.pinNeeded:
          _asksForPin = true;
          _pinNote = problem.message;
        case CardProblem.pinWrong:
          _pin.clear();
          _pinNote = null;
          _problem = problem.message;
        default:
          // The next one may be another card, with another PIN.
          _asksForPin = false;
          _chosen = null;
          _pin.clear();
          _problem = problem.message;
      }
    });
  }

  void _choose(CardCertificate one) {
    setState(() {
      _chosen = one.publicKey;
      _choices = const [];
    });
    _ask();
  }

  /// The card ends it, so that the next question does not come too early.
  void _cancel() =>
      _isWaiting ? widget.reader.cancel() : Navigator.pop(context);

  String get _whatToDo {
    final which = widget.order.isNew
        ? 'the card that you want to add'
        : 'your card';
    if (widget.reader.hasOwnWindow) {
      return 'Leave $which in, and follow what Windows shows.';
    }
    if (widget.reader.canTap) {
      return 'Plug in your YubiKey, or hold it against the back of your phone '
          'until this closes. Touch it if it blinks.';
    }
    return 'Put $which in the reader, or plug in your YubiKey. Touch it if it '
        'blinks.';
  }

  static String _name(CardCertificate one) =>
      one.holder.isEmpty ? 'Certificate without a name' : one.holder;

  @override
  Widget build(BuildContext context) {
    final showsChoice = _choices.isNotEmpty && !_isWaiting;
    final showsPin = _asksForPin && !_isWaiting && !showsChoice;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: AlertDialog(
        title: Text(
          widget.order.isNew ? 'Add a smart card' : 'Use your smart card',
        ),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              if (showsChoice) ...[
                const Text(
                  'This card has several certificates. Which one do you want to '
                  'use here?',
                ),
                for (final one in _choices)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.badge_outlined),
                    title: Covered(
                      what: 'Name in the certificate',
                      child: Text(_name(one)),
                    ),
                    subtitle: one.issuer.isEmpty
                        ? null
                        : Text('From ${one.issuer}'),
                    onTap: () => _choose(one),
                  ),
              ] else if (showsPin) ...[
                Text(
                  '${_pinNote ?? 'This card has a PIN.'} Null9 does not keep it.',
                ),
                LabelledField(
                  label: 'PIN of the card',
                  controller: _pin,
                  isSecret: true,
                  autofocus: true,
                  onSubmitted: _ask,
                ),
              ] else if (_isWaiting) ...[
                Semantics(liveRegion: true, child: Text(_whatToDo)),
                const LinearProgressIndicator(
                  semanticsLabel: 'Waiting for the card',
                ),
              ],
              if (_problem case final problem?) Problem(problem),
              if (_problem != null && !showsPin && Platform.isLinux)
                const Text(
                  'Linux needs OpenSC and the service pcscd to read cards.',
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: _cancel, child: const Text('Cancel')),
          if (!_isWaiting && !showsChoice)
            FilledButton(
              onPressed: _ask,
              child: Text(showsPin ? 'Continue' : 'Try again'),
            ),
        ],
      ),
    );
  }
}
