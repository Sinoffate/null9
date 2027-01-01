import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../certificates/card_order.dart';
import '../own_login/identity_field.dart';
import '../own_login/models.dart';
import '../state/app_model.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../two_factor/models.dart';
import '../two_factor/two_factor_dialogs.dart';
import 'parts.dart';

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
  late final _who = IdentityController(isTied: widget.session.isTied)
    ..addListener(_changed);
  bool _isBusy = false;
  String? _problem;

  Session get _session => widget.session;

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _who.dispose();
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
      _who.heard(error);
      _problem = explain(error);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<void> _delete() => _attempt(
    () => withSecondStep(
      context,
      server: _session.address,
      purpose: CardPurpose.deleteAccount,
      action: (proof) => _session.deleteAccount(_who.identity, proof: proof),
    ),
    (error) => switch (error.problem) {
      ApiProblem.offline || ApiProblem.notNull9 => perhapsDeleted,
      ApiProblem.notFound => 'This server is too old to delete accounts. Ask the person who runs it.',
      _ => error.message,
    },
  );

  Future<void> _handOver(ServerDetails server) async {
    final owner = await showDialog<Member>(
      context: context,
      builder: (_) => _NewOwnerDialog(session: _session, server: server),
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
      aim: LoginAim.giveServer(server.id),
      onAction: (who, proof) =>
          _session.handOver(server.id, owner.id, who, proof: proof),
    );
  }

  Future<void> _deleteServer(ServerDetails server) => _askWhoItIs(
    title: 'Delete ${server.name}?',
    text:
        'This deletes the server with every channel, message and file in it, '
        'for everyone. It cannot be undone.',
    action: 'Delete server',
    purpose: CardPurpose.deleteServer,
    aim: LoginAim.deleteServer(server.id),
    onAction: (who, proof) async {
      try {
        await _session.deleteServer(server.id, who, proof: proof);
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

  /// Does [onAction] once the person showed who they are.
  Future<void> _askWhoItIs({
    required String title,
    required String text,
    required String action,
    required CardPurpose purpose,
    required LoginAim aim,
    required Future<void> Function(Identity who, Proof? proof) onAction,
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
        aim: aim,
        onAction: (who, proof) async {
          await onAction(who, proof);
          if (context.mounted) Navigator.pop(context);
        },
      ),
    );
  }

  static ButtonStyle _dangerous(BuildContext context) => FilledButton.styleFrom(
    backgroundColor: context.palette.leave,
    foregroundColor: context.palette.onLeave,
  );

  Widget _server(ServerDetails server) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      Text(server.name, style: const TextStyle(fontWeight: FontWeight.bold)),
      Wrap(
        spacing: 10,
        runSpacing: 8,
        children: [
          OutlinedButton(
            onPressed: _isBusy ? null : () => _handOver(server),
            child: Text(
              'Hand over',
              semanticsLabel: 'Hand over ${server.name}',
            ),
          ),
          OutlinedButton(
            onPressed: _isBusy ? null : () => _deleteServer(server),
            child: Text(
              'Delete server',
              semanticsLabel: 'Delete ${server.name}',
            ),
          ),
        ],
      ),
    ],
  );

  List<Widget> _form(List<ServerDetails> own) {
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
        ...problem,
        cancel,
      ];
    }
    return [
      // Without onSubmitted, so that Enter can't delete the account.
      IdentityField(
        session: _session,
        controller: _who,
        aim: LoginAim.deleteAccount,
        isEnabled: !_isBusy,
      ),
      ...problem,
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          FilledButton(
            style: _dangerous(context),
            onPressed: _isBusy || !_who.isReady || !_session.knowsOwnServers
                ? null
                : _delete,
            child: Text(_isBusy ? 'Deleting…' : 'Delete my account'),
          ),
          cancel,
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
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

/// Has the person choose who gets their server.
class _NewOwnerDialog extends StatefulWidget {
  const _NewOwnerDialog({required this.session, required this.server});

  final Session session;
  final ServerDetails server;

  @override
  State<_NewOwnerDialog> createState() => _NewOwnerDialogState();
}

class _NewOwnerDialogState extends State<_NewOwnerDialog> {
  final _filter = TextEditingController();
  late Future<List<Member>> _others = _load();
  Member? _picked;

  Future<List<Member>> _load() => widget.session.othersOn(widget.server.id);

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  bool _isWanted(Member member) {
    final wanted = _filter.text.trim().toLowerCase();
    return member.displayName.toLowerCase().contains(wanted) ||
        member.username.contains(wanted);
  }

  Widget _list(List<Member> others) {
    if (others.isEmpty) {
      return const Text(
        'Nobody else is on this server. Invite someone first, or delete it.',
      );
    }
    final shown = others.where(_isWanted).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        LabelledField(
          label: 'Find a member',
          controller: _filter,
          onChanged: (_) => setState(() {}),
        ),
        Expanded(
          child: shown.isEmpty
              ? const Text('Nobody found.')
              : Material(
                  type: MaterialType.transparency,
                  child: RadioGroup<Member>(
                    groupValue: _picked,
                    onChanged: (member) => setState(() => _picked = member),
                    child: ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (_, index) => RadioListTile<Member>(
                        contentPadding: EdgeInsets.zero,
                        value: shown[index],
                        // Two people can have the same name.
                        title: Text(shown[index].displayName),
                        subtitle: Text(shown[index].username),
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Hand over ${widget.server.name}'),
    content: SizedBox(
      width: 420,
      height: 400,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          const Text(
            'The new owner can do everything on the server. You cannot take it '
            'back.',
          ),
          Expanded(
            child: FutureBuilder(
              future: _others,
              builder: (context, answer) => switch (answer) {
                AsyncSnapshot(hasError: true) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    Problem('${answer.error}'),
                    OutlinedButton(
                      onPressed: () => setState(() => _others = _load()),
                      child: const Text('Try again'),
                    ),
                  ],
                ),
                AsyncSnapshot(:final data?) => _list(data),
                _ => const Text('Loading…'),
              },
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _picked == null
            ? null
            : () => Navigator.pop(context, _picked),
        child: const Text('Continue'),
      ),
    ],
  );
}
