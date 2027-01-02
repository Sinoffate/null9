import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../api/server_address.dart';
import '../call/voice_sound.dart';
import '../guests/models.dart';
import '../guests/passes.dart';
import '../invites/invite_code.dart';
import '../move_in/move_in_page.dart';
import '../permissions/channel_access.dart';
import '../permissions/invites_page.dart';
import '../permissions/limits.dart';
import '../permissions/navigation.dart';
import '../permissions/parts.dart' show problemText;
import '../ready_made/make_server_page.dart';
import '../state/session.dart';
import '../streamer_mode/covered.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'call_places.dart';
import 'parts.dart';
import 'temporary_channel.dart';

/// Opens on a guest pass for [guestIn], if there is one.
Future<void> showInviteDialog(
  BuildContext context,
  Session session, {
  Channel? guestIn,
}) {
  final open = ServerNavigation.maybeOf(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final dialog = _InviteDialog(
    session: session,
    guestIn: guestIn,
    onShowOpen: open == null
        ? null
        : () {
            navigator.pop();
            open(const InvitesPlace());
          },
  );
  // On a phone it stands above the buttons of the call, like all that a call leads to.
  return CallPlaces.maybeOf(context) == null
      ? showDialog<void>(context: context, builder: (_) => dialog)
      : showCallWindow(context, dialog);
}

class _InviteDialog extends StatefulWidget {
  const _InviteDialog({required this.session, this.guestIn, this.onShowOpen});

  final Session session;
  final Channel? guestIn;
  final VoidCallback? onShowOpen;

  @override
  State<_InviteDialog> createState() => _InviteDialogState();
}

class _InviteDialogState extends State<_InviteDialog> {
  /// What the person may do as the window opens.
  late final bool _maySendInvites =
      widget.session.server?.permissions.contains('create_invites') ?? false;
  late final bool _mayInviteGuests =
      widget.session.channelsForGuests.isNotEmpty;
  late bool _isGuest =
      _mayInviteGuests && (widget.guestIn != null || !_maySendInvites);

  Widget _kinds(BuildContext context) => RadioGroup<bool>(
    groupValue: _isGuest,
    onChanged: (isGuest) => setState(() => _isGuest = isGuest!),
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        children: [
          for (final (isGuest, title, detail) in [
            (
              false,
              'To ${widget.session.server?.name ?? 'the server'}',
              'They make an account and stay',
            ),
            (
              true,
              'To one call, as a guest',
              'For an evening, without an account',
            ),
          ])
            RadioListTile<bool>(
              contentPadding: EdgeInsets.zero,
              value: isGuest,
              title: Text(title),
              subtitle: Text(detail),
            ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    void close() => Navigator.pop(context);
    final kinds = [if (_mayInviteGuests && _maySendInvites) _kinds(context)];
    final title = _isGuest ? 'Invite a guest' : 'Invite people';
    final content = _isGuest
        ? PassMaker(
            session: widget.session,
            channel: widget.guestIn,
            above: kinds,
            onCancel: close,
            onShowOpen: widget.onShowOpen,
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16,
            children: [
              ...kinds,
              InviteMaker(session: widget.session),
            ],
          );
    if (MediaQuery.sizeOf(context).width < phoneWidth &&
        _mayInviteGuests &&
        CallPlaces.maybeOf(context) != null) {
      return CallWindow(title: title, children: [content]);
    }
    return AlertDialog(
      title: Text(title),
      scrollable: true,
      content: SizedBox(width: 520, child: content),
      actions: [
        if (!_isGuest) TextButton(onPressed: close, child: const Text('Close')),
      ],
    );
  }
}

/// Makes an invite to the server on screen.
class InviteMaker extends StatefulWidget {
  const InviteMaker({
    super.key,
    required this.session,
    this.onMade,
    this.roleId,
  });

  final Session session;
  final VoidCallback? onMade;

  /// The role that an invite gives at first. Null for none.
  final String? roleId;

  @override
  State<InviteMaker> createState() => _InviteMakerState();
}

class _InviteMakerState extends State<InviteMaker> {
  int _people = 1;
  late int _hours = widget.session.triesLater ? 24 : 7 * 24;
  late String? _roleId = widget.roleId;
  bool _skipsApproval = false;
  bool _isBusy = false;
  String? _invite;

  /// The code of [_invite], once it is shown as a picture too.
  String? _code;
  String? _problem;

  Future<void> _make() async {
    setState(() {
      _isBusy = true;
      _problem = _invite = _code = null;
    });
    try {
      final session = widget.session;
      final code = await session.api.createInvite(
        session.serverId!,
        maxUses: _closest(RoleLimit.inviteUses, _people),
        expiresInHours: _closest(RoleLimit.inviteLife, _hours),
        roleId: _roleId,
        skipsApproval: _maySkip && _skipsApproval,
      );
      _invite = '${Invitation(session.address, code)}';
      if (session.triesLater) _code = code;
      widget.onMade?.call();
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  /// Whether an invite can let people in without a moderator, who would be this person too.
  bool get _maySkip =>
      widget.session.mayLetIn &&
      widget.session.server!.newcomerChecks!.needsApproval;

  int? _most(RoleLimit limit) => widget.session.server?.limits?[limit.id];

  List<int> _choices(RoleLimit limit) => choicesUpTo(
    limit == RoleLimit.inviteLife ? const [24, 7 * 24, 30 * 24] : limit.choices,
    _most(limit),
  );

  int _closest(RoleLimit limit, int wanted) =>
      closestTo(wanted, _choices(limit));

  Widget _choice(
    String label,
    RoleLimit limit,
    int wanted,
    void Function(int) onChanged,
  ) => SizedBox(
    width: 240,
    child: DropdownButtonFormField<int>(
      // What someone may choose can change while this is open.
      key: ValueKey(_most(limit)),
      initialValue: _closest(limit, wanted),
      decoration: InputDecoration(
        labelText: label,
        helperText: switch (_most(limit)) {
          final most? => 'Your roles allow ${limit.inWords(most)} at most',
          null => null,
        },
        helperMaxLines: 2,
      ),
      items: [
        for (final value in _choices(limit))
          DropdownMenuItem(value: value, child: Text(limit.inWords(value))),
      ],
      onChanged: (picked) => setState(() => onChanged(picked!)),
    ),
  );

  @override
  Widget build(BuildContext context) => switch (_code) {
    final code? => InviteCode(
      key: ValueKey(code),
      session: widget.session,
      code: code,
      onAnother: () => setState(() => _invite = _code = null),
    ),
    null => _form(context),
  };

  Widget _form(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 16,
    children: [
      Wrap(
        spacing: 16,
        runSpacing: 16,
        children: [
          _choice(
            'Invite works for',
            RoleLimit.inviteUses,
            _people,
            (people) => _people = people,
          ),
          _choice(
            'Invite ends after',
            RoleLimit.inviteLife,
            _hours,
            (hours) => _hours = hours,
          ),
          InviteRolePicker(
            session: widget.session,
            roleId: widget.roleId,
            onChanged: (roleId) => _roleId = roleId,
          ),
        ],
      ),
      if (_maySkip)
        Material(
          type: MaterialType.transparency,
          child: CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Let them straight in'),
            subtitle: const Text(
              'They skip the waiting, because you may let people in. They still '
              'accept the rules.',
            ),
            value: _skipsApproval,
            onChanged: _isBusy
                ? null
                : (skips) => setState(() => _skipsApproval = skips!),
          ),
        ),
      if (_problem case final problem?) Problem(problem),
      if (_invite case final invite?) ...[
        Covered(
          what: 'Your invite',
          child: SelectableText(
            invite,
            key: ValueKey(invite),
            style: const TextStyle(fontFamily: Palette.codeFont, fontSize: 16),
          ),
        ),
        Text(
          'Anyone who has this can join, so send it only to those you mean.',
          style: TextStyle(color: context.palette.muted),
        ),
      ],
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          if (_invite case final invite?)
            FilledButton(
              onPressed: () async {
                final messenger = ScaffoldMessenger.maybeOf(context);
                await Clipboard.setData(ClipboardData(text: invite));
                messenger?.showSnackBar(
                  const SnackBar(content: Text('Invite copied.')),
                );
              },
              child: const Text('Copy invite'),
            ),
          if (_invite == null)
            FilledButton(
              onPressed: _isBusy ? null : _make,
              child: const Text('Make invite'),
            )
          else
            OutlinedButton(
              onPressed: _isBusy ? null : _make,
              child: const Text('Make another'),
            ),
        ],
      ),
    ],
  );
}

Future<void> showAddServerDialog(
  BuildContext context,
  Session session, {
  void Function(GuestLink pass)? onPass,
}) => showCallWindow<void>(
  context,
  Builder(
    builder: (context) => AlertDialog(
      title: const Text('Add a server'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: ServerAdder(
          session: session,
          onDone: () => Navigator.pop(context),
          onPass: session.triesLater ? onPass : null,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  ),
);

/// Joins another server with an invite, or makes one.
class ServerAdder extends StatefulWidget {
  const ServerAdder({
    super.key,
    required this.session,
    this.onDone,
    this.onPass,
  });

  final Session session;
  final VoidCallback? onDone;

  /// Takes the link of a guest pass. Null where nothing about guests shows.
  final void Function(GuestLink pass)? onPass;

  @override
  State<ServerAdder> createState() => _ServerAdderState();
}

class _ServerAdderState extends State<ServerAdder> {
  final _invite = TextEditingController();
  final _name = TextEditingController();
  bool _isBusy = false;
  String? _problem;

  @override
  void dispose() {
    _invite.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _do(Future<void> Function() action) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await action();
      if (mounted) widget.onDone?.call();
    } on FormatException catch (error) {
      _problem = error.message;
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<void> _join() => _do(() async {
    if (widget.onPass case final onPass?) {
      if (GuestLink.read(_invite.text.trim()) case final pass?) {
        return onPass(pass);
      }
    }
    final invite = Invitation.parse(_invite.text);
    if (invite.address != widget.session.address) {
      throw FormatException(
        StreamerScope.hidesDetails(context)
            ? 'That invite is for another address. Sign out to join it.'
            : 'That invite is for ${invite.address}. Sign out to join it.',
      );
    }
    await widget.session.acceptInvite(invite.code);
  });

  void _moveIn() {
    unawaited(
      showMoveIn(
        context,
        widget.session,
        toNewServer: true,
        replaces: widget.onDone != null,
      ),
    );
  }

  void _makeReady() {
    unawaited(
      showMakeServer(context, widget.session, replaces: widget.onDone != null),
    );
  }

  Future<void> _make() => _do(() async {
    final name = _name.text.trim();
    if (name.isEmpty) throw const FormatException('Give the server a name.');
    await widget.session.createServer(name);
  });

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 16,
    children: [
      LabelledField(
        label: 'Invite',
        hint: 'voice.example.org#code',
        controller: _invite,
        isSecret: StreamerScope.hidesDetails(context),
        isEnabled: !_isBusy,
        onSubmitted: _join,
      ),
      FilledButton(
        onPressed: _isBusy ? null : _join,
        child: const Text('Use invite'),
      ),
      if (widget.session.account.isAdmin) ...[
        if (widget.session.triesLater && widget.session.account.knowsReadyMade)
          OutlinedButton(
            onPressed: _isBusy ? null : _makeReady,
            child: const Text('Make a server'),
          )
        else ...[
          LabelledField(
            label: 'Name of a new server',
            controller: _name,
            isEnabled: !_isBusy,
            onSubmitted: _make,
          ),
          OutlinedButton(
            onPressed: _isBusy ? null : _make,
            child: const Text('Make server'),
          ),
        ],
        if (widget.session.triesLater && widget.session.account.knowsMovingIn)
          TextButton.icon(
            onPressed: _isBusy ? null : _moveIn,
            icon: const Icon(Icons.sync),
            label: const Text('Move in from Discord or TeamSpeak'),
          ),
      ],
      if (_problem case final problem?) Problem(problem),
    ],
  );
}

/// Makes a channel of any kind that this person may make. Starts with [kind], and in the
/// group [groupId] or else where this person may make channels. [onOpen] shows a temporary
/// one that they go to.
Future<void> showChannelDialog(
  BuildContext context,
  Session session, {
  required ValueChanged<Channel> onOpen,
  ChannelKind kind = ChannelKind.voice,
  String? groupId,
}) => showDialog<void>(
  context: context,
  builder: (_) =>
      _ChannelDialog(session, kind: kind, groupId: groupId, onOpen: onOpen),
);

class _ChannelDialog extends StatefulWidget {
  const _ChannelDialog(
    this.session, {
    required this.kind,
    required this.groupId,
    required this.onOpen,
  });

  final Session session;
  final ChannelKind kind;
  final String? groupId;
  final ValueChanged<Channel> onOpen;

  @override
  State<_ChannelDialog> createState() => _ChannelDialogState();
}

class _ChannelDialogState extends State<_ChannelDialog> {
  final _name = TextEditingController();
  late ChannelKind _kind = widget.kind;
  bool _isTemporary = false;
  VoiceSound _sound = const VoiceSound();
  late ChannelAccess _access = widget.groupId == null
      ? ChannelAccess.first(widget.session)
      : ChannelAccess(groupId: widget.groupId);
  late final TemporaryChoices? _temporary = TemporaryChoices.first(
    widget.session,
    groupId: widget.groupId,
  );
  bool _isBusy = false;
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _make() async {
    if (_isBusy) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      return setState(() => _problem = 'Give the channel a name.');
    }
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      final session = widget.session;
      if (_isTemporary) {
        await _temporary!.make(
          session,
          name,
          onMade: () {
            if (mounted) Navigator.pop(context);
          },
          onOpen: widget.onOpen,
        );
        return;
      }
      final first = await _access.firstOverrides(session, _kind);
      await session.createChannel(
        name,
        _kind,
        groupId: _access.groupId,
        overrides: first.overrides,
        addsToGroup: first.addsToGroup,
        sound: _kind == ChannelKind.voice ? _sound : null,
      );
      if (mounted) Navigator.pop(context);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = problemText(widget.session, error);
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Make a channel'),
    scrollable: true,
    content: SizedBox(
      width: 460,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Material(
            type: MaterialType.transparency,
            child: RadioGroup<({ChannelKind kind, bool isTemporary})>(
              groupValue: (kind: _kind, isTemporary: _isTemporary),
              onChanged: (choice) => setState(() {
                _isTemporary = choice!.isTemporary;
                _kind = choice.kind;
                _access = _access.inGroup(
                  widget.session,
                  _access.groupId,
                  _kind,
                );
              }),
              child: Column(
                children: [
                  const RadioListTile(
                    contentPadding: EdgeInsets.zero,
                    value: (kind: ChannelKind.voice, isTemporary: false),
                    secondary: Icon(Icons.volume_up_outlined),
                    title: Text('Voice'),
                    subtitle: Text('Talk and share screens'),
                  ),
                  const RadioListTile(
                    contentPadding: EdgeInsets.zero,
                    value: (kind: ChannelKind.text, isTemporary: false),
                    secondary: Icon(Icons.tag),
                    title: Text('Text'),
                    subtitle: Text('Messages and threads'),
                  ),
                  if (_temporary != null)
                    const RadioListTile(
                      contentPadding: EdgeInsets.zero,
                      value: (kind: ChannelKind.voice, isTemporary: true),
                      secondary: Icon(Icons.schedule),
                      title: Text('Temporary voice'),
                      subtitle: Text(
                        'Goes away 5 minutes after the last person leaves',
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (!_isTemporary)
            Text(
              'A channel cannot change between voice and text later.',
              style: TextStyle(color: context.palette.muted),
            ),
          LabelledField(
            label: 'Channel name',
            hint: 'For example, Lounge',
            controller: _name,
            isEnabled: !_isBusy,
            autofocus: true,
            onSubmitted: _make,
          ),
          if (_isTemporary)
            TemporaryChoicesPicker(
              session: widget.session,
              choices: _temporary!,
              hasGroups: true,
            )
          else ...[
            ChannelGroupPicker(
              session: widget.session,
              groupId: _access.groupId,
              onChanged: (id) => setState(
                () => _access = _access.inGroup(widget.session, id, _kind),
              ),
            ),
            AdvancedChannelSettings(
              session: widget.session,
              kind: _kind,
              value: _access,
              onChanged: (access) => setState(() => _access = access),
              sound: _sound,
              onSoundChanged: (sound) => setState(() => _sound = sound),
            ),
          ],
          if (_problem case final problem?) Problem(problem),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _isBusy ? null : _make,
        child: const Text('Make channel'),
      ),
    ],
  );
}
