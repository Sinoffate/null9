import 'dart:convert';

import '../call/covering_app.dart';
import '../state/settings.dart';

/// The apps that cover a shared screen, as the person chose them. The list stays in the
/// settings on this device: nothing logs, copies or sends it.
abstract final class AppList {
  static const _name = 'coveringApps';

  /// The share part reads no longer line, and the rest of the line needs some room too.
  static const _mostBytes = 12 * 1024;

  static List<CoveringApp> of(Settings settings) {
    final saved = settings.choice<String>(_name);
    if (saved == null) return const [];
    try {
      final apps = [
        if (jsonDecode(saved) case final List<Object?> all)
          for (final one in all) ?CoveringApp.fromJson(one),
      ];
      return _fits(apps) ? apps : const [];
    } on FormatException {
      return const [];
    }
  }

  static bool _fits(List<CoveringApp> apps) =>
      apps.length <= CoveringApp.most &&
      utf8.encode(jsonEncode(apps)).length <= _mostBytes;

  /// Adds [app], or gives it its new name. False if the list is full.
  static bool add(Settings settings, CoveringApp app) {
    final apps = [
      for (final one in of(settings))
        if (!one.isIn(app.file)) one,
      app,
    ];
    if (!_fits(apps)) return false;
    _save(settings, apps);
    return true;
  }

  static void remove(Settings settings, CoveringApp app) => _save(settings, [
    for (final one in of(settings))
      if (one != app) one,
  ]);

  static void _save(Settings settings, List<CoveringApp> apps) =>
      settings.setChoice(_name, apps.isEmpty ? null : jsonEncode(apps));
}
