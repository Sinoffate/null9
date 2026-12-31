import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../files/file_source.dart';
import '../files/file_settings.dart';
import '../theme/look.dart';
import '../theme/theme_file.dart';
import 'theme_attachment.dart';

/// What to show in place of a theme that is not here yet.
class ThemeWait {
  const ThemeWait({this.note, this.action});

  /// That it loads, or why it does not show.
  final String? note;

  /// A button to load it.
  final Widget? action;
}

/// Loads a theme that someone shared, by itself or when asked, as the person chose for
/// pictures.
class ThemeLoader extends StatefulWidget {
  const ThemeLoader({
    super.key,
    required this.api,
    required this.id,
    required this.read,
    required this.builder,
  });

  final FileSource api;

  /// Under which [loadTheme] keeps it.
  final String id;
  final Future<Uint8List> Function() read;

  /// Gets the theme, or null and what to show until then.
  final Widget Function(Look? theme, ThemeWait wait) builder;

  @override
  State<ThemeLoader> createState() => _ThemeLoaderState();
}

class _ThemeLoaderState extends State<ThemeLoader> {
  late Look? _theme = loadedTheme(widget.api, widget.id);
  bool _isAsked = false;

  /// Why it does not show, and whether another try could help.
  String? _problem;
  bool _mayTryAgain = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_isAsked && _theme == null && FileSettings.loadsPictures(context)) {
      _isAsked = true;
      unawaited(_load());
    }
  }

  void _ask() {
    setState(() {
      _isAsked = true;
      _problem = null;
    });
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final theme = await loadTheme(widget.api, widget.id, widget.read);
      if (mounted) setState(() => _theme = theme);
    } on ApiException catch (error) {
      _fail(error.message, mayTryAgain: true);
    } on ThemeFileException catch (error) {
      _fail(error.message);
    }
  }

  void _fail(String problem, {bool mayTryAgain = false}) {
    if (!mounted) return;
    setState(() {
      _problem = problem;
      _mayTryAgain = mayTryAgain;
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(
    _theme,
    ThemeWait(
      note: _problem ?? (_isAsked ? 'Loading' : null),
      action: !_isAsked || _mayTryAgain && _problem != null
          ? TextButton(
              onPressed: _ask,
              child: Text(_isAsked ? 'Try again' : 'Show'),
            )
          : null,
    ),
  );
}
