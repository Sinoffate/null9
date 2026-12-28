import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'two_factor_dialogs.dart';

/// The part of the account page about the second step at sign-in.
class TwoFactorSection extends StatefulWidget {
  const TwoFactorSection({super.key, required this.session});

  final Session session;

  @override
  State<TwoFactorSection> createState() => _TwoFactorSectionState();
}

class _TwoFactorSectionState extends State<TwoFactorSection> {
  TwoFactorStatus? _status;
  ApiException? _problem;
  late final StreamSubscription<void> _reconnections;

  @override
  void initState() {
    super.initState();
    _reconnections = widget.session.reconnections.listen((_) => _load());
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_reconnections.cancel());
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final status = await widget.session.api.twoFactor();
      if (!mounted) return;
      setState(() {
        _status = status;
        _problem = null;
      });
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error);
    }
  }

  Future<void> _open(Widget dialog) async {
    await showDialog<void>(
      context: context,
      // A click beside it must not throw away the recovery codes.
      barrierDismissible: false,
      builder: (_) => dialog,
    );
    // Also when it was closed halfway, because an answer may have got lost.
    if (mounted) await _load();
  }

  List<Widget> _on(TwoFactorStatus status) {
    final left = status.recoveryCodesLeft;
    return [
      const Text(
        'On. Signing in takes your password and a code from your '
        'authenticator app.',
      ),
      if (left <= 2)
        Note(
          text: switch (left) {
            0 =>
              'You have no recovery codes left. Make new ones, or you can be '
                  'locked out if you lose your authenticator app.',
            1 => 'You have 1 recovery code left. Make new ones soon.',
            _ => 'You have $left recovery codes left. Make new ones soon.',
          },
        )
      else
        Text('You have $left recovery codes left.'),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          OutlinedButton(
            onPressed: () => _open(NewRecoveryCodes(session: widget.session)),
            child: const Text('New recovery codes'),
          ),
          OutlinedButton(
            onPressed: () => _open(TurnOffTwoFactor(session: widget.session)),
            child: const Text('Turn off two-factor sign-in'),
          ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => DefaultTextStyle.merge(
    style: const TextStyle(fontSize: 16, height: 1.5),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        const PageHeading('Two-factor sign-in (2FA)'),
        ...switch ((_status, _problem)) {
          (_, ApiException(problem: ApiProblem.notFound)) => [
            const Text(
              'This server is too old for it. Ask the person who runs it to '
              'update.',
            ),
          ],
          (null, _?) => [
            Note(
              text: 'Could not reach the server',
              action: OutlinedButton(
                onPressed: _load,
                child: const Text('Try again'),
              ),
            ),
          ],
          (null, null) => [
            Text('Loading…', style: TextStyle(color: context.palette.muted)),
          ],
          (final status?, _) when status.isOn => _on(status),
          (final status?, _) when !status.isAvailable => [
            const Text(
              'This server is not set up for it. Ask the person who runs it.',
            ),
          ],
          _ => [
            const Text(
              'Off. If you turn it on, signing in also takes a code from an '
              'authenticator app, so your password alone is not enough. Any '
              'authenticator app works.',
            ),
            OutlinedButton(
              onPressed: () => _open(TurnOnTwoFactor(session: widget.session)),
              child: const Text('Turn on two-factor sign-in'),
            ),
          ],
        },
      ],
    ),
  );
}
