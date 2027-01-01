import 'package:material_ui/material_ui.dart';

import '../state/settings.dart';
import '../theme/palette.dart';

const _loadsPictures = 'pictures.load';
const _cleansPhotos = 'photos.clean';

/// Gives everything below it the choices about files.
class FileSettings extends InheritedNotifier<Settings> {
  const FileSettings({
    super.key,
    required Settings settings,
    required super.child,
  }) : super(notifier: settings);

  /// The person's own choices. Null outside of [FileSettings].
  static Settings? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FileSettings>()?.notifier;

  /// Whether pictures in the chat load by themselves.
  static bool loadsPictures(BuildContext context) => switch (of(context)) {
    final settings? => loadsPicturesIn(settings),
    null => true,
  };

  static bool loadsPicturesIn(Settings settings) =>
      settings.choice<bool>(_loadsPictures) ?? true;

  /// Whether photos lose their place, time and camera before they are sent. For use
  /// when something happens, not while building.
  static bool cleansPhotos(BuildContext context) =>
      context
          .getInheritedWidgetOfExactType<FileSettings>()
          ?.notifier
          ?.choice<bool>(_cleansPhotos) ??
      true;

  /// Whether a long paste becomes a file. For use when something happens, not while building.
  static bool takesPastes(BuildContext context) =>
      context
          .getInheritedWidgetOfExactType<FileSettings>()
          ?.notifier
          ?.triesLater ??
      false;

  /// Whether text files show what is in them.
  static bool showsText(BuildContext context) =>
      of(context)?.triesLater ?? false;
}

/// The page of the settings about files.
class FilesPage extends StatelessWidget {
  const FilesPage({super.key, required this.settings});

  final Settings settings;

  Widget _choice(
    BuildContext context, {
    required String name,
    required String title,
    required String about,
  }) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title, style: const TextStyle(fontSize: 16)),
    subtitle: Text(
      about,
      style: TextStyle(fontSize: 14, color: context.palette.muted),
    ),
    value: settings.choice<bool>(name) ?? true,
    onChanged: (value) => settings.setChoice(name, value),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: settings,
    builder: (context, _) => Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Material(
          type: MaterialType.transparency,
          child: ListView(
            padding: context.palette.page(top: 12),
            children: [
              _choice(
                context,
                name: _loadsPictures,
                title: 'Load pictures by themselves',
                about:
                    'When this is off, each picture shows its name and size '
                    'until you ask for it. So does each theme'
                    '${settings.triesLater ? ' and text file' : ''}.'
                    '${settings.triesNext ? ' Previews of links that you send '
                              'have no picture then.' : ''}',
              ),
              _choice(
                context,
                name: _cleansPhotos,
                title: 'Take details out of photos you send',
                about:
                    'Photos often hold where and when they were taken, and '
                    'with which camera. The color profile stays, and it can '
                    'name a screen or a camera. Videos are sent as they are.',
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
