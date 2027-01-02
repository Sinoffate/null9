import 'package:flutter/foundation.dart';

/// An app that covers a shared screen while one of its windows is open there. What someone
/// puts on that list says a lot about them, so it goes nowhere but to the share part.
@immutable
class CoveringApp {
  const CoveringApp({required this.file, required this.name});

  /// Null for anything that [toJson] would not have written.
  static CoveringApp? fromJson(Object? json) => switch (json) {
    {'file': final String file, 'name': final String name}
        when isFile(file) && name.isNotEmpty =>
      CoveringApp(file: file, name: shorten(name)),
    _ => null,
  };

  /// The name of its program's file, without a folder: many programs move to another one with
  /// each update.
  final String file;

  /// What the person knows it by.
  final String name;

  /// How many there can be, as in the share part's apps.rs.
  static const most = 50;

  /// Longer than any name of an app, and short enough for the sign on the screen. Counted in
  /// UTF-16 units, as in the share part's apps.rs.
  static const _longest = 60;

  /// Programs of Windows that have windows for everything.
  static const _never = ['explorer.exe', 'applicationframehost.exe'];

  /// Whether [file] can be the name of a program's file that counts.
  static bool isFile(String file) =>
      file.isNotEmpty &&
      file.length <= 255 &&
      !file.contains(RegExp(r'[\\/:\x00]')) &&
      !file.runes.any(_isHalf) &&
      !_never.contains(file.toLowerCase());

  static String shorten(String name) {
    final text = String.fromCharCodes([
      for (final rune in name.runes) _isHalf(rune) ? 0xfffd : rune,
    ]);
    final clean = text.replaceAll(RegExp(r'[\x00-\x1f]+'), ' ').trim();
    if (clean.length <= _longest) return clean;
    final short = StringBuffer();
    for (final rune in clean.runes) {
      final letter = String.fromCharCode(rune);
      if (short.length + letter.length >= _longest) break;
      short.write(letter);
    }
    return '$short…';
  }

  /// Half of a letter that takes two units. Windows allows it in names, and JSON doesn't.
  static bool _isHalf(int rune) => rune >= 0xd800 && rune <= 0xdfff;

  /// Whether a program with this [file] is the same app. Windows makes no difference between
  /// large and small letters.
  bool isIn(String file) => file.toLowerCase() == this.file.toLowerCase();

  Map<String, Object?> toJson() => {'file': file, 'name': name};

  @override
  bool operator ==(Object other) =>
      other is CoveringApp && other.file == file && other.name == name;

  @override
  int get hashCode => Object.hash(file, name);
}

/// What the share part says about the apps that cover a shared screen.
@immutable
class ScreenCheck {
  const ScreenCheck._(this._kind, [this.app]);

  /// A window of [app] is open there, and nothing of the screen goes out. Without an app,
  /// Windows does not say whose window it is.
  const ScreenCheck.open(CoveringApp? app) : this._(1, app);

  /// Nobody looks, because nothing is on the list or this is no whole screen.
  static const none = ScreenCheck._(0);

  /// No window of them is open.
  static const clean = ScreenCheck._(2);

  /// The check did not work, and nothing goes out until someone asks for another one.
  static const failed = ScreenCheck._(3);

  final int _kind;
  final CoveringApp? app;

  bool get isOpen => _kind == 1;
  bool get isFailed => _kind == 3;

  /// Whether nothing of the screen goes out because of it.
  bool get isHiding => isOpen || isFailed;

  @override
  bool operator ==(Object other) =>
      other is ScreenCheck && other._kind == _kind && other.app == app;

  @override
  int get hashCode => Object.hash(_kind, app);
}

/// Why nothing was shared, although the person wanted to share a screen.
const noCheckOfScreen =
    'Null9 could not check which apps are open on your screen, so it shared '
    'nothing. Share a single window instead.';
