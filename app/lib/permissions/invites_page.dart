import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/server_address.dart';
import '../guests/passes.dart';
import '../invites/invite_code.dart';
import '../screens/server_dialogs.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'names.dart';
import 'navigation.dart';
import 'parts.dart';
import 'ranks.dart';
import 'timeouts.dart';

/// Chooses the role that an invite gives. Shows nothing to someone who cannot
/// give any.
class InviteRolePicker extends StatefulWidget {
  const InviteRolePicker({
    super.key,
    required this.session,
    required this.onChanged,
    this.roleId,
  });

  final Session session;
  final ValueChanged<String?> onChanged;

  /// The role that is chosen at first. Null for none.
  final String? roleId;

  @override
  State<InviteRolePicker> createState() => _InviteRolePickerState();
}

class _InviteRolePickerState extends State<InviteRolePicker> {
  late String? _roleId = widget.roleId;

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final server = session.server;
    final roles = [
      for (final role in server?.roles ?? const <Role>[])
        if (session.mayGive(role)) role,
    ];
    if (roles.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      width: 240,
      child: DropdownButtonFormField<String?>(
        initialValue: _roleId,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'They get the role'),
        items: [
          const DropdownMenuItem(value: null, child: Text('None')),
          for (final role in roles)
            DropdownMenuItem(
              value: role.id,
              child: Text(role.name, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (id) {
          setState(() => _roleId = id);
          widget.onChanged(id);
        },
      ),
    );
  }
}

/// The invites that can still be used.
class InvitesPage extends StatefulWidget {
  const InvitesPage({super.key, required this.session});

  final Session session;

  @override
  State<InvitesPage> createState() => _InvitesPageState();
}

class _InvitesPageState extends State<InvitesPage> {
  /// Goes up with each invite made here, because no live update says so.
  int _made = 0;

  Session get _session => widget.session;

  Future<void> _copy(String code) async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(
      ClipboardData(text: '${Invitation(_session.address, code)}'),
    );
    messenger.showSnackBar(const SnackBar(content: Text('Invite copied.')));
  }

  Widget _invite(Invite invite, Future<void> Function() reload) {
    final left = invite.maxUses - invite.uses;
    final by = invite.createdBy;
    return PermissionRow(
      title: [
        invite.uses == 0
            ? 'For ${peopleText(left)}'
            : 'For $left more ${left == 1 ? 'person' : 'people'}',
        if (invite.roleId case final roleId?)
          'gives the role ${_session.roleName(roleId)}',
        if (invite.skipsApproval && _session.knowsNewcomerChecks)
          'lets them straight in',
      ].join(', '),
      detail: [
        if (by != null)
          by == _session.account.id
              ? 'Made by you'
              : 'Made by ${_session.nameOf(by)}',
        'Ends ${momentText(context, invite.expiresAt)}',
        if (invite.code == null)
          invite.skipsApproval && !_session.mayLetIn
              ? 'You cannot copy it, because you may not let people in'
              : 'You cannot copy it, because you could not give its role',
      ].join('. '),
      control: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          if (invite.code case final code?)
            _session.triesLater
                ? OutlinedButton(
                    onPressed: () => showInviteCode(context, _session, code),
                    child: const Text('Show a code'),
                  )
                : OutlinedButton(
                    onPressed: () => _copy(code),
                    child: const Text('Copy'),
                  ),
          OutlinedButton(
            onPressed: () async {
              final isDone = await attempt(
                context,
                _session,
                () => _session.api.permissions.deleteInvite(
                  _session.serverId!,
                  invite.id,
                ),
              );
              if (isDone) await reload();
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final server = _session.server!;
    final mayInvite = server.permissions.contains('create_invites');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20,
      children: [
        if (mayInvite) ...[
          InviteMaker(
            key: ValueKey(server.id),
            session: _session,
            onMade: () => setState(() => _made++),
          ),
          Divider(color: context.palette.line),
          _invites(server),
        ],
        if (OpenPasses.isFor(_session)) ...[
          if (mayInvite) Divider(color: context.palette.line),
          OpenPasses(session: _session),
        ],
      ],
    );
  }

  Widget _invites(ServerDetails server) => Loaded(
    load: () => _session.api.permissions.invites(server.id),
    version: (server.seq, _made),
    builder: (context, invites, reload) {
      final usable = [
        for (final invite in invites)
          if (invite.isUsable) invite,
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (usable.isEmpty)
            const Text(
              'There is no invite that still works.',
              style: TextStyle(fontSize: 16),
            ),
          for (final invite in usable) _invite(invite, reload),
          if (!server.permissions.contains('manage_invites'))
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Muted('You only see invites that you made.'),
            ),
        ],
      );
    },
  );
}
