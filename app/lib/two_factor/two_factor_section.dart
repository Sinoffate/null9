import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'device_proof.dart';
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

  List<Widget> _show(TwoFactorStatus status) {
    final owned = [
      for (final key in status.keys) (ProofDevice.key, key),
      for (final card in status.cards) (ProofDevice.card, card),
    ];
    // A server from before an update still answers for the keys that people have.
    if (!status.isOn &&
        !status.isAvailable &&
        !status.canAddKeys &&
        !status.canAddCards) {
      return const [
        Text('This server is not set up for it. Ask the person who runs it.'),
      ];
    }
    final session = widget.session;
    final kinds = {for (final (device, _) in owned) 'a ${device.label}'};
    final toAdd = [
      if (status.canAddKeys && status.keys.length < _most) ProofDevice.key,
      if (status.canAddCards && status.cards.length < _most) ProofDevice.card,
    ];
    return [
      Text(switch (status) {
        TwoFactorStatus(isOn: true, hasApp: true) when owned.isNotEmpty =>
          'On. Signing in takes your password, and ${kinds.join(' or ')} or a '
              'code from your authenticator app.',
        TwoFactorStatus(isOn: true, hasApp: true) =>
          'On. Signing in takes your password and a code from your '
              'authenticator app.',
        TwoFactorStatus(isOn: true) =>
          'On. Signing in takes your password and ${kinds.join(' or ')}.',
        TwoFactorStatus(canAddKeys: true, canAddCards: true) =>
          'Off. If you turn it on, signing in also takes a code from an '
              'authenticator app, the touch of a security key such as a YubiKey, '
              'or a smart card. Then your password alone is not enough.',
        TwoFactorStatus(canAddKeys: true) =>
          'Off. If you turn it on, signing in also takes a code from an '
              'authenticator app or the touch of a security key, such as a '
              'YubiKey. Then your password alone is not enough.',
        _ =>
          'Off. If you turn it on, signing in also takes a code from an '
              'authenticator app, so your password alone is not enough. Any '
              'authenticator app works.',
      }),
      for (final (device, one) in owned)
        _DeviceRow(
          device: device,
          one: one,
          onRemove: () => _open(
            RemoveDevice(
              session: session,
              status: status,
              device: device,
              one: one,
            ),
          ),
        ),
      if (owned case [(final device, _)])
        Note(
          text: status.hasApp
              ? 'Someone can trick a code out of you, but not a ${device.label}. '
                    'If you add a second one, you can remove the authenticator '
                    'app and still have a spare.'
              : 'You have only one ${device.label}. Add a second one and keep it '
                    'somewhere safe, or you need a recovery code if you lose '
                    'this one.',
        )
      else if (owned.length > 1 && status.hasApp)
        Note(
          text:
              'Someone can trick a code out of you, but not '
              '${kinds.join(' or ')}. You have a spare, so you can remove the '
              'authenticator app.',
        ),
      if (status.isOn) _recoveryCodes(status.recoveryCodesLeft),
      if (status.canAddKeys && !ProofDevice.key.worksHere)
        _hint(
          Platform.isLinux
              ? 'To use a security key on this computer, install libfido2 and '
                    'start Null9 again.'
              : "This version of Windows is too old for security keys.",
        ),
      if (status.canAddCards && !ProofDevice.card.worksHere)
        _hint(
          'To use a smart card on this computer, install OpenSC and start Null9 '
          'again.',
        ),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final device in toAdd)
            if (device.worksHere)
              OutlinedButton(
                onPressed: () => _open(
                  AddDevice(session: session, status: status, device: device),
                ),
                child: Text('Add a ${device.label}'),
              ),
          if (status.isAvailable && !status.hasApp)
            OutlinedButton(
              onPressed: () =>
                  _open(TurnOnTwoFactor(session: session, status: status)),
              child: Text(
                status.isOn || toAdd.isNotEmpty
                    ? 'Add an authenticator app'
                    : 'Turn on two-factor sign-in',
              ),
            ),
          if (status.hasApp && owned.isNotEmpty)
            OutlinedButton(
              onPressed: () => _open(
                RemoveAuthenticatorApp(session: session, status: status),
              ),
              child: const Text('Remove the authenticator app'),
            ),
          if (status.isOn) ...[
            OutlinedButton(
              onPressed: () =>
                  _open(NewRecoveryCodes(session: session, status: status)),
              child: const Text('New recovery codes'),
            ),
            OutlinedButton(
              onPressed: () =>
                  _open(TurnOffTwoFactor(session: session, status: status)),
              child: const Text('Turn off two-factor sign-in'),
            ),
          ],
        ],
      ),
    ];
  }

  /// The server takes no more of each kind.
  static const _most = 10;

  Widget _hint(String text) =>
      Text(text, style: TextStyle(color: context.palette.muted));

  Widget _recoveryCodes(int left) => left > 2
      ? Text('You have $left recovery codes left.')
      : Note(
          text: switch (left) {
            0 =>
              'You have no recovery codes left. Make new ones, or you can be '
                  'locked out if you lose what you sign in with.',
            1 => 'You have 1 recovery code left. Make new ones soon.',
            _ => 'You have $left recovery codes left. Make new ones soon.',
          },
        );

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
          (final status?, _) => _show(status),
        },
      ],
    ),
  );
}

class _DeviceRow extends StatelessWidget {
  const _DeviceRow({
    required this.device,
    required this.one,
    required this.onRemove,
  });

  final ProofDevice device;
  final SecurityKey one;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    String day(DateTime time) => dayInWords(time.toLocal(), withYear: true);
    final used = one.usedAt;
    return Row(
      spacing: 12,
      children: [
        Icon(device.icon),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(one.name),
              Text(
                'Added ${day(one.addedAt)}. '
                '${used == null ? 'Not used yet.' : 'Last used ${day(used)}.'}',
                style: TextStyle(fontSize: 14, color: context.palette.muted),
              ),
            ],
          ),
        ),
        IconButton(
          icon: const Icon(Icons.delete_outline),
          tooltip: 'Remove ${one.name}',
          onPressed: onRemove,
        ),
      ],
    );
  }
}
