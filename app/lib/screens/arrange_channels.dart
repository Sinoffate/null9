import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/confirm_change.dart';
import '../permissions/models.dart';
import '../permissions/parts.dart';
import '../permissions/place_dialogs.dart';
import '../permissions/ranks.dart';
import '../state/session.dart';

/// Where something that is dragged would land, and where the list shows that.
///
/// An item of the list is the [Place] of a channel or of a group's heading, or the
/// [ChannelKind] of a heading above channels outside every group.
@immutable
class DropSpot {
  const DropSpot({
    required this.groupId,
    required this.after,
    required this.item,
    required this.isBelow,
  });

  /// The group that a channel would be in. Null for a dragged group too.
  final String? groupId;

  /// The channel or group it would come right after. Null: first.
  final String? after;

  /// The line is above or below this item.
  final Object item;
  final bool isBelow;

  @override
  bool operator ==(Object other) =>
      other is DropSpot &&
      other.groupId == groupId &&
      other.after == after &&
      other.item == item &&
      other.isBelow == isBelow;

  @override
  int get hashCode => Object.hash(groupId, after, item, isBelow);
}

/// The channels that people can put in order: those of one [kind] in a group, or outside
/// every group. Temporary ones always come after them.
List<Channel> _together(
  ServerDetails server,
  ChannelKind kind,
  String? groupId,
) => [
  for (final channel in _shown(server, kind, groupId))
    if (channel.temporary == null) channel,
];

/// The same with the temporary ones.
List<Channel> _shown(ServerDetails server, ChannelKind kind, String? groupId) =>
    [
      for (final channel in server.channels)
        if (channel.kind == kind && channel.groupId == groupId) channel,
    ];

/// Where [dragged] would go when it is dropped on [item], in its lower half or not. Null
/// where it cannot go, or where it already is.
DropSpot? dropSpot(
  ServerDetails server,
  Place dragged,
  Object item, {
  required bool isLower,
}) {
  if (item == dragged) return null;
  Channel? channelOf(String id) =>
      server.channels.where((channel) => channel.id == id).firstOrNull;
  final over = item is Place && !item.isGroup ? channelOf(item.id) : null;
  final groupId =
      over?.groupId ?? (item is Place && item.isGroup ? item.id : null);
  if (dragged.isGroup) {
    return _groupSpot(server, dragged.id, groupId, over, isLower);
  }
  final channel = channelOf(dragged.id);
  return channel == null
      ? null
      : _channelSpot(server, channel, groupId, over, isLower);
}

DropSpot? _channelSpot(
  ServerDetails server,
  Channel channel,
  String? groupId,
  Channel? over,
  bool isLower,
) {
  final group = server.groups.where((group) => group.id == groupId).firstOrNull;
  if (groupId != null &&
      groupId != channel.groupId &&
      !(group?.permissions.contains('manage_channels') ?? false)) {
    return null;
  }
  final all = _together(server, channel.kind, groupId);
  final others = [
    for (final other in all)
      if (other.id != channel.id) other,
  ];
  // Voice channels stay before text channels, and before temporary ones.
  final index = over == null
      ? 0
      : over.kind == channel.kind && over.temporary == null
      ? others.indexWhere((other) => other.id == over.id) + (isLower ? 1 : 0)
      : channel.kind == ChannelKind.voice
      ? others.length
      : 0;
  if (all.indexWhere((other) => other.id == channel.id) == index) return null;
  final Object item;
  if (index > 0) {
    item = Place.channel(others[index - 1].id);
  } else if (others.isNotEmpty) {
    item = Place.channel(others.first.id);
  } else {
    final voice = groupId == null || channel.kind == ChannelKind.voice
        ? null
        : _shown(server, ChannelKind.voice, groupId).lastOrNull;
    item = voice != null
        ? Place.channel(voice.id)
        : groupId != null
        ? Place.group(groupId)
        : channel.kind;
  }
  return DropSpot(
    groupId: groupId,
    after: index == 0 ? null : others[index - 1].id,
    item: item,
    isBelow: index > 0 || others.isEmpty,
  );
}

DropSpot? _groupSpot(
  ServerDetails server,
  String draggedId,
  String? groupId,
  Channel? over,
  bool isLower,
) {
  if (groupId == draggedId) return null;
  List<Object> itemsOf(String groupId) => [
    Place.group(groupId),
    for (final kind in [ChannelKind.voice, ChannelKind.text])
      for (final channel in _shown(server, kind, groupId))
        Place.channel(channel.id),
  ];
  final ids = [for (final group in server.groups) group.id];
  final others = [
    for (final id in ids)
      if (id != draggedId) id,
  ];
  var index = 0;
  if (groupId != null) {
    // A group is one thing here, so its upper half counts as before it.
    final items = itemsOf(groupId);
    final at = over == null ? 0 : items.indexOf(Place.channel(over.id));
    index =
        others.indexOf(groupId) +
        (at + (isLower ? 0.5 : 0) >= items.length / 2 ? 1 : 0);
  }
  if (others.isEmpty || ids.indexOf(draggedId) == index) return null;
  return DropSpot(
    groupId: null,
    after: index == 0 ? null : others[index - 1],
    item: index == 0
        ? Place.group(others.first)
        : itemsOf(others[index - 1]).last,
    isBelow: index > 0,
  );
}

/// One step up or down for a channel or group. Null when there is no room for it.
({String? id})? stepAfter(
  ServerDetails server,
  Place place, {
  required bool isUp,
}) {
  final List<String> ids;
  if (place.isGroup) {
    ids = [for (final group in server.groups) group.id];
  } else {
    final channel = server.channels
        .where((channel) => channel.id == place.id)
        .firstOrNull;
    if (channel == null) return null;
    ids = [
      for (final other in _together(server, channel.kind, channel.groupId))
        other.id,
    ];
  }
  final from = ids.indexOf(place.id);
  final to = isUp ? from - 1 : from + 1;
  if (from < 0 || to < 0 || to >= ids.length) return null;
  ids.removeAt(from);
  return (id: to == 0 ? null : ids[to - 1]);
}

/// Puts a channel or group in its new place, and offers to undo that.
class Arranger {
  /// Asks questions above [context], which has to outlast the rows of the list.
  Arranger(this.context, this.session)
    : _messenger = ScaffoldMessenger.of(context);

  final BuildContext context;
  final Session session;
  final ScaffoldMessengerState _messenger;

  Future<void> put(
    Place place, {
    required String? groupId,
    required String? after,
  }) async {
    if (place.isGroup) return _putGroup(place, after);
    final channel = session.channelOf(place.id);
    if (channel == null) return;
    final before = session.server!;
    ChannelChange? done;
    var isSame = false;
    await _try(() async {
      final api = session.api.permissions;
      final group = session.groupOf(groupId);
      final ChannelChange change;
      if (groupId == channel.groupId) {
        change = ChannelChange(after: (id: after));
      } else if (group == null || !mayFollow(channel, group)) {
        change = ChannelChange.move(groupId, after: (id: after));
      } else {
        final follow = ChannelChange.move(
          groupId,
          after: (id: after),
          followsGroup: true,
        );
        isSame = await _haveSamePermissions(channel, group);
        final effect = await api.tryChannel(channel.id, follow);
        if (isSame && effect.people.isEmpty) {
          await api.saveChannel(channel.id, follow, check: effect.check);
          done = follow;
        } else if (context.mounted) {
          await showDialog<bool>(
            context: context,
            builder: (_) => _MoveQuestion(
              session: session,
              channel: channel,
              group: group,
              effect: effect,
              keep: ChannelChange.move(groupId, after: (id: after)),
              follow: follow,
              onSaved: (change) => done = change,
            ),
          );
        }
        return;
      }
      await api.saveChannel(channel.id, change);
      done = change;
    });
    if (done case final done?) {
      _tellMoved(before, channel, isUnchanged: isSame || !done.isFollowing);
    }
  }

  /// Lets the person choose a group for [channel] from a list.
  Future<void> chooseGroup(Channel channel) async {
    final before = session.server!;
    final change = await moveToGroup(context, session, channel);
    if (change == null) return;
    _tellMoved(before, channel, isUnchanged: !change.isFollowing);
  }

  Future<void> step(Place place, {required bool isUp}) async {
    final server = session.server;
    final to = server == null ? null : stepAfter(server, place, isUp: isUp);
    if (to == null) return;
    await put(
      place,
      groupId: session.channelOf(place.id)?.groupId,
      after: to.id,
    );
  }

  /// True once the server has the new name.
  Future<bool> rename(Place place, String name) => _try(() async {
    final api = session.api.permissions;
    await (place.isGroup
        ? api.renameGroup(session.serverId!, place.id, name)
        : api.saveChannel(place.id, ChannelChange(name: name)));
  });

  Future<void> _putGroup(Place place, String? after) async {
    final serverId = session.serverId!;
    final ids = [for (final group in session.server!.groups) group.id];
    final old = ids.indexOf(place.id);
    if (old < 0) return;
    Future<void> move(String? after) =>
        session.api.permissions.moveGroup(serverId, place.id, after: after);
    if (!await _try(() => move(after))) return;
    final now = [for (final group in session.server!.groups) group.id];
    _tell(
      'Moved ${session.nameOfPlace(place)} to place '
      '${now.indexOf(place.id) + 1} of ${now.length}',
      undo: () => move(old == 0 ? null : ids[old - 1]),
    );
  }

  /// [old] is the channel as it was in [before]. [isUnchanged] is false when it gave up
  /// permissions of its own, which moving it back would not bring back.
  void _tellMoved(
    ServerDetails before,
    Channel old, {
    required bool isUnchanged,
  }) {
    final channel = session.channelOf(old.id);
    if (channel == null) return;
    final oldIds = [
      for (final other in _together(before, old.kind, old.groupId)) other.id,
    ];
    final oldAt = oldIds.indexOf(old.id);
    final after = (id: oldAt <= 0 ? null : oldIds[oldAt - 1]);
    final oldGroup = session.groupOf(old.groupId);
    final ChannelChange? back;
    if (channel.groupId == old.groupId) {
      back = ChannelChange(after: after);
    } else if (!old.followsGroup && isUnchanged) {
      back = ChannelChange.move(old.groupId, after: after);
    } else if (old.followsGroup &&
        oldGroup != null &&
        mayFollow(channel, oldGroup)) {
      back = ChannelChange.move(old.groupId, after: after, followsGroup: true);
    } else {
      back = null;
    }
    final around = _together(session.server!, channel.kind, channel.groupId);
    final at = around.indexWhere((other) => other.id == old.id) + 1;
    final group = session.groupOf(channel.groupId);
    _tell(
      channel.groupId == old.groupId
          ? 'Moved ${channel.name} to place $at of ${around.length}'
          : group == null
          ? 'Took ${channel.name} out of its group'
          : 'Moved ${channel.name} to ${group.name}, '
                'place $at of ${around.length}',
      undo: back == null
          ? null
          : () => session.api.permissions.saveChannel(channel.id, back!),
    );
  }

  void _tell(String text, {Future<void> Function()? undo}) => _messenger
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        duration: Duration(seconds: undo == null ? 4 : 10),
        persist: false,
        action: undo == null
            ? null
            : SnackBarAction(
                label: 'Undo',
                onPressed: () => unawaited(
                  _try(undo).then((isDone) {
                    if (isDone) _tell('Moved it back');
                  }),
                ),
              ),
      ),
    );

  /// Loads the server again either way: after a refusal, the list was out of date.
  Future<bool> _try(Future<void> Function() action) async {
    try {
      await action();
      await session.reload();
      return true;
    } on ApiException catch (error) {
      _messenger
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(problemText(session, error))));
      await session.reload();
      return false;
    }
  }

  /// Whether following [group] would leave every rule for [channel] as it is, also for
  /// people who are not here yet. False when the person may not look.
  Future<bool> _haveSamePermissions(Channel channel, Group group) async {
    if (!group.permissions.contains('manage_roles')) return false;
    final api = session.api.permissions;
    final serverId = session.serverId!;
    // Unlike `.wait` on the list, this throws the ApiException that [_try] shows.
    final [own, others] = await Future.wait([
      api.overrides(serverId, Place.channel(channel.id)),
      api.overrides(serverId, Place.group(group.id)),
    ]);
    Map<Subject, PermissionOverride> rules(List<PermissionOverride> all) => {
      for (final rule in all)
        if (!rule.isEmpty) rule.subject: rule,
    };
    final (a, b) = (rules(own), rules(others));
    return a.length == b.length &&
        a.entries.every((entry) {
          final other = b[entry.key];
          return other != null &&
              setEquals(entry.value.allow, other.allow) &&
              setEquals(entry.value.deny, other.deny);
        });
  }
}

/// Asks what happens to the permissions of a channel that was dropped in another group.
class _MoveQuestion extends StatefulWidget {
  const _MoveQuestion({
    required this.session,
    required this.channel,
    required this.group,
    required this.effect,
    required this.keep,
    required this.follow,
    required this.onSaved,
  });

  final Session session;
  final Channel channel;
  final Group group;

  /// What [follow] would do.
  final Effect effect;
  final ChannelChange keep;
  final ChannelChange follow;
  final ValueChanged<ChannelChange> onSaved;

  @override
  State<_MoveQuestion> createState() => _MoveQuestionState();
}

class _MoveQuestionState extends State<_MoveQuestion> {
  late Effect _effect = widget.effect;
  bool _follows = false;

  Future<void> _save() async {
    final api = widget.session.api.permissions;
    final id = widget.channel.id;
    if (!_follows) {
      await api.saveChannel(id, widget.keep);
      return widget.onSaved(widget.keep);
    }
    try {
      await api.saveChannel(id, widget.follow, check: _effect.check);
      widget.onSaved(widget.follow);
    } on ApiException catch (error) {
      if (error.problem != ApiProblem.conflict) rethrow;
      final effect = await api.tryChannel(id, widget.follow);
      if (mounted) setState(() => _effect = effect);
      throw const FormatException(
        'Something else changed in the meantime. This is what it would do now.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final group = widget.group.name;
    return ActionDialog(
      session: widget.session,
      title: 'Move ${widget.channel.name} to $group',
      action: 'Move',
      onAction: _save,
      children: [
        RadioGroup<bool>(
          groupValue: _follows,
          onChanged: (follows) => setState(() => _follows = follows!),
          child: Column(
            children: [
              const RadioListTile(
                contentPadding: EdgeInsets.zero,
                value: false,
                title: Text('Keep its own permissions'),
                subtitle: Text('Who can see and use it stays the same.'),
              ),
              RadioListTile(
                contentPadding: EdgeInsets.zero,
                value: true,
                title: Text('Follow the permissions of $group'),
                subtitle: Text(
                  effectText(widget.session, _effect, widget.channel),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
