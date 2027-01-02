import 'package:material_ui/material_ui.dart';

import '../state/session.dart';
import '../theme/palette.dart';
import 'app_cover.dart';

/// Says in the panel of what this person shares why viewers see the pause card, or nothing
/// new, and that they see the screen again.
class CoverControls extends StatelessWidget {
  const CoverControls._(this._cover);

  /// Null while there is nothing to say. The button that ends the share is right below.
  static CoverControls? of(Session session) {
    final cover = session.appCover;
    final check = cover.check;
    return check.isOpen || check.isFailed || cover.isBack
        ? CoverControls._(cover)
        : null;
  }

  final AppCover _cover;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final check = _cover.check;
    final name = check.app?.name;
    final words = TextStyle(fontSize: 14, color: palette.listText);
    final strong = words.copyWith(fontWeight: FontWeight.bold);
    if (!check.isOpen && !check.isFailed) {
      return Semantics(
        container: true,
        liveRegion: true,
        child: Text('Viewers see your screen again', style: strong),
      );
    }
    final (status, why, what) = check.isFailed
        ? (
            'Your picture has stopped',
            'Null9 could not check your screen',
            'Viewers see nothing new. Share a single window, or try again.',
          )
        : (
            'Viewers see the pause card',
            name == null
                ? 'Windows does not say whose window is open on your screen'
                : '$name is open on your screen',
            'Close it or make it small to go on.',
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Semantics(
          container: true,
          liveRegion: true,
          label: name == null
              ? '$status. $why. $what'
              : '$status, because $name is open. $what',
          excludeSemantics: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(status, style: strong),
              const SizedBox(height: 4),
              Text(why, style: strong),
              Text(what, style: words),
            ],
          ),
        ),
        if (check.isFailed)
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: palette.selection,
              foregroundColor: palette.listText,
              minimumSize: const Size(48, 44),
            ),
            onPressed: _cover.checkAgain,
            child: const Text('Try again'),
          ),
      ],
    );
  }
}
