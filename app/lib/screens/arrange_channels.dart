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
import 'spacers.dart';

/// The place below all groups. A group that is dropped there becomes the last one.
class ListEnd {
  const ListEnd();
}

/// Where something that is dragged would land, and where the list shows that.
///
/// An item of the list is a [Movable], where a group stands for its heading, the
/// [ChannelKind] of a heading above channels outside every group, or the [ListEnd].
@immutable
class DropSpot {
  const DropSpot({
    required this.groupId,
    required this.after,
    required this.item,
    required this.isBelow,
    this.kind,
  });

  /// The group that it would be in.
  final String? groupId;

  /// Whether a spacer would be among the voice or the text channels.
  final ChannelKind? kind;

  /// The channel, spacer or group it would come right after. Null: first.
  final String? after;

  /// The line is above or below this item.
  final Object item;
  final bool isBelow;

  @override
  bool operator ==(Object other) =>
      other is DropSpot &&
      other.groupId == groupId &&
      other.kind == kind &&
      other.after == after &&
      other.item == item &&
      other.isBelow == isBelow;

  @override
  int get hashCode => Object.hash(groupId, kind, after, item, isBelow);
}

/// What stands for [row] when it is moved.
Movable movableOf(ListRow row) =>
    row is ChannelSpacer ? SpacerPlace(row.id) : Place.channel(row.id);

ListRow? _rowOf(ServerDetails server, Object item) {
  final Iterable<ListRow> rows = switch (item) {
    SpacerPlace() => server.spacers,
    Place(isGroup: false) => server.channels,
    _ => const [],
  };
  return rows.where((row) => row.id == (item as Movable).id).firstOrNull;
}

/// Every row of a group. Voice channels, and the spacers among them, come first.
List<ListRow> rowsIn(ServerDetails server, String? groupId) => [
  ...server.rowsOf(ChannelKind.voice, groupId),
  ...server.rowsOf(ChannelKind.text, groupId),
];

/// Where [dragged] would go when it is dropped on [item], in its lower half or not. [isMiddle]
/// is for the middle third. Null where it cannot go, or where it already is.
DropSpot? dropSpot(
  ServerDetails server,
  Movable dragged,
  Object item, {
  required bool isLower,
  bool isMiddle = false,
}) {
  if (item == dragged) return null;
  final isGroup = dragged is Place && dragged.isGroup;
  if (item is ListEnd) return isGroup ? _lastSpot(server, dragged.id) : null;
  final over = _rowOf(server, item);
  final groupId =
      over?.groupId ?? (item is Place && item.isGroup ? item.id : null);
  if (isGroup) {
    return _groupSpot(server, dragged.id, groupId, over, isLower, isMiddle);
  }
  final row = _rowOf(server, dragged);
  if (row == null) return null;
  final kind = row is Channel
      ? row.kind
      // A spacer can stand among both kinds. Under a group's heading it comes first.
      : over?.kind ??
            (item is ChannelKind
                ? item
                : rowsIn(server, groupId)
                          .where((other) => other.id != row.id)
                          .firstOrNull
                          ?.kind ??
                      row.kind);
  return _rowSpot(server, row, kind, groupId, over, isLower);
}

DropSpot? _rowSpot(
  ServerDetails server,
  ListRow row,
  ChannelKind kind,
  String? groupId,
  ListRow? over,
  bool isLower,
) {
  if (groupId != row.groupId) {
    final held = groupId == null
        // Taking a channel out of a group needs no more than managing the channel.
        ? (row is Channel ? null : server.permissions)
        : server.groups
                  .where((group) => group.id == groupId)
                  .firstOrNull
                  ?.permissions ??
              const {};
    if (!(held?.contains('arrange_channels') ?? true)) return null;
  }
  final all = server.lastingRowsOf(kind, groupId);
  final others = [
    for (final other in all)
      if (other.id != row.id) other,
  ];
  // Voice channels stay before text channels, and before temporary ones.
  final index = over == null
      ? 0
      : over.kind == kind && !(over is Channel && over.temporary != null)
      ? others.indexWhere((other) => other.id == over.id) + (isLower ? 1 : 0)
      : kind == ChannelKind.voice
      ? others.length
      : 0;
  if (all.indexWhere((other) => other.id == row.id) == index) return null;
  final Object item;
  if (index > 0) {
    item = movableOf(others[index - 1]);
  } else if (others.isNotEmpty) {
    item = movableOf(others.first);
  } else {
    final voice = groupId == null || kind == ChannelKind.voice
        ? null
        : server.rowsOf(ChannelKind.voice, groupId).lastOrNull;
    item = voice != null
        ? movableOf(voice)
        : groupId != null
        ? Place.group(groupId)
        : kind;
  }
  return DropSpot(
    groupId: groupId,
    kind: row is ChannelSpacer ? kind : null,
    after: index == 0 ? null : others[index - 1].id,
    item: item,
    isBelow: index > 0 || others.isEmpty,
  );
}

/// Below all groups, and in none.
DropSpot? _lastSpot(ServerDetails server, String draggedId) {
  final ids = [for (final group in server.groupsIn(null)) group.id];
  if (ids.isEmpty || ids.last == draggedId) return null;
  return DropSpot(
    groupId: null,
    after: ids.last,
    item: const ListEnd(),
    isBelow: false,
  );
}

/// Where the group [draggedId] would go when it is dropped on the heading of [groupId], or on
/// [over] in it.
DropSpot? _groupSpot(
  ServerDetails server,
  String draggedId,
  String? groupId,
  ListRow? over,
  bool isLower,
  bool isMiddle,
) {
  final dragged = _groupOf(server, draggedId);
  final target = _groupOf(server, groupId);
  if (dragged == null || groupId == draggedId) return null;
  final possible = {
    dragged.parentId,
    null,
    for (final group in groupsFor(server, dragged)) group.id,
  };
  List<Object> itemsOf(String id) => [
    Place.group(id),
    ...rowsIn(server, id).map(movableOf),
    for (final inner in server.groupsIn(id)) ...[
      Place.group(inner.id),
      ...rowsIn(server, inner.id).map(movableOf),
    ],
  ];
  DropSpot? at(String? parentId, int Function(List<String> others) place) {
    final all = [for (final group in server.groupsIn(parentId)) group.id];
    final others = [
      for (final id in all)
        if (id != draggedId) id,
    ];
    final index = place(others);
    if (parentId == dragged.parentId && all.indexOf(draggedId) == index) {
      return null;
    }
    if (others.isEmpty && parentId == null) return null;
    return DropSpot(
      groupId: parentId,
      after: index == 0 ? null : others[index - 1],
      item: index > 0
          ? itemsOf(others[index - 1]).last
          : others.isNotEmpty
          ? Place.group(others.first)
          : [
              Place.group(parentId!),
              ...rowsIn(server, parentId).map(movableOf),
            ].last,
      isBelow: index > 0 || others.isEmpty,
    );
  }

  if (target == null) return at(null, (_) => 0);
  // Into a group: below its heading, or anywhere among its rows for one that is in it. Below
  // the heading of an empty one is also behind it, so only the middle leads into that.
  final isEmpty = itemsOf(target.id).length == 1;
  final goesIn = over == null
      ? (isEmpty ? isMiddle : isLower)
      : dragged.parentId == target.id;
  if (target.parentId == null && goesIn && possible.contains(target.id)) {
    return at(target.id, (_) => 0);
  }
  // Before or after a group. That group is one thing here, so its upper half counts as before
  // it. Where the dragged one can't be among the groups in a group, it goes past them all.
  final isPossible = possible.contains(target.parentId);
  final beside = isPossible ? target.id : target.parentId!;
  if (beside == draggedId) return null;
  final items = itemsOf(beside);
  final on = items.indexOf(
    over == null ? Place.group(target.id) : movableOf(over),
  );
  final isAfter = on + (isLower ? 0.5 : 0) >= items.length / 2;
  return at(
    isPossible ? target.parentId : null,
    (others) => others.indexOf(beside) + (isAfter ? 1 : 0),
  );
}

Group? _groupOf(ServerDetails server, String? id) =>
    server.groups.where((group) => group.id == id).firstOrNull;

/// One step up or down for a channel, spacer or group. Null when there is no room for it.
/// Only a spacer can change its kind on the way.
({String? id, ChannelKind? kind})? stepAfter(
  ServerDetails server,
  Movable item, {
  required bool isUp,
}) {
  final row = _rowOf(server, item);
  if (row is ChannelSpacer) return _spacerStep(server, row, isUp: isUp);
  final ids = [
    if (row == null)
      for (final group in server.groupsIn(_groupOf(server, item.id)?.parentId))
        group.id
    else
      for (final other in server.lastingRowsOf(row.kind, row.groupId)) other.id,
  ];
  final from = ids.indexOf(item.id);
  final to = isUp ? from - 1 : from + 1;
  if (from < 0 || to < 0 || to >= ids.length) return null;
  ids.removeAt(from);
  return (id: to == 0 ? null : ids[to - 1], kind: null);
}

({String? id, ChannelKind? kind})? _spacerStep(
  ServerDetails server,
  ChannelSpacer spacer, {
  required bool isUp,
}) {
  if (spacer.groupId == null) {
    // Outside groups each kind has a heading of its own, and passing that is a step.
    final own = server.lastingRowsOf(spacer.kind, null);
    final (edge, next) = isUp
        ? (own.first, ChannelKind.voice)
        : (own.last, ChannelKind.text);
    if (edge.id == spacer.id && spacer.kind != next) {
      final last = isUp ? server.lastingRowsOf(next, null).lastOrNull : null;
      return (id: last?.id, kind: next);
    }
  }
  final rows = [
    ...server.lastingRowsOf(ChannelKind.voice, spacer.groupId),
    ...server.lastingRowsOf(ChannelKind.text, spacer.groupId),
  ];
  final from = rows.indexWhere((row) => row.id == spacer.id);
  final to = isUp ? from - 1 : from + 1;
  if (to < 0 || to >= rows.length) return null;
  // It stands among the same kind as what it passes.
  final kind = rows[to].kind;
  rows.removeAt(from);
  final before = to == 0 ? null : rows[to - 1];
  return (id: before?.kind == kind ? before!.id : null, kind: kind);
}

/// Puts a channel, spacer or group in its new place, and offers to undo that.
class Arranger {
  /// Asks questions above [context], which has to outlast the rows of the list.
  Arranger(this.context, this.session)
    : _messenger = ScaffoldMessenger.of(context);

  final BuildContext context;
  final Session session;
  final ScaffoldMessengerState _messenger;

  /// A spacer goes among the channels of [kind].
  Future<void> put(
    Movable item, {
    required String? groupId,
    required String? after,
    ChannelKind? kind,
  }) async {
    switch (item) {
      case Place(isGroup: true):
        await _putGroup(item, parentId: groupId, after: after);
      case Place():
        await _putChannel(item, groupId: groupId, after: after);
      case SpacerPlace():
        await _putSpacer(item, groupId: groupId, after: after, kind: kind);
    }
  }

  Future<void> _putChannel(
    Place place, {
    required String? groupId,
    required String? after,
  }) async {
    final channel = session.channelOf(place.id);
    if (channel == null) return;
    final before = session.server!;
    ChannelChange? done;
    var isSame = false;
    await _try(() async {
      final api = session.api.permissions;
      final group = session.groupOf(groupId);
      ChannelChange move({bool? follows}) => ChannelChange.move(
        groupId,
        after: (id: after),
        followsGroup: follows,
      );
      final ChannelChange change;
      if (groupId == channel.groupId) {
        change = ChannelChange(after: (id: after));
      } else if (group == null || !mayFollow(channel.permissions, group)) {
        change = move();
      } else {
        isSame = await _haveSamePermissions(place, group);
        await _moveOrAsk(
          place,
          group,
          isSame: isSame,
          attempt: () => api.tryChannel(channel.id, move(follows: true)),
          save: ({required follows, check}) async {
            final change = move(follows: follows ? true : null);
            await api.saveChannel(channel.id, change, check: check);
            done = change;
          },
        );
        return;
      }
      await api.saveChannel(channel.id, change);
      done = change;
    });
    if (done case final done?) {
      _tellMoved(before, channel, isUnchanged: isSame || !done.isFollowing);
    }
  }

  /// Moves [place] to [group]. Lets it follow that group if that changes nothing, and asks
  /// otherwise.
  Future<void> _moveOrAsk(
    Place place,
    Group group, {
    required bool isSame,
    required Future<Effect> Function() attempt,
    required _SaveMove save,
  }) async {
    final effect = await attempt();
    if (isSame && effect.people.isEmpty) {
      await save(follows: true, check: effect.check);
    } else if (context.mounted) {
      await showDialog<bool>(
        context: context,
        builder: (_) => _MoveQuestion(
          session: session,
          place: place,
          group: group,
          effect: effect,
          attempt: attempt,
          save: save,
        ),
      );
    }
  }

  /// Lets the person choose a group for [channel] from a list.
  Future<void> chooseGroup(Channel channel) async {
    final before = session.server!;
    final change = await moveToGroup(context, session, channel);
    if (change == null) return;
    _tellMoved(before, channel, isUnchanged: !change.isFollowing);
  }

  Future<void> step(Movable item, {required bool isUp}) async {
    final server = session.server;
    final to = server == null ? null : stepAfter(server, item, isUp: isUp);
    if (to == null) return;
    await put(
      item,
      groupId: item is Place && item.isGroup
          ? _groupOf(server!, item.id)?.parentId
          : _rowOf(server!, item)?.groupId,
      after: to.id,
      kind: to.kind,
    );
  }

  ChannelSpacer? _spacer(SpacerPlace place) => switch (session.server) {
    final server? => _rowOf(server, place) as ChannelSpacer?,
    null => null,
  };

  Future<void> _putSpacer(
    SpacerPlace place, {
    required String? groupId,
    required String? after,
    required ChannelKind? kind,
  }) async {
    final spacer = _spacer(place);
    if (spacer == null) return;
    final change = SpacerChange(
      kind: kind == spacer.kind ? null : kind,
      group: groupId == spacer.groupId ? null : (id: groupId),
      after: (id: after),
    );
    // Only a heading says something that others may not have seen before.
    if (change.group != null && spacer.style == SpacerStyle.heading) {
      final isSure = await showDialog<bool>(
        context: context,
        builder: (_) => ActionDialog(
          session: session,
          title: 'Move ${spacer.text}?',
          action: 'Move',
          onAction: () async {},
          children: [Text(whoSeesSpacers(session, groupId))],
        ),
      );
      if (isSure != true) return;
    }
    final serverId = session.serverId!;
    final back = SpacerChange(
      kind: spacer.kind,
      group: (id: spacer.groupId),
      after: _before(spacer),
    );
    final api = session.api.permissions;
    if (!await _try(() => api.saveSpacer(serverId, spacer.id, change))) return;
    _tell(
      'Moved ${spacerName(spacer)}',
      undo: () => api.saveSpacer(serverId, spacer.id, back),
    );
  }

  /// What [spacer] comes right after now.
  ({String? id}) _before(ChannelSpacer spacer) {
    final rows = session.server!.lastingRowsOf(spacer.kind, spacer.groupId);
    final at = rows.indexWhere((row) => row.id == spacer.id);
    return (id: at <= 0 ? null : rows[at - 1].id);
  }

  Future<void> deleteSpacer(ChannelSpacer spacer) async {
    final serverId = session.serverId!;
    final again = SpacerChange(
      style: spacer.style,
      kind: spacer.kind,
      text: spacer.text,
      align: spacer.align,
      group: (id: spacer.groupId),
      after: _before(spacer),
    );
    final api = session.api.permissions;
    if (!await _try(() => api.deleteSpacer(serverId, spacer.id))) return;
    _tell(
      'Deleted ${spacerName(spacer)}',
      undo: () => api.createSpacer(serverId, again),
      undone: 'It is back',
    );
  }

  /// True once the server has the new name.
  Future<bool> rename(Movable item, String name) => _try(() async {
    final api = session.api.permissions;
    final serverId = session.serverId!;
    await switch (item) {
      Place(isGroup: true) => api.renameGroup(serverId, item.id, name),
      Place() => api.saveChannel(item.id, ChannelChange(name: name)),
      SpacerPlace() => api.saveSpacer(
        serverId,
        item.id,
        SpacerChange(text: name),
      ),
    };
  });

  Future<void> _putGroup(
    Place place, {
    required String? parentId,
    required String? after,
  }) async {
    final serverId = session.serverId!;
    final before = session.server!;
    final old = _groupOf(before, place.id);
    if (old == null) return;
    final api = session.api.permissions;
    final parent = session.groupOf(parentId);
    GroupChange? done;
    var isSame = false;
    final isDone = await _try(() async {
      GroupChange move({bool? follows}) => GroupChange(
        parent: parentId == old.parentId ? null : (id: parentId),
        after: (id: after),
        followsParent: follows,
      );
      Future<void> save({required bool follows, String? check}) async {
        final change = move(follows: follows ? true : null);
        await api.saveGroup(serverId, place.id, change, check: check);
        done = change;
      }

      if (parentId == old.parentId ||
          parent == null ||
          !mayFollow(old.permissions, parent)) {
        return save(follows: false);
      }
      isSame = await _haveSamePermissions(place, parent);
      await _moveOrAsk(
        place,
        parent,
        isSame: isSame,
        attempt: () => api.tryGroup(serverId, place.id, move(follows: true)),
        save: save,
      );
    });
    if (!isDone) return;
    if (done case final done?) {
      _tellMovedGroup(
        before,
        old,
        isUnchanged: isSame || !(done.followsParent ?? false),
      );
    }
  }

  /// Lets the person choose a group to put [group] in from a list.
  Future<void> chooseParent(Group group) async {
    final before = session.server!;
    final change = await moveIntoGroup(context, session, group);
    if (change == null) return;
    _tellMovedGroup(
      before,
      group,
      isUnchanged: !(change.followsParent ?? false),
    );
  }

  /// Like [_tellMoved], for a group.
  void _tellMovedGroup(
    ServerDetails before,
    Group old, {
    required bool isUnchanged,
  }) {
    final group = session.groupOf(old.id);
    if (group == null) return;
    final ids = [for (final one in before.groupsIn(old.parentId)) one.id];
    final at = ids.indexOf(old.id);
    final after = (id: at <= 0 ? null : ids[at - 1]);
    final oldParent = session.groupOf(old.parentId);
    final GroupChange? back;
    if (group.parentId == old.parentId) {
      back = GroupChange(after: after);
    } else if (old.parentId != null &&
        !(oldParent?.permissions.contains('arrange_channels') ?? false)) {
      back = null;
    } else if (!old.followsParent && isUnchanged) {
      back = GroupChange(parent: (id: old.parentId), after: after);
    } else if (old.followsParent &&
        oldParent != null &&
        mayFollow(group.permissions, oldParent)) {
      back = GroupChange(
        parent: (id: old.parentId),
        after: after,
        followsParent: true,
      );
    } else {
      back = null;
    }
    final now = [
      for (final one in session.server!.groupsIn(group.parentId)) one.id,
    ];
    final place = 'place ${now.indexOf(group.id) + 1} of ${now.length}';
    final parent = session.groupOf(group.parentId);
    final serverId = session.serverId!;
    _tell(
      group.parentId == old.parentId
          ? 'Moved ${group.name} to $place'
          : parent == null
          ? 'Took ${group.name} out of its group'
          : 'Moved ${group.name} to ${parent.name}, $place',
      undo: back == null
          ? null
          : () => session.api.permissions.saveGroup(serverId, group.id, back!),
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
      for (final other in before.lastingRowsOf(old.kind, old.groupId)) other.id,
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
        mayFollow(channel.permissions, oldGroup)) {
      back = ChannelChange.move(old.groupId, after: after, followsGroup: true);
    } else {
      back = null;
    }
    final rows = session.server!.lastingRowsOf(channel.kind, channel.groupId);
    final around = rows.whereType<Channel>().toList();
    final at = around.indexWhere((other) => other.id == old.id) + 1;
    final above = rows.reversed
        .skipWhile((row) => row.id != old.id)
        .skip(1)
        .firstOrNull;
    // Past a spacer, the place among the channels stays the same.
    final under = above is ChannelSpacer && above.style == SpacerStyle.heading
        ? ', under ${above.text}'
        : '';
    final group = session.groupOf(channel.groupId);
    _tell(
      channel.groupId == old.groupId
          ? 'Moved ${channel.name} to place $at of ${around.length}$under'
          : group == null
          ? 'Took ${channel.name} out of its group'
          : 'Moved ${channel.name} to ${group.name}, '
                'place $at of ${around.length}$under',
      undo: back == null
          ? null
          : () => session.api.permissions.saveChannel(channel.id, back!),
    );
  }

  void _tell(
    String text, {
    Future<void> Function()? undo,
    String undone = 'Moved it back',
  }) => _messenger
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
                    if (isDone) _tell(undone);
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

  /// Whether following [group] would leave every rule for [place] as it is, also for
  /// people who are not here yet. False when the person may not look.
  Future<bool> _haveSamePermissions(Place place, Group group) async {
    if (!group.permissions.contains('change_channel_permissions')) return false;
    final api = session.api.permissions;
    final serverId = session.serverId!;
    // Unlike `.wait` on the list, this throws the ApiException that [_try] shows.
    final [own, others] = await Future.wait([
      api.overrides(serverId, place),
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

/// Saves a move, where the channel or group then follows the group it is in or keeps the
/// permissions it had.
typedef _SaveMove = Future<void> Function({
  required bool follows,
  String? check,
});

/// Asks what happens to the permissions of a channel or group that was dropped in another group.
class _MoveQuestion extends StatefulWidget {
  const _MoveQuestion({
    required this.session,
    required this.place,
    required this.group,
    required this.effect,
    required this.attempt,
    required this.save,
  });

  final Session session;
  final Place place;
  final Group group;

  /// What following [group] would do.
  final Effect effect;

  /// Finds out again.
  final Future<Effect> Function() attempt;
  final _SaveMove save;

  @override
  State<_MoveQuestion> createState() => _MoveQuestionState();
}

class _MoveQuestionState extends State<_MoveQuestion> {
  late Effect _effect = widget.effect;
  bool _follows = false;

  Future<void> _save() async {
    if (!_follows) return widget.save(follows: false);
    try {
      await widget.save(follows: true, check: _effect.check);
    } on ApiException catch (error) {
      if (error.problem != ApiProblem.conflict) rethrow;
      final effect = await widget.attempt();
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
      title: 'Move ${widget.session.nameOfPlace(widget.place) ?? ''} to $group',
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
                  effectText(widget.session, _effect, widget.place),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
