import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../badges/badge_parts.dart';
import '../badges/give_badge.dart';
import '../direct/direct_parts.dart';
import '../friends/friend_actions.dart';
import '../live_alerts/live_follows.dart';
import '../pokes/poke_dialog.dart';
import '../guests/guest_actions.dart';
import '../guests/guest_mark.dart';
import '../profiles/person_picture.dart';
import '../reports/report_window.dart';
import '../screens/menu_parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../whispers/whisper_windows.dart';
import 'call_moderation.dart';
import 'limit_fields.dart';
import 'limits.dart';
import 'models.dart';
import 'names.dart';
import 'navigation.dart';
import 'parts.dart';
import 'place_roles.dart';
import 'protection.dart';
import 'ranks.dart';
import 'timeouts.dart';

/// What can be done about one person, as entries for a menu. Leaves out what the
/// viewer cannot do, so it can be empty.
///
/// [hasHistory] is false on the page of the history itself.
///
/// Give [call] for someone who is in the call in that channel. If that is not on the server on
/// screen, there is nothing, because all of this would be done on the wrong server.
List<Widget> personActions(
  BuildContext context,
  Session session,
  String userId, {
  Channel? call,
  bool hasHistory = true,
}) {
  // A guest can do nothing about anyone but turn them down and compare codes.
  if (session.isGuest) return const [];
  if (session.guestSignOf(userId) != null) {
    return call == null
        ? const []
        : guestActions(context, session, userId, call);
  }
  final server = session.server;
  final member = session.memberOf(userId);
  if (server == null ||
      member == null ||
      call != null && session.channelHere(call.id) == null) {
    return const [];
  }
  final may = server.permissions.contains;
  final isBelow = session.outranks(Subject.person(userId));
  final mayRemove = isBelow && session.mayAct(Act.remove, userId);
  // Only where these entries have a place to lead to.
  final canOpen =
      context.getInheritedWidgetOfExactType<ServerNavigation>() != null;
  return menuGroups([
    directActions(
      context,
      session,
      userId,
      member.displayName,
      username: member.username,
    ),
    friendActions(context, session, userId, member.displayName),
    [
      if (session.mayPoke(userId))
        MenuRow(
          icon: pokeIcon,
          text: 'Poke',
          onPressed: () => unawaited(
            showPokeDialog(
              context,
              session,
              serverId: server.id,
              userId: userId,
              name: member.displayName,
            ),
          ),
        ),
      // The menu of private messages has its own way to do this.
      if (session.readyDirect == null &&
          (session.whisperChoices?.blocked.contains(userId) ?? false))
        MenuRow(
          icon: Icons.lock_open,
          text: 'Unblock pokes and whispers',
          onPressed: () => unawaited(
            keepWhisperChoice(
              context,
              () => session.setWhispersBlocked(userId, blocked: false),
            ),
          ),
        ),
      ...onlyForYou(context, session, userId),
    ],
    [
      if (call != null) ...handActions(context, session, userId, call),
      if (call != null &&
          session.outranksIn(Place.channel(call.id), Subject.person(userId)))
        ...callActions(context, session, userId, call),
    ],
    [
      if (session.mayReport(userId))
        reportRow(
          () => unawaited(
            showReportWindow(
              context,
              session,
              ReportedPerson(userId, call: call),
            ),
          ),
        ),
    ],
    [
      if (hasHistory && canOpen && session.mayOpen(HistoryPlace(userId)))
        MenuRow(
          icon: Icons.history,
          text: 'History',
          onPressed: () => ServerNavigation.of(context)(
            HistoryPlace(userId, name: member.displayName),
          ),
        ),
      if (isBelow &&
          may('turn_off_join_sounds') &&
          (member.joinSound != null || member.isJoinSoundOff))
        MenuRow(
          icon: member.isJoinSoundOff
              ? Icons.music_note_outlined
              : Icons.music_off_outlined,
          text: member.isJoinSoundOff
              ? 'Allow join sound'
              : 'Turn off join sound',
          onPressed: () => attempt(
            context,
            session,
            () => session.api.permissions.setJoinSoundOff(
              server.id,
              userId,
              isOff: !member.isJoinSoundOff,
            ),
          ),
        ),
      if (session.triesLater &&
          isBelow &&
          may('turn_off_banners') &&
          (member.banner != null || member.isBannerOff))
        MenuRow(
          icon: Icons.image_outlined,
          text: member.isBannerOff
              ? 'Turn their banner on again'
              : 'Turn off their banner',
          onPressed: () => unawaited(
            _switchBanner(
              ScaffoldMessenger.of(context),
              session,
              server: server,
              member: member,
              isOff: !member.isBannerOff,
            ),
          ),
        ),
      if (isBelow &&
          may('time_out_members') &&
          session.mayAct(Act.timeOut, userId))
        MenuRow(
          icon: Icons.schedule,
          text: 'Time out',
          onPressed: () => showTimeoutDialog(context, session, userId),
        ),
      if (session.mayChangeRolesOf(userId))
        MenuRow(
          icon: Icons.shield_outlined,
          text: 'Roles',
          onPressed: () => showRolesDialog(context, session, userId),
        ),
      if (session.mayGiveBadges)
        MenuRow(
          icon: badgeIcon,
          text: 'Give a badge…',
          onPressed: () => unawaited(giveBadge(context, session, userId)),
        ),
      if (call != null && session.mayGiveSomeIn(Place.channel(call.id), userId))
        MenuRow(
          icon: Icons.add_moderator_outlined,
          text: 'Give a role in ${call.name}',
          onPressed: () => givePlaceRole(
            context,
            session,
            places: [Place.channel(call.id)],
            userId: userId,
          ),
        ),
      if (canOpen &&
          ServerNavigation.maybeOf(context) != null &&
          session.mayOpen(WhyPlace(userId: userId)))
        MenuRow(
          icon: Icons.help_outline,
          text: 'Why can they do this?',
          onPressed: () =>
              ServerNavigation.of(context)(WhyPlace(userId: userId)),
        ),
    ],
    [
      if (mayRemove && may('kick_members'))
        MenuRow(
          icon: Icons.person_remove_outlined,
          text: 'Remove from ${server.name}',
          isHarmful: true,
          onPressed: () =>
              unawaited(showRemoveDialog(context, session, userId)),
        ),
      if (mayRemove && may('ban_members'))
        MenuRow(
          icon: Icons.block,
          text: 'Ban from ${server.name}',
          isHarmful: true,
          onPressed: () => unawaited(showBanDialog(context, session, userId)),
        ),
    ],
  ]);
}

/// Turns someone's banner off or on again, and offers to undo that.
Future<void> _switchBanner(
  ScaffoldMessengerState messenger,
  Session session, {
  required ServerDetails server,
  required Member member,
  required bool isOff,
}) async {
  final isDone = await attemptWith(
    messenger,
    session,
    () => session.api.permissions.setBannerOff(
      server.id,
      member.id,
      isOff: isOff,
    ),
  );
  if (!isDone) return;
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        "${member.displayName}'s banner is ${isOff ? 'off' : 'on again'} "
        'on ${server.name}.',
      ),
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () => unawaited(
          attemptWith(
            messenger,
            session,
            () => session.api.permissions.setBannerOff(
              server.id,
              member.id,
              isOff: !isOff,
            ),
          ),
        ),
      ),
    ),
  );
}

/// A button with [personActions] behind it, or [child] with them. Without any, it shows
/// [child] alone or nothing.
class PersonMenu extends StatelessWidget {
  const PersonMenu({
    super.key,
    required this.session,
    required this.userId,
    this.call,
    this.before = const [],
    this.controller,
    this.hasHistory = true,
    this.child,
  });

  final Session session;
  final String userId;

  /// The channel of the call that they are shown in.
  final Channel? call;

  /// More entries, above the others.
  final List<Widget> before;

  /// Whether it leads to the history of the person, for those who may see that.
  final bool hasHistory;

  /// Opens the menu in other ways too.
  final MenuController? controller;

  /// Stands in place of the button. Only [controller] opens the menu then.
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final items = menuGroups([
      before,
      personActions(
        context,
        session,
        userId,
        call: call,
        hasHistory: hasHistory,
      ),
    ]);
    if (items.isEmpty) return child ?? const SizedBox.shrink();
    final name = switch (call) {
      final call? => session.nameIn(call.id, userId),
      null => session.nameOf(userId),
    };
    final onlyHere = [
      if (call case final call?)
        for (final role in session.rolesOnlyIn(Place.channel(call.id), userId))
          role.name,
    ];
    return MenuAnchor(
      controller: controller,
      menuChildren: [
        MenuHeading(
          name,
          leading: PersonPicture(id: userId, name: name, size: 22),
          detail: onlyHere.isEmpty
              ? null
              : '${listed(onlyHere)} in ${call!.name}',
        ),
        if (GuestMark.of(session, userId) case final mark?)
          Padding(
            padding: const EdgeInsets.fromLTRB(40, 0, 10, 6),
            child: mark,
          ),
        const MenuLine(),
        ...items,
      ],
      child: child,
      builder: (context, menu, child) =>
          child ??
          IconButton(
            tooltip: 'Options for $name',
            onPressed: () => menu.isOpen ? menu.close() : menu.open(),
            icon: const Icon(Icons.more_horiz),
          ),
    );
  }
}

/// Offers to delete the invites that would bring someone straight back with one
/// of [roleIds]. Shows nothing if there are none.
class _InviteCleaner extends StatefulWidget {
  const _InviteCleaner({
    super.key,
    required this.session,
    required this.roleIds,
  });

  final Session session;
  final Set<String> roleIds;

  @override
  State<_InviteCleaner> createState() => _InviteCleanerState();
}

class _InviteCleanerState extends State<_InviteCleaner> {
  List<Invite> _invites = const [];
  bool _isWanted = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final session = widget.session;
    final may = session.server!.permissions;
    if (!may.contains('create_invites') && !may.contains('manage_invites')) {
      return;
    }
    try {
      final all = await session.api.permissions.invites(session.serverId!);
      if (mounted) setState(() => _invites = all);
    } on ApiException {
      // Only an offer. The action itself still works without it.
    }
  }

  List<Invite> get _found => [
    for (final invite in _invites)
      if (invite.isUsable && widget.roleIds.contains(invite.roleId)) invite,
  ];

  Future<void> clean() async {
    if (!_isWanted) return;
    final session = widget.session;
    for (final invite in _found) {
      await session.api.permissions.deleteInvite(session.serverId!, invite.id);
      _invites = [
        for (final other in _invites)
          if (other != invite) other,
      ];
    }
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    if (found.isEmpty) return const SizedBox.shrink();
    final roles = {
      for (final invite in found) widget.session.roleName(invite.roleId!),
    };
    final isOne = found.length == 1;
    return Material(
      type: MaterialType.transparency,
      child: CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        value: _isWanted,
        title: Text(
          isOne
              ? 'Also delete the invite that gives ${listed(roles)}'
              : 'Also delete ${found.length} invites that give '
                    '${listed(roles)}',
        ),
        subtitle: const Text('They could use one to get the role back.'),
        onChanged: (value) => setState(() => _isWanted = value!),
      ),
    );
  }
}

/// Takes someone out of the server.
Future<void> showRemoveDialog(
  BuildContext context,
  Session session,
  String userId,
) => showDialog<void>(
  context: context,
  builder: (_) => _RemoveDialog(session: session, userId: userId),
);

/// Takes someone out of the server for good.
Future<void> showBanDialog(
  BuildContext context,
  Session session,
  String userId,
) => showDialog<void>(
  context: context,
  builder: (_) => _BanDialog(session: session, userId: userId),
);

class _RemoveDialog extends StatefulWidget {
  const _RemoveDialog({required this.session, required this.userId});

  final Session session;
  final String userId;

  @override
  State<_RemoveDialog> createState() => _RemoveDialogState();
}

class _RemoveDialogState extends State<_RemoveDialog> {
  final _cleaner = GlobalKey<_InviteCleanerState>();
  late final _roleIds = {...?widget.session.memberOf(widget.userId)?.roleIds};

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final server = session.server!;
    final name = session.nameOf(widget.userId);
    return ActionDialog(
      session: session,
      title: 'Remove $name?',
      action: 'Remove',
      isHarmful: true,
      onAction: () async {
        // First, so that they cannot come back with one in between.
        await _cleaner.currentState?.clean();
        await session.api.permissions.removeMember(server.id, widget.userId);
        await session.reload();
      },
      children: [
        Text(
          '$name leaves ${server.name} and any call there now, and loses '
          'their roles. They can come back with an invite.',
          style: const TextStyle(fontSize: 16),
        ),
        _InviteCleaner(key: _cleaner, session: session, roleIds: _roleIds),
      ],
    );
  }
}

class _BanDialog extends StatefulWidget {
  const _BanDialog({required this.session, required this.userId});

  final Session session;
  final String userId;

  @override
  State<_BanDialog> createState() => _BanDialogState();
}

class _BanDialogState extends State<_BanDialog> {
  final _reason = TextEditingController();

  /// Null for good, which someone with a limit can't choose.
  int? _minutes;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final server = session.server!;
    final name = session.nameOf(widget.userId);
    final canEnd = server.limits != null;
    final most = server.limits?[RoleLimit.ban.id];
    final choices = choicesUpTo(RoleLimit.ban.choices, most);
    final minutes = _minutes == null && most == null
        ? null
        : closestTo(_minutes ?? most!, choices);
    return ActionDialog(
      session: session,
      title: 'Ban $name?',
      action: 'Ban',
      isHarmful: true,
      onAction: () async {
        await session.api.permissions.ban(
          server.id,
          widget.userId,
          reason: _reason.text.trim(),
          minutes: minutes,
        );
        await session.reload();
      },
      children: [
        Text(
          '$name leaves ${server.name} and any call there now. Their account '
          'cannot come back until ${minutes == null ? '' : 'the ban ends, or '}'
          'someone undoes the ban, on the People page.',
          style: const TextStyle(fontSize: 16),
        ),
        if (canEnd)
          DropdownButtonFormField<int?>(
            key: ValueKey(most),
            initialValue: minutes,
            decoration: const InputDecoration(labelText: 'For how long'),
            items: [
              if (most == null)
                const DropdownMenuItem(value: null, child: Text('For good')),
              for (final minutes in choices)
                DropdownMenuItem(
                  value: minutes,
                  child: Text(minutesText(minutes)),
                ),
            ],
            onChanged: (minutes) => setState(() => _minutes = minutes),
          ),
        OwnLimitNote(RoleLimit.ban, most),
        LabelledField(
          label: 'Reason, if you want to give one',
          controller: _reason,
        ),
      ],
    );
  }
}

/// Gives someone roles and takes them away.
Future<void> showRolesDialog(
  BuildContext context,
  Session session,
  String userId,
) => showDialog<void>(
  context: context,
  builder: (_) => _RolesDialog(session: session, userId: userId),
);

class _RolesDialog extends StatefulWidget {
  const _RolesDialog({required this.session, required this.userId});

  final Session session;
  final String userId;

  @override
  State<_RolesDialog> createState() => _RolesDialogState();
}

class _RolesDialogState extends State<_RolesDialog> {
  final Map<String, bool> _changes = {};
  final _cleaner = GlobalKey<_InviteCleanerState>();

  bool _has(Role role) =>
      widget.session.memberOf(widget.userId)?.roleIds.contains(role.id) ??
      false;

  /// Why this role can't be given or taken here, if so.
  String? _lock(Role role) {
    final session = widget.session, userId = widget.userId;
    if (!session.outranks(Subject.role(role.id))) {
      return 'Not below your highest role';
    }
    if (_has(role)
        ? session.mayTake(role, userId)
        : session.mayGive(role, userId)) {
      return null;
    }
    return !session.mayGive(role)
        ? 'You may not give this role'
        : userId == session.account.id
        ? 'You may give this to others, but not to yourself'
        : 'You may only take this from people below you';
  }

  Future<void> _save() async {
    final session = widget.session;
    try {
      await _cleaner.currentState?.clean();
      for (final MapEntry(key: roleId, value: isGiven) in {
        ..._changes,
      }.entries) {
        await session.api.permissions.setMemberRole(
          session.serverId!,
          userId: widget.userId,
          roleId: roleId,
          isGiven: isGiven,
        );
        _changes.remove(roleId);
      }
    } finally {
      // Some may have been saved before one was refused.
      await session.reload();
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final roles = [
      for (final role in session.server!.roles)
        if (!role.isEveryone) role,
    ];
    return ActionDialog(
      session: session,
      title: 'Roles for ${session.nameOf(widget.userId)}',
      action: 'Save',
      onAction: _changes.isEmpty ? null : _save,
      children: [
        if (session.server!.knowsPlaceRoles)
          const SectionTitle('Roles in the whole server'),
        Material(
          type: MaterialType.transparency,
          child: Column(
            children: [
              for (final role in roles)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _changes[role.id] ?? _has(role),
                  title: Text(role.name),
                  subtitle: switch (_lock(role)) {
                    final lock? => Text(lock),
                    null => null,
                  },
                  onChanged: _lock(role) == null
                      ? (value) => setState(() {
                          value == _has(role)
                              ? _changes.remove(role.id)
                              : _changes[role.id] = value!;
                        })
                      : null,
                ),
            ],
          ),
        ),
        _InviteCleaner(
          key: _cleaner,
          session: session,
          roleIds: {
            for (final MapEntry(:key, :value) in _changes.entries)
              if (!value) key,
          },
        ),
        if (session.server!.knowsPlaceRoles)
          PlaceRolesOfPerson(session: session, userId: widget.userId),
      ],
    );
  }
}
