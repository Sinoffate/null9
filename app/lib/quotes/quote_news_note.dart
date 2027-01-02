import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../big_screen/pick.dart';
import '../screens/mentions.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'quote_actions.dart';

/// Tells someone that they were quoted, or asks whether they may be.
class QuoteNewsNote extends StatefulWidget {
  const QuoteNewsNote({super.key, required this.session, required this.news});

  final Session session;
  final QuoteNews news;

  @override
  State<QuoteNewsNote> createState() => _QuoteNewsNoteState();
}

class _QuoteNewsNoteState extends State<QuoteNewsNote> {
  bool _isBusy = false;
  String? _problem;

  Session get _session => widget.session;
  QuoteNews get _news => widget.news;

  Future<void> _answer({required bool yes}) async {
    // This note goes away with the answer.
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await _session.quoteBook.answer(_news, yes: yes);
    } on ApiException catch (error) {
      if (!mounted || error.problem == ApiProblem.notFound) {
        messenger.showSnackBar(
          const SnackBar(content: Text('That question has ended.')),
        );
      } else {
        _problem = error.message;
      }
    }
    if (mounted) setState(() => _isBusy = false);
  }

  /// Who sees it.
  String get _readers {
    if (_news.isQuestion) {
      final server = _session.nameOfServer(_news.serverId) ?? 'the server';
      return 'If you say yes, every member of $server can read it.';
    }
    return switch (_session.loadedChannel(_news.channelId ?? '')?.name) {
      final name? => 'People who can see $name can read it.',
      null => 'People who can see its channel can read it.',
    };
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border.all(color: palette.line),
          borderRadius: palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                const Icon(Icons.format_quote, size: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _news.title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        _readers,
                        style: TextStyle(fontSize: 15, color: palette.muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            Container(
              padding: const EdgeInsets.only(left: 12),
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: palette.muted, width: 3),
                ),
              ),
              // Without its formatting, because someone else may have written it.
              child: Text(
                readMentions(_news.body, _session.usernameOf),
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16),
              ),
            ),
            if (_problem case final problem?) Text(problem),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: _news.isQuestion
                  ? [
                      OutlinedButton(
                        onPressed: _isBusy
                            ? null
                            : () => unawaited(_answer(yes: false)),
                        child: const Text('No, thanks'),
                      ),
                      FilledButton(
                        onPressed: _isBusy
                            ? null
                            : () => unawaited(_answer(yes: true)),
                        child: const Text('Yes, add it'),
                      ),
                    ]
                  : [
                      OutlinedButton(
                        onPressed: () => unawaited(
                          takeOutQuote(
                            context,
                            _session,
                            _news.serverId,
                            _news.id,
                            isTyped: false,
                          ),
                        ),
                        child: const Text('Take it out'),
                      ),
                      Careful(
                        child: OutlinedButton(
                          onPressed: () =>
                              unawaited(_session.quoteBook.saw(_news)),
                          child: const Text('Fine'),
                        ),
                      ),
                    ],
            ),
          ],
        ),
      ),
    );
  }
}
