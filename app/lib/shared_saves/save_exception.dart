/// Why a save can't be unpacked. Nobody else could unpack it either.
enum SaveProblem {
  /// Something in it would land outside the folder, or is a link or a special file.
  leadsElsewhere,

  /// A name that not every computer can hold, or that would show as something else.
  badName,

  /// A shortcut, or a file that Windows or Linux acts on when someone only looks at its folder.
  /// No game needs one in a save. Tell the person its name.
  actsByItself,

  /// More files, or larger ones, than Null9 unpacks.
  tooLarge,

  /// It is no save that Null9 made, or it changed since.
  damaged,
}

/// A save was refused. Nothing in the person's folder has changed.
class SaveRefused implements Exception {
  const SaveRefused(this.problem, [this.name]);

  final SaveProblem problem;

  /// The file in the save that it is about, if one is. Whoever made the save chose it, so
  /// show it only with `shownSaveName`.
  final String? name;

  /// Without the name, because this can end up in a log.
  @override
  String toString() => 'SaveRefused: ${problem.name}';
}

/// The folder that a save should go to can't be used. Nothing in it has changed.
class SaveFolderException implements Exception {
  const SaveFolderException();
}
