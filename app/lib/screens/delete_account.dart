import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../certificates/card_order.dart';
import '../stand_ins/away_section.dart' show giveBack;
import '../stand_ins/models.dart';
import '../stand_ins/stand_in_parts.dart';
import '../stand_ins/stand_in_words.dart';
import '../state/app_model.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../two_factor/models.dart';
import '../two_factor/two_factor_dialogs.dart';
import 'parts.dart';
import 'pick_member.dart';

/// Says what deleting the account does, and does it once the password is given.
class DeleteAccount extends StatefulWidget {
  const DeleteAccount({
    super.key,
    required this.session,
    required this.onCancel,
  });

  final Session session;
  final VoidCallback onCancel;

  @override
  State<DeleteAccount> createState() => _DeleteAccountState();
}

class _DeleteAccountState extends State<DeleteAccount> {
  final _password = TextEditingController();
  bool _isBusy = false;
  String? _problem;

  Session get _session => widget.session;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _attempt(
    Future<void> Function() action,
    String Function(ApiException error) explain,
  ) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await action();
    } on ApiException catch (error) {
      _problem = explain(error);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<void> _delete() => _attempt(
    () => _session.deleteAccount(_password.text),
    (error) => switch (error.problem) {
      ApiProblem.offline || ApiProblem.notNull9 => perhapsDeleted,
      ApiProblem.notFound => 'This server is too old to delete accounts. Ask the person who runs it.',
      _ => error.message,
    },
  );

  Future<void> _handOver(ServerDetails server) async {
    final owner = await showDialog<Member>(
      context: context,
      builder: (_) => PickMemberDialog(
        session: _session,
        server: server,
        title: 'Hand over ${server.name}',
        text:
            'The new owner can do everything on the server. You cannot take it '
            'back.',
        whenAlone: 'Nobody else is on this server. Invite someone first, or delete it.',
      ),
    );
    if (owner == null || !mounted) return;
    await _askWhoItIs(
      title: 'Hand over ${server.name} to ${owner.displayName}?',
      // Two people can have the same name.
      text:
          '${owner.displayName} (${owner.username}) can then do everything on '
          'the server. You cannot take it back.',
      action: 'Hand over',
      purpose: CardPurpose.giveServer,
      onAction: (password, proof) =>
          _session.handOver(server.id, owner.id, password, proof: proof),
    );
  }

  Future<void> _deleteServer(ServerDetails server) => _askWhoItIs(
    title: 'Delete ${server.name}?',
    text:
        'This deletes the server with every channel, message and file in it, '
        'for everyone. It cannot be undone.',
    action: 'Delete server',
    purpose: CardPurpose.deleteServer,
    onAction: (password, proof) async {
      try {
        await _session.deleteServer(server.id, password, proof: proof);
      } on ApiException catch (error) {
        if (error.problem != ApiProblem.notFound) rethrow;
        throw const ApiException(
          ApiProblem.notFound,
          'This server is too old for that. The person who runs it has to '
          'update it first.',
        );
      }
    },
  );

  /// Does [onAction] once the person gave their password and second step.
  Future<void> _askWhoItIs({
    required String title,
    required String text,
    required String action,
    required CardPurpose purpose,
    required Future<void> Function(String password, Proof? proof) onAction,
  }) async {
    TwoFactorStatus? status;
    await _attempt(
      () async => status = await _session.api.twoFactor(),
      (error) => error.message,
    );
    final known = status;
    if (known == null || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => PasswordAndProof(
        session: _session,
        status: known,
        title: title,
        text: text,
        action: action,
        purpose: purpose,
        onAction: (password, proof) async {
          await onAction(password, proof);
          if (context.mounted) Navigator.pop(context);
        },
      ),
    );
  }

  static ButtonStyle _dangerous(BuildContext context) => FilledButton.styleFrom(
    backgroundColor: context.palette.leave,
    foregroundColor: context.palette.onLeave,
  );

  /// Whoever owned [server] before, if they can still take it back.
  WayBack? _wayBack(ServerDetails server) {
    final way = _session.standIns.wayBackOn(server.id);
    return way?.newOwner.id == _session.account.id ? way : null;
  }

  /// With [way], only the old owner can get it.
  Widget _server(ServerDetails server, {WayBack? way}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      Text(server.name, style: const TextStyle(fontWeight: FontWeight.bold)),
      Wrap(
        spacing: 10,
        runSpacing: 8,
        children: [
          OutlinedButton(
            onPressed: _isBusy
                ? null
                : way == null
                ? () => _handOver(server)
                : () => giveBack(context, _session, way),
            child: Text(
              'Hand over',
              semanticsLabel: 'Hand over ${server.name}',
            ),
          ),
          OutlinedButton(
            onPressed: _isBusy || way != null
                ? null
                : () => _deleteServer(server),
            child: Text(
              'Delete server',
              semanticsLabel: 'Delete ${server.name}',
            ),
          ),
        ],
      ),
      if (way != null) ...[
        Fact(
          Icons.lock_outline,
          'You can delete it ${inDays(way.daysLeft)}. Until then, you can give '
          'it only to ${way.oldOwner.displayName}.',
        ),
        Fact(
          Icons.info_outline,
          'With your account, ${server.name} goes back to '
          '${way.oldOwner.displayName}',
          detail: 'You took it over less than 30 days ago.',
        ),
      ],
    ],
  );

  List<Widget> _form(List<ServerDetails> all) {
    // These go back by themselves, so they are in nobody's way.
    final own = [
      for (final server in all)
        if (_wayBack(server) == null) server,
    ];
    final returning = [
      for (final server in all)
        if (_wayBack(server) case final way?) _server(server, way: way),
    ];
    final cancel = OutlinedButton(
      onPressed: _isBusy ? null : widget.onCancel,
      child: const Text('Cancel'),
    );
    final problem = [if (_problem case final problem?) Problem(problem)];
    if (own.isNotEmpty) {
      return [
        Text(
          own.length == 1
              ? 'You own 1 server. Hand over or delete it first.'
              : 'You own ${own.length} servers. Hand over or delete them first.',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        for (final server in own) _server(server),
        ...returning,
        ...problem,
        cancel,
      ];
    }
    return [
      ...returning,
      for (final way in _session.standIns.all.waysBack)
        if (way.oldOwner.id == _session.account.id)
          Fact(
            Icons.warning_amber_rounded,
            "You can't take ${way.serverName} back after this",
            detail:
                '${way.serverName} stays with ${way.newOwner.displayName} for '
                'good.',
          ),
      // Without onSubmitted, so that Enter can't delete the account.
      LabelledField(
        label: 'Password',
        controller: _password,
        isEnabled: !_isBusy,
        isSecret: true,
        autofillHints: const [AutofillHints.password],
      ),
      ...problem,
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          FilledButton(
            style: _dangerous(context),
            onPressed: _isBusy || !_session.knowsOwnServers ? null : _delete,
            child: Text(_isBusy ? 'Deleting…' : 'Delete my account'),
          ),
          cancel,
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_session, _session.standIns]),
    builder: (context, _) => DefaultTextStyle.merge(
      style: const TextStyle(fontSize: 16, height: 1.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          const PageHeading('Delete your account', takesFocus: true),
          _Said([
            'This deletes your account on ',
            StreamerScope.hidesDetails(context)
                ? 'this server'
                : '${_session.address}',
            ' and in every server there. It cannot be undone.',
          ]),
          const _Said([
            '',
            'What goes:',
            ' your name, your messages, your files and your reactions, for '
                'everyone.',
          ]),
          const _Said([
            '',
            'What stays:',
            ' what other people wrote, even if it mentions you. Where you '
                'wrote in a thread, an empty place stays so the replies still '
                'make sense.',
          ]),
          const Text(
            'The person who runs the server may still have a copy in a backup '
            'for a while.',
          ),
          if (_session.callChannel != null)
            const Text('You will leave the call you are in.'),
          ..._form(_session.ownServers),
        ],
      ),
    ),
  );
}

/// Text with every second part in bold.
class _Said extends StatelessWidget {
  const _Said(this.parts);

  final List<String> parts;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        for (final (index, part) in parts.indexed)
          TextSpan(
            text: part,
            style: index.isOdd
                ? const TextStyle(fontWeight: FontWeight.bold)
                : null,
          ),
      ],
    ),
  );
}
