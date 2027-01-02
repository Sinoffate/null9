import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';

import '../files/file_list.dart' show sizeText;
import '../game_shelf/shelf_words.dart';
import '../permissions/names.dart' show listed, peopleText;
import '../state/session.dart';
import 'save_exception.dart';
import 'save_names.dart';
import 'world.dart';

const worldIcon = Icons.public;

/// The last parts of a folder, because the start often holds a person's name.
String shownFolder(String folder, {String? separator}) {
  final between = separator ?? Platform.pathSeparator;
  final parts = folder.split(between).where((part) => part.isNotEmpty).toList();
  final shown = shownSaveName(
    parts.skip(parts.length > 3 ? parts.length - 3 : 0).join(between),
  );
  return parts.length > 3 ? '…$between$shown' : folder;
}

String filesText(int count) => count == 1 ? '1 file' : '$count files';

/// Who made something, by the name that they have now.
String personOf(Session session, String id, String name) =>
    session.memberOf(id)?.displayName ?? name;

/// The same inside a sentence.
String makerOf(Session session, Save save) => save.madeBy == session.account.id
    ? 'you'
    : personOf(session, save.madeBy, save.madeByName);

/// Who can load each save of a world: how many, by which roles, and the host.
String whoLoadsText(Session session, WorldPage world) {
  final roles = session.server?.roles ?? const [];
  final names = shelfRoles(roles, world.roleIds ?? const []);
  final who = switch (world.roleIds) {
    null => 'everyone who sees the game',
    _ => listed([...names, 'whoever may edit the shelf']),
  };
  return '${peopleText(world.people)} can take and download all of it: $who. '
      'Whoever runs this server can read it too.';
}

/// Such as "24 of 38 MB".
String movedText(int done, int size) {
  final all = sizeText(size);
  final part = sizeText(done);
  final unit = ' ${all.split(' ').last}';
  return part.endsWith(unit)
      ? '${part.substring(0, part.length - unit.length)} of $all'
      : '$part of $all';
}

/// Why nobody can unpack a save.
String refusalText(SaveProblem? reason, String? name) {
  final file = name == null ? 'A file' : '"${shownSaveName(name)}"';
  return switch (reason) {
    SaveProblem.leadsElsewhere =>
      'Something in it would have landed outside your folder. That can be a '
          'mistake, or someone tried to harm you.',
    SaveProblem.badName =>
      '$file in it has a name that not every computer can hold.',
    SaveProblem.actsByItself =>
      '$file in it is a shortcut, or something that a system starts by '
          'itself. No game needs that in a save.',
    SaveProblem.tooLarge =>
      'It has more than Null9 unpacks: 20,000 files, 1 GB in one of them, '
          '2 GB in all, or 4 MB of names.',
    SaveProblem.damaged || null => 'It is no save that Null9 made.',
  };
}

/// Why a folder can't be sent.
String sendRefusalText(SaveProblem? reason, String? name) {
  final file = name == null ? 'Something' : '"${shownSaveName(name)}"';
  return switch (reason) {
    SaveProblem.leadsElsewhere => '$file is a link that leads out of it.',
    SaveProblem.tooLarge when name == null =>
      'There is more in it than others could unpack: 20,000 files, 2 GB, or '
          '4 MB of names.',
    SaveProblem.tooLarge => '$file is larger than 1 GB.',
    _ => '$file has a name that not every computer can hold.',
  };
}

/// What someone said about a save, in quotes.
String? saveWords(Save save) => save.words.isEmpty ? null : '"${save.words}"';

/// Such as "4 minutes ago".
String agoText(BuildContext context, DateTime time, {DateTime? now}) {
  final passed = (now ?? DateTime.now()).difference(time);
  return switch (passed.inMinutes) {
    < 1 => 'just now',
    1 => '1 minute ago',
    final minutes when minutes < 60 => '$minutes minutes ago',
    _ => shelfTimeWithin(context, time),
  };
}
