import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/call_moderation.dart';
import '../permissions/ranks.dart';
import '../permissions/server_settings.dart';
import '../recording/recording_parts.dart';
import '../recording/recordings.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'parts.dart';
import 'priority_parts.dart';
import '../soundboard/soundboard_scope.dart';
import 'server_dialogs.dart';

/// The channels of [server] under their headings, in the order of the list.
List<(String, List<Channel>)> channelSections(ServerDetails server) {
  List<Channel> of(ChannelKind kind, String? groupId) => [
    for (final channel in server.channels)
      if (channel.kind == kind && channel.groupId == groupId) channel,
  ];
  return [
    ('Voice', of(ChannelKind.voice, null)),
    ('Text', of(ChannelKind.text, null)),
    for (final group in server.groups)
      (
        group.name,
        [...of(ChannelKind.voice, group.id), ...of(ChannelKind.text, group.id)],
      ),
  ];
}

/// The channels of the server on screen, voice first. Groups come last, each
/// under its own name.
class ChannelList extends StatelessWidget {
  const ChannelList({
    super.key,
    required this.session,
    required this.recordings,
    required this.onSelected,
    required this.onShown,
    required this.onThreads,
    required this.onSettings,
    this.onPeople,
    this.isInThreads = false,
    this.showSelection = true,
  });

  final Session session;
  final Recordings recordings;

  /// Called when a channel is clicked, which joins the call in a voice channel.
  final void Function(Channel channel) onSelected;

  /// Called to look at a voice channel without joining its call.
  final void Function(Channel channel) onShown;

  /// Opens the list of followed threads.
  final VoidCallback onThreads;

  /// Opens the settings of the server.
  final VoidCallback onSettings;

  /// Shows who is on the server. Null where another button does that.
  final VoidCallback? onPeople;
  final bool isInThreads;
  final bool showSelection;

  /// Who is in the call in [channel], by name.
  List<(String, String, Caller)> _callersOf(Channel channel) => [
    for (final MapEntry(key: id, value: caller)
        in session.callers(channel.id).entries)
      (id, session.nameOf(id), caller),
  ]..sort((a, b) => a.$2.toLowerCase().compareTo(b.$2.toLowerCase()));

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final server = session.server;
    if (server == null) {
      return Center(
        child: Text(
          session.servers.isEmpty && session.problem == null
              ? ''
              : 'Loading channels…',
          style: TextStyle(color: palette.listMuted),
        ),
      );
    }

    Widget heading(String text) => Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 18, 12, 6),
        child: Text(
          text,
          style: TextStyle(fontSize: 14, color: palette.listMuted),
        ),
      ),
    );
    Widget row(Channel channel) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListenableBuilder(
          listenable: recordings,
          builder: (_, _) => _ChannelRow(
            channel: channel,
            isRecorded:
                session
                    .callers(channel.id)
                    .values
                    .any((caller) => caller.isRecording) ||
                channel.id == session.callChannel?.id && recordings.isRecorded,
            isSelected:
                showSelection &&
                !isInThreads &&
                channel.id == session.channel?.id,
            isInCall: channel.id == session.callChannel?.id,
            isJoining: session.isJoining(channel),
            joins: session.canJoin(channel),
            moves: session.callChannel != null,
            onTap: () => onSelected(channel),
            onShown: () => onShown(channel),
          ),
        ),
        for (final (id, name, caller) in _callersOf(channel))
          if (channel.id == session.callChannel?.id)
            ListenableBuilder(
              listenable: Listenable.merge([session.calls.state, recordings]),
              builder: (_, _) {
                final state = session.calls.state.value;
                return _CallerRow(
                  id: id,
                  name: name,
                  colour: palette.roleOnList(session.colourRoleOf(id)?.color),
                  caller: caller,
                  channel: channel,
                  isQuieter:
                      id != session.account.id &&
                      state.isPriorityHeard &&
                      !caller.isPriority,
                  sound:
                      state.people.any(
                        (person) =>
                            person.userId == id &&
                            person.isPlayingSound &&
                            person.volume > 0,
                      )
                      ? (id == session.account.id
                                ? SoundboardScope.of(context)?.playing?.name
                                : null) ??
                            'Playing a sound'
                      : null,
                  isRecording: caller.isRecording || recordings.isRecording(id),
                  isMissing: state.people.any(
                    (person) =>
                        person.userId == id && recordings.isMissing(person.id),
                  ),
                );
              },
            )
          else
            _CallerRow(
              id: id,
              name: name,
              colour: palette.roleOnList(session.colourRoleOf(id)?.color),
              caller: caller,
              channel: channel,
              isRecording: caller.isRecording,
            ),
      ],
    );

    List<Widget> section(String title, List<Channel> channels) => [
      if (channels.isNotEmpty) heading(title),
      ...channels.map(row),
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
      children: [
        const SizedBox(height: 12),
        ListButton(
          icon: Icons.forum_outlined,
          text: 'Threads',
          label: [
            'Followed threads',
            if (server.mentionedThreads > 0)
              '${server.mentionedThreads} with mentions',
            if (server.unreadThreads > 0) '${server.unreadThreads} unread',
          ].join(', '),
          isBold: isInThreads || server.unreadThreads > 0,
          isSelected: isInThreads,
          colour: isInThreads || server.unreadThreads > 0
              ? palette.listText
              : palette.listMuted,
          trailing: server.mentionedThreads > 0
              ? _Badge(server.mentionedThreads)
              : null,
          onTap: onThreads,
        ),
        if (onPeople case final onPeople?)
          ListButton(
            icon: Icons.people_outline,
            text: 'People',
            label: [
              'People',
              if (session.onlineCount case final count?) '$count online',
            ].join(', '),
            colour: palette.listMuted,
            trailing: switch (session.onlineCount) {
              final count? => Text(
                '$count online',
                style: TextStyle(fontSize: 13, color: palette.listMuted),
              ),
              null => null,
            },
            onTap: onPeople,
          ),
        for (final (title, channels) in channelSections(server))
          ...section(title, channels),
        const SizedBox(height: 18),
        if (session.serverPlaces.isNotEmpty)
          ListButton(
            icon: Icons.settings_outlined,
            text: 'Server settings',
            colour: palette.listMuted,
            onTap: onSettings,
          ),
        if (server.permissions.contains('manage_channels') ||
            server.groups.any(
              (group) => group.permissions.contains('manage_channels'),
            ))
          ListButton(
            icon: Icons.add,
            text: 'Make a channel',
            colour: palette.listMuted,
            onTap: () => showChannelDialog(context, session),
          ),
        if (server.permissions.contains('create_invites'))
          ListButton(
            icon: Icons.person_add_alt,
            text: 'Invite people',
            colour: palette.listMuted,
            onTap: () => showInviteDialog(context, session),
          ),
      ],
    );
  }
}

class _ChannelRow extends StatelessWidget {
  const _ChannelRow({
    required this.channel,
    required this.isSelected,
    required this.isInCall,
    required this.isRecorded,
    required this.isJoining,
    required this.joins,
    required this.moves,
    required this.onTap,
    required this.onShown,
  });

  final Channel channel;
  final bool isSelected;
  final bool isInCall;

  /// Whether anyone in the call records it.
  final bool isRecorded;

  final bool isJoining;

  /// Whether a click joins the call here, and whether that leaves another one.
  final bool joins;
  final bool moves;
  final VoidCallback onTap;
  final VoidCallback onShown;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final stands = isSelected || channel.unread > 0;
    final kind = channel.kind == ChannelKind.voice ? 'voice' : 'text';
    return ListButton(
      icon: channel.kind == ChannelKind.voice
          ? Icons.volume_up_outlined
          : Icons.tag,
      text: channel.name,
      label: [
        '${channel.name}, $kind channel',
        if (isJoining) 'joining' else if (isInCall) 'you are in this call',
        if (isRecorded) 'being recorded',
        if (channel.mentions > 0) '${channel.mentions} mentions',
        if (channel.unread > 0) '${channel.unread} unread',
      ].join(', '),
      isBold: stands,
      isSelected: isSelected,
      colour: stands ? palette.listText : palette.listMuted,
      trailing: channel.mentions > 0
          ? _Badge(channel.mentions)
          : isRecorded && !isJoining
          ? RecordingMark(colour: palette.listDanger)
          : isInCall || isJoining
          ? Text(
              isJoining ? 'Joining…' : "You're here",
              style: TextStyle(fontSize: 13, color: palette.listMuted),
            )
          : null,
      tip: channel.kind == ChannelKind.text
          ? null
          : '${!joins
                ? 'Show'
                : moves
                ? 'Move to'
                : 'Join'} ${channel.name}',
      menu: [if (joins) ('Open without joining', onShown)],
      onTap: onTap,
    );
  }
}

/// Someone in the call in a voice channel.
class _CallerRow extends StatelessWidget {
  const _CallerRow({
    required this.id,
    required this.name,
    required this.colour,
    required this.caller,
    required this.channel,
    this.isQuieter = false,
    this.sound,
    this.isRecording = false,
    this.isMissing = false,
  });

  final String id;
  final String name;

  /// The colour of their role. Null for the usual one.
  final Color? colour;
  final Caller caller;
  final Channel channel;

  /// While a priority speaker talks, on this device.
  final bool isQuieter;

  /// What to say while their soundboard plays.
  final String? sound;
  final bool isRecording;

  /// Whether this device records the call, but not them yet.
  final bool isMissing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isLeaving = caller.isBeingRemoved && CallLimits.isFor(channel);
    Widget sign(IconData icon) =>
        Icon(icon, size: 16, color: palette.listMuted);
    return Semantics(
      container: true,
      label: [
        name,
        'in ${channel.name}',
        if (isRecording) 'recording this call',
        if (isMissing) 'not recorded yet',
        if (caller.isPriority) 'priority speaker',
        if (isQuieter) 'quieter for now',
        if (sound != null) 'playing a sound',
        if (caller.isSharing) 'sharing a screen',
        if (caller.isMuted) 'muted by a moderator',
        if (isLeaving) 'not yet removed',
      ].join(', '),
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(38, 3, 12, 3),
        child: Row(
          spacing: 8,
          children: [
            Avatar(id: id, name: name, size: 22),
            Expanded(
              child: Text(
                isLeaving ? '$name, not yet removed' : name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  color: colour ?? palette.listMuted,
                ),
              ),
            ),
            if (isRecording)
              RecordingMark(colour: palette.listDanger)
            else if (isMissing)
              Text(
                'Not recorded yet',
                style: TextStyle(fontSize: 13, color: palette.listDanger),
              )
            else if (sound case final sound?)
              SoundSign(sound, colour: palette.listAccent, fontSize: 13)
            else if (caller.isPriority)
              PrioritySign('Priority', colour: palette.listAccent, fontSize: 13)
            else if (isQuieter)
              Text(
                'Quieter',
                style: TextStyle(fontSize: 13, color: palette.listMuted),
              ),
            if (caller.isSharing) sign(Icons.screen_share_outlined),
            if (caller.isMuted) sign(Icons.mic_off_outlined),
          ],
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.count);

  final int count;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: palette.accent,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        style: TextStyle(
          color: palette.onAccent,
          fontSize: 13,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

/// A row in the list beside the messages.
class ListButton extends StatelessWidget {
  const ListButton({
    super.key,
    required this.icon,
    required this.text,
    required this.colour,
    required this.onTap,
    this.label,
    this.isBold = false,
    this.isSelected = false,
    this.trailing,
    this.tip,
    this.menu = const [],
  });

  final IconData icon;
  final String text;
  final String? label;
  final Color colour;
  final bool isBold;
  final bool isSelected;
  final Widget? trailing;

  /// What a click does, where the text alone does not say it.
  final String? tip;

  /// What else can be done, behind a right click, a long press, or the menu key.
  final List<(String, VoidCallback)> menu;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (menu.isEmpty) return _row(context, null);
    return MenuAnchor(
      menuChildren: [
        for (final (text, action) in menu)
          MenuItemButton(onPressed: action, child: Text(text)),
      ],
      builder: (context, controller, _) => CallbackShortcuts(
        bindings: {
          for (final key in const [
            SingleActivator(LogicalKeyboardKey.contextMenu),
            SingleActivator(LogicalKeyboardKey.f10, shift: true),
          ])
            key: controller.open,
        },
        child: _row(context, controller),
      ),
    );
  }

  Widget _row(BuildContext context, MenuController? controller) {
    final palette = context.palette;
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    final row = Semantics(
      label: label ?? text,
      hint: tip,
      button: true,
      selected: isSelected,
      excludeSemantics: true,
      onTap: onTap,
      customSemanticsActions: {
        for (final (text, action) in menu)
          CustomSemanticsAction(label: text): action,
      },
      child: Material(
        color: isSelected ? palette.selection : Colors.transparent,
        borderRadius: palette.corners,
        child: InkWell(
          borderRadius: palette.corners,
          onTap: onTap,
          onLongPress: controller?.open,
          onSecondaryTapUp: controller == null
              ? null
              : (details) => controller.open(position: details.localPosition),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: isTouch ? 48 : palette.rowHeight,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                spacing: 8,
                children: [
                  Icon(icon, size: 18, color: palette.listMuted),
                  Expanded(
                    child: Text(
                      text,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        color: colour,
                        fontWeight: isBold ? FontWeight.bold : null,
                      ),
                    ),
                  ),
                  ?trailing,
                ],
              ),
            ),
          ),
        ),
      ),
    );
    // A long press opens the menu.
    return tip == null
        ? row
        : Tooltip(
            message: tip,
            triggerMode: TooltipTriggerMode.manual,
            waitDuration: const Duration(milliseconds: 500),
            excludeFromSemantics: true,
            child: row,
          );
  }
}
