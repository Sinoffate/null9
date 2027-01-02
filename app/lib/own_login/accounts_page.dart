import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart' show Muted;
import '../screens/parts.dart';
import '../state/session.dart';
import 'login_parts.dart';
import 'models.dart';

/// Whose account is tied to the login service of the server, for the people who run it.
class AccountsPage extends StatefulWidget {
  const AccountsPage({super.key, required this.session});

  final Session session;

  @override
  State<AccountsPage> createState() => _AccountsPageState();
}

class _AccountsPageState extends State<AccountsPage> {
  LoginService? _service;

  /// Null from a server without a login service.
  List<TiedAccount>? _accounts;
  ApiException? _problem;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final api = widget.session.api;
    setState(() => _isLoading = true);
    try {
      _service = (await api.about()).loginService;
      _accounts = await api.tiedAccounts();
      _problem = null;
    } on ApiException catch (error) {
      _problem = error;
    }
    if (mounted) setState(() => _isLoading = false);
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: _content(context),
      ),
    ),
  );

  List<Widget> _content(BuildContext context) {
    if (_isLoading) return const [Text('Loading…')];
    if (_problem case final problem?) {
      return [
        Note(
          text: problem.message,
          action: OutlinedButton(
            onPressed: _load,
            child: const Text('Try again'),
          ),
        ),
      ];
    }
    final accounts = _accounts;
    if (accounts == null) {
      return const [
        Text(
          'Everyone signs in with a Null9 password, because this server has no '
          'login service of its own. Its guide says how to set one up.',
          style: TextStyle(fontSize: 16, height: 1.5),
        ),
      ];
    }
    final name = nameOfLogin(context, _service);
    return [
      Text(
        accounts.isEmpty
            ? 'Nobody has tied their account to $name yet. Everyone signs in '
                  'with a Null9 password.'
            : 'These people sign in at $name. Everyone else has a Null9 '
                  'password.',
        style: const TextStyle(fontSize: 16, height: 1.5),
      ),
      if (accounts.isNotEmpty)
        Column(
          children: [
            for (final account in accounts) ...[
              MergeSemantics(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    spacing: 12,
                    children: [
                      Avatar(id: account.userId, name: account.username),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              account.username,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Muted(
                              account.isResting
                                  ? 'Tied, paused on a device'
                                  : 'Tied since '
                                        '${dayInWords(account.tiedAt.toLocal(), withYear: true)}',
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
            ],
          ],
        ),
      const LoginLine(
        Icons.info_outline,
        'Someone who is removed at your login service can stay in for a while. '
        'Also remove them in Null9 if they have to be out now.',
      ),
    ];
  }
}
