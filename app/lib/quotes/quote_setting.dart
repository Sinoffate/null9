import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../screens/parts.dart';
import '../state/session.dart';

/// Whether others may quote this person, with a switch for each server that has a quote book.
/// Shows nothing if none has.
class QuoteSetting extends StatefulWidget {
  const QuoteSetting({super.key, required this.session});

  final Session session;

  @override
  State<QuoteSetting> createState() => _QuoteSettingState();
}

class _QuoteSettingState extends State<QuoteSetting> {
  /// The server that is being asked.
  String? _busy;
  String? _problem;

  Future<void> _set(String serverId, {required bool allowed}) async {
    setState(() {
      _busy = serverId;
      _problem = null;
    });
    try {
      await widget.session.setQuotable(serverId, allowed: allowed);
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _busy = null);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final servers = widget.session.serversWithQuotes;
      if (servers.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final server in servers)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Others may quote me'),
              subtitle: Text(
                'In ${server.name}. '
                '${server.quotes!.othersMayQuoteMe ? 'If you turn this off, what others typed about you is deleted.' : 'This also took out what others typed.'} '
                'Quotes from your messages stay until you take them out.',
              ),
              value: server.quotes!.othersMayQuoteMe,
              onChanged: _busy == null
                  ? (allowed) => unawaited(_set(server.id, allowed: allowed))
                  : null,
            ),
          if (_problem case final problem?) Problem(problem),
          const SizedBox(height: 28),
        ],
      );
    },
  );
}
