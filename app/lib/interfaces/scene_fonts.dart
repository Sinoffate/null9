import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// A font that only one interface uses. It is read when that interface is first shown, so
/// that it costs nobody else any memory.
enum SceneFont {
  limelight('Limelight', 'Limelight'),
  josefinSans('Josefin Sans', 'JosefinSans'),
  baloo2('Baloo 2', 'Baloo2'),
  grandstander('Grandstander', 'Grandstander'),
  pixelifySans('Pixelify Sans', 'PixelifySans'),
  grenze('Grenze', 'Grenze'),
  grenzeGotisch('Grenze Gotisch', 'GrenzeGotisch'),
  masthead('Null9 Masthead', 'Null9Masthead'),
  oldStandard('Old Standard TT', 'OldStandardTT'),
  oswald('Oswald', 'Oswald'),
  dotGothic16('DotGothic16', 'DotGothic16', '-Regular'),
  zenOldMincho('Zen Old Mincho', 'ZenOldMincho', '-Medium'),
  chakraPetch('Chakra Petch', 'ChakraPetch');

  const SceneFont(this._family, this._file, [this._weight = '']);

  /// The font of someone who chose another one for the whole app, in place of all of these.
  /// Kept here because the styles of the interfaces are made without a context.
  static String? standIn;

  final String _family;

  String get family => standIn ?? _family;
  final String _file;

  /// At the end of the file's name, where it has only one weight.
  final String _weight;

  static final _asked = <SceneFont>{};

  static final _read = <SceneFont>{};

  /// Whether it can be used, for text that is laid out without a widget.
  bool get isHere => _read.contains(this);

  /// Reads it, unless that was asked before.
  Future<void> load() async {
    if (!_asked.add(this)) return;
    try {
      final font = FontLoader(_family)
        ..addFont(rootBundle.load('fonts/$_file$_weight.ttf'));
      await font.load();
      _read.add(this);
    } on Object catch (error) {
      // The app's own font stands in for it.
      debugPrint('No font $_family: $error');
    }
  }

  /// Shows the licences of these fonts with the others.
  static void registerLicences() => LicenseRegistry.addLicense(() async* {
    for (final font in values) {
      yield LicenseEntryWithLineBreaks([
        font._family,
      ], await rootBundle.loadString('fonts/OFL-${font._file}.txt'));
    }
  });
}

/// Reads [fonts] for [child]. Until they are there, its text has the app's own font.
class SceneFonts extends StatefulWidget {
  const SceneFonts({super.key, required this.fonts, required this.child});

  final List<SceneFont> fonts;
  final Widget child;

  @override
  State<SceneFonts> createState() => _SceneFontsState();
}

class _SceneFontsState extends State<SceneFonts> {
  @override
  void initState() {
    super.initState();
    for (final font in widget.fonts) {
      unawaited(font.load());
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
