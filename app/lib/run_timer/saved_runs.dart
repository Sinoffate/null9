import 'dart:convert';

import '../state/settings.dart';
import 'run.dart';

const _prefix = 'runs.';
const _last = 'last_run';

/// The runs on this device, whoever is signed in. They are not about a server.
extension SavedRuns on Settings {
  /// By name. One that can't be read is left out.
  List<Run> get runs => [
    for (final key in choicesWith(_prefix))
      ?_read(key.substring(_prefix.length), choice<String>(key)),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  /// In place of the one with the same id.
  void saveRun(Run run) => setChoice('$_prefix${run.id}', jsonEncode(run));

  /// The run that was opened last, if it is still there.
  Run? get lastRun {
    final id = choice<String>(_last);
    return runs.where((run) => run.id == id).firstOrNull;
  }

  void rememberRun(String id) => setChoice(_last, id);

  void deleteRun(String id) => setChoice('$_prefix$id', null);
}

Run? _read(String id, String? text) {
  try {
    return Run.fromJson(id, jsonDecode(text ?? ''));
  } on FormatException {
    return null;
  }
}
