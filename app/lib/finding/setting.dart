import 'finder.dart';

/// Where a setting is there at all.
enum On {
  everything,
  computers('Works on a computer only.'),
  windows('Works on Windows only.'),
  phones('Works on Android only.');

  const On([this.reason = '']);

  /// What the search says anywhere else.
  final String reason;
}

/// Since when a setting is there. See `Settings.triesNext` and `Settings.triesLater`.
enum From { now, next, later }

/// A setting as the search knows it.
///
/// A test opens every page and fails if a switch there has none of these, or if one of these
/// is not on its page.
class Setting extends Findable {
  const Setting(
    super.name, {
    super.words,
    String? at,
    this.under,
    this.on = On.everything,
    this.from = From.now,
  }) : at = at ?? name;

  /// The text on the page that says where it is. With a space at the end, only what the text
  /// begins with.
  final String at;

  /// The text to go to while [at] is not there, such as the switch that brings it.
  final String? under;
  final On on;
  final From from;

  bool isAt(String text) => _fits(at, text);
  bool isUnder(String text) => under != null && _fits(under!, text);

  /// Also where a value follows, as in "Speed: 1.5×".
  static bool _fits(String at, String text) =>
      text == at ||
      text.startsWith('$at:') ||
      text.startsWith('$at,') ||
      at.endsWith(' ') && text.startsWith(at);
}
