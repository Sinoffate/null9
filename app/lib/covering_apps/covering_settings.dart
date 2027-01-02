import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/covering_app.dart';
import '../state/settings.dart';
import '../streamer_mode/covered.dart';
import '../theme/palette.dart';
import 'add_app.dart';
import 'app_cover.dart';
import 'app_finder.dart';
import 'app_list.dart';

/// The apps that cover a shared screen, and what that can't hide.
class CoveringSettings extends StatelessWidget {
  const CoveringSettings({
    super.key,
    required this.settings,
    this.cover,
    this.finder = const SystemAppFinder(),
  });

  final Settings settings;

  /// Says whether what this person shares now is looked at too.
  final AppCover? cover;
  final AppFinder finder;

  static const _cannotHide = [
    'A web page in your browser, such as your mail in a tab',
    'A notification that another app shows',
    'What one of these apps plays while no window of it is open',
    'What you copy from one of them into another window',
    'The name and icon of one of them on the taskbar',
    'One of them in a program that shows other windows, such as a magnifier',
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([settings, cover]),
    builder: (context, _) {
      final palette = context.palette;
      final muted = TextStyle(fontSize: 14, color: palette.muted);
      final apps = AppList.of(settings);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Semantics(
            header: true,
            child: Text(
              'Apps that cover your screen',
              style: palette.heading(18),
            ),
          ),
          Text(
            'While you share a whole screen and a window of one of these is '
            'open on it, viewers see the pause card. This list stays on this '
            'device.',
            style: muted,
          ),
          if (apps.isNotEmpty)
            // It tells which bank or password manager someone uses.
            Covered(
              what: 'Your list',
              child: Column(
                children: [
                  for (final app in apps)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: AppLetter(app),
                      title: Text(
                        app.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: IconButton(
                        tooltip: 'Take ${app.name} off the list',
                        onPressed: () => AppList.remove(settings, app),
                        icon: const Icon(Icons.close),
                      ),
                    ),
                ],
              ),
            ),
          OutlinedButton.icon(
            onPressed: () =>
                unawaited(addCoveringApp(context, settings, finder)),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add an app'),
          ),
          if (cover?.isLate ?? false)
            Semantics(
              liveRegion: true,
              child: Text(
                'What you share now goes on without this. Start it again if it '
                'is a whole screen.',
                style: TextStyle(fontSize: 14, color: palette.text),
              ),
            ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              border: Border.all(color: palette.muted),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                const Text(
                  "This can't hide everything",
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                for (final one in _cannotHide) Text('•  $one', style: muted),
                Text('To be sure, share a single window.', style: muted),
              ],
            ),
          ),
        ],
      );
    },
  );
}

/// Stands for an app, where we have no icon of it.
class AppLetter extends StatelessWidget {
  const AppLetter(this.app, {super.key});

  final CoveringApp app;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: 32,
      height: 32,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: context.palette.selection,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        app.name.characters.first.toUpperCase(),
        style: TextStyle(
          fontWeight: FontWeight.bold,
          color: context.palette.listText,
        ),
      ),
    ),
  );
}
