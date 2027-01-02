import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'quote_actions.dart';
import 'quote_card.dart';

/// Shows one quote of the server on screen after the other, in no order.
Future<void> showRandomQuote(
  BuildContext context,
  Session session, {
  required void Function(Message message) onShowMessage,
}) => showDialog<void>(
  context: context,
  builder: (_) => _RandomQuote(
    session: session,
    serverId: session.serverId!,
    onShowMessage: onShowMessage,
  ),
);

class _RandomQuote extends StatefulWidget {
  const _RandomQuote({
    required this.session,
    required this.serverId,
    required this.onShowMessage,
  });

  final Session session;
  final String serverId;
  final void Function(Message message) onShowMessage;

  @override
  State<_RandomQuote> createState() => _RandomQuoteState();
}

class _RandomQuoteState extends State<_RandomQuote> {
  Quote? _quote;
  bool _isBusy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_next());
  }

  Future<void> _next() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      final next = await widget.session.api.randomQuote(
        widget.serverId,
        except: _quote?.id,
      );
      if (next != null) {
        _quote = next;
      } else if (_quote == null) {
        _problem = 'There is no quote here any more.';
      }
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  void _showMessage(String messageId) {
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    unawaited(
      showMessageOf(messenger, widget.session, messageId, widget.onShowMessage),
    );
  }

  @override
  Widget build(BuildContext context) {
    final quote = _quote;
    return AlertDialog(
      scrollable: true,
      title: Row(
        children: [
          Expanded(child: Text('A random quote', style: windowTitle(context))),
          IconButton(
            tooltip: 'Close',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      content: SizedBox(
        width: 540,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 18,
          children: [
            if (quote != null)
              Semantics(
                liveRegion: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 18,
                  children: [
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Icon(
                        Icons.format_quote,
                        size: 36,
                        color: context.palette.accent,
                      ),
                    ),
                    QuoteWords(
                      session: widget.session,
                      quote: quote,
                      scale: 1.5,
                      hasMarks: false,
                    ),
                    QuoteSpeaker(
                      session: widget.session,
                      quote: quote,
                      size: 36,
                    ),
                  ],
                ),
              )
            else if (_problem == null)
              const Text('Looking for one…'),
            if (_problem case final problem?) Problem(problem),
          ],
        ),
      ),
      actionsOverflowButtonSpacing: 8,
      actions: [
        if (quote?.messageId case final messageId?)
          OutlinedButton.icon(
            onPressed: () => _showMessage(messageId),
            icon: const Icon(Icons.chat_bubble_outline),
            label: const Text('Show message'),
          ),
        FilledButton.icon(
          onPressed: _isBusy ? null : () => unawaited(_next()),
          icon: const Icon(Icons.shuffle),
          label: const Text('Another one'),
        ),
      ],
    );
  }
}
