import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/models.dart';
import '../random_id.dart';
import '../screens/call_places.dart';
import '../screens/menu_parts.dart';
import '../screens/parts.dart' show phoneWidth;
import '../state/session.dart';
import '../state/settings.dart';
import '../streamer_mode/streamer_mode.dart';
import '../tasks/task_fields.dart';
import '../theme/palette.dart';
import 'broken_now.dart';
import 'incident.dart';
import 'incident_parts.dart';
import 'incident_words.dart';
import 'incidents_scope.dart';

/// Has the person say what is broken, and opens the channels for it. [line] is filled in.
Future<void> saySomethingBroke(
  BuildContext context,
  Session session, {
  String line = '',
}) => showCallWindow<void>(
  context,
  _OpenWindow(
    session: session,
    settings: CallPlaces.of(context).settings,
    serverId: session.serverId!,
    line: String.fromCharCodes(line.runes.take(longestLine)),
    onOpened: IncidentsScope.opener(context),
  ),
  closesBeside: false,
);

class _OpenWindow extends StatefulWidget {
  const _OpenWindow({
    required this.session,
    required this.settings,
    required this.serverId,
    required this.line,
    required this.onOpened,
  });

  final Session session;
  final Settings settings;
  final String serverId;
  final String line;

  /// Shows the channel, also in place of a page without one.
  final void Function(Channel channel)? onOpened;

  @override
  State<_OpenWindow> createState() => _OpenWindowState();
}

class _OpenWindowState extends State<_OpenWindow> {
  late final _line = TextEditingController(text: widget.line);

  /// So that no second try opens anything twice.
  final _nonce = randomId();
  late final List<BrokenNow> _open = _session.brokenNow;
  late bool _asks = _open.isNotEmpty;
  late String? _roleId = widget.settings.choice<String>(_lastRole);
  late TaskPerson _person = (
    id: _session.account.id,
    name: _session.account.displayName,
  );
  bool _isBusy = false;
  String? _problem;

  Session get _session => widget.session;
  String get _lastRole => 'incidents.role.${widget.serverId}';

  @override
  void initState() {
    super.initState();
    for (final one in _open) {
      _session.incidents.show(one.text.incident!.id);
    }
  }

  @override
  void dispose() {
    for (final one in _open) {
      _session.incidents.hide(one.text.incident!.id);
    }
    _line.dispose();
    super.dispose();
  }

  List<Role> get _roles =>
      _session.loadedServer(widget.serverId)?.roles ?? const [];

  /// Null if it was deleted since.
  Role? get _role => _roles.where((role) => role.id == _roleId).firstOrNull;

  bool get _isReady =>
      !_isBusy && _line.text.trim().isNotEmpty && _role != null;

  Future<void> _make() async {
    final role = _role;
    if (!_isReady || role == null) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await _session.openIncident(
        widget.serverId,
        line: _line.text.trim(),
        roleId: role.id,
        inCharge: _person!.id,
        nonce: _nonce,
      );
      widget.settings.setChoice(_lastRole, role.id);
      if (!mounted) return;
      Navigator.pop(context);
      if (_session.channel case final channel?) widget.onOpened?.call(channel);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = error.message;
      });
    }
  }

  void _goTo(Channel channel) {
    Navigator.pop(context);
    if (_session.goToChannel(channel.id)) widget.onOpened?.call(channel);
  }

  @override
  Widget build(BuildContext context) =>
      _asks ? _alreadyOpen(context) : _form(context);

  Widget _alreadyOpen(BuildContext context) => CallWindow(
    title: 'Something broke',
    actions: [
      OutlinedButton(
        onPressed: () => setState(() => _asks = false),
        child: const Text('This is something else'),
      ),
    ],
    children: [
      ListenableBuilder(
        listenable: _session.incidents,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            for (final (text: channel, voice: _) in _open)
              StateCard(
                icon: Icons.info_outline,
                title:
                    '${StreamerScope.safeText(context, channel.topic)} is open '
                    'already',
                text: _whoOpened(channel.incident!),
                actions: [
                  FilledButton(
                    onPressed: () => _goTo(channel),
                    child: const Text('Go there'),
                  ),
                ],
              ),
          ],
        ),
      ),
    ],
  );

  String _whoOpened(Incident incident) {
    final by = _session.incidents
        .of(incident.id)
        ?.entries
        .where((entry) => entry.kind == EntryKind.opened)
        .firstOrNull
        ?.addedByName;
    final ago = howLong(DateTime.now().difference(incident.beganAt));
    return by == null ? 'It was opened $ago ago.' : '$by opened it $ago ago.';
  }

  Widget _form(BuildContext context) {
    final muted = context.palette.muted;
    final isPhone = MediaQuery.sizeOf(context).width < phoneWidth;
    return CallWindow(
      title: 'Something broke',
      actions: [
        OutlinedButton(
          onPressed: _isBusy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _isReady ? () => unawaited(_make()) : null,
          child: Text(isPhone ? 'Open them' : 'Open the channels'),
        ),
      ],
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const FieldLabel('What is wrong?'),
            Semantics(
              label: 'What is wrong?',
              child: TextField(
                controller: _line,
                autofocus: true,
                enabled: !_isBusy,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.done,
                inputFormatters: [
                  FilteringTextInputFormatter.singleLineFormatter,
                  const TaskLimit(longestLine),
                ],
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => unawaited(_make()),
              ),
            ),
            const FieldLabel('Who should know?'),
            RoleField(
              session: _session,
              roles: _roles,
              role: _role,
              onChosen: _isBusy
                  ? null
                  : (role) => setState(() => _roleId = role.id),
            ),
            const FieldLabel('Who is in charge?'),
            PersonField(
              session: _session,
              channel: null,
              person: _person,
              label: 'Who is in charge?',
              allowsNobody: false,
              onChosen: _isBusy
                  ? null
                  : (person) => setState(() => _person = person),
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                Icon(Icons.info_outline, size: 18, color: muted),
                Expanded(
                  child: Text(
                    'This makes a text channel and a voice channel. Everyone who '
                    'has the role you pick can see them, and is told once.',
                    style: TextStyle(fontSize: 15, height: 1.4, color: muted),
                  ),
                ),
              ],
            ),
            if (_problem case final problem?)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: StateCard(
                  icon: brokenIcon,
                  title: 'The channels were not made',
                  text: problem,
                  isLive: true,
                  actions: [
                    FilledButton(
                      onPressed: _isReady ? () => unawaited(_make()) : null,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Asks for one of the roles of a server.
class RoleField extends StatelessWidget {
  const RoleField({
    super.key,
    required this.session,
    required this.roles,
    required this.role,
    required this.onChosen,
  });

  final Session session;

  final List<Role> roles;
  final Role? role;
  final ValueChanged<Role>? onChosen;

  String _named(Role role) {
    final isForAll = role.isEveryone;
    final count = session.members
        .where((member) => isForAll || member.roleIds.contains(role.id))
        .length;
    final name = isForAll ? 'Everyone' : role.name;
    return '$name, $count ${count == 1 ? 'person' : 'people'}';
  }

  @override
  Widget build(BuildContext context) => FieldMenu(
    label: 'Who should know?',
    value: switch (role) {
      final role? => _named(role),
      null => 'Pick a role',
    },
    isEnabled: onChosen != null,
    children: [
      for (final role in roles)
        MenuRow(
          icon: Icons.shield_outlined,
          text: _named(role),
          onPressed: () => onChosen?.call(role),
        ),
    ],
  );
}
