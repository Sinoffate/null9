import 'package:material_ui/material_ui.dart';

import 'people_look.dart';

/// The fonts that an interface gives to the pages of the normal view. What people wrote, and
/// every longer text, stays in the app's own font.
@immutable
class Lettering {
  const Lettering({required this.title, required this.label, this.people});

  /// For headings. Its size and colour are not used.
  final TextStyle title;

  /// For buttons and menus. Its size and colour are not used.
  final TextStyle label;

  /// How people look, if that is different too.
  final PeopleLook? people;
}
