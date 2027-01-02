import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../call/card_decoding.dart';
import '../covering_apps/app_cover.dart';
import '../covering_apps/app_finder.dart';
import '../covering_apps/covering_settings.dart';
import '../files/file_picker.dart';
import '../pause_card/card_settings.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import '../zoom/zoom_settings.dart';

/// The page of the settings about sharing and watching streams.
class StreamsPage extends StatelessWidget {
  const StreamsPage({
    super.key,
    required this.settings,
    this.hasCardDecoding = true,
    this.hasPauseCard = false,
    this.zoomOf,
    this.cover,
    this.picker = const SystemFilePicker(),
    this.finder = const SystemAppFinder(),
  });

  final Settings settings;
  final bool hasCardDecoding;
  final bool hasPauseCard;

  /// Whose shares can be enlarged. Null on a phone, and before that is released.
  final CallService? zoomOf;

  /// What covers a shared screen while some apps are open. Null where nobody can look for
  /// them, and before that is released.
  final AppCover? cover;

  /// For the picture on the pause card.
  final FilePicker picker;
  final AppFinder finder;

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
              if (hasPauseCard) ...[
                CardSettings(settings: settings, picker: picker),
                if (cover != null || zoomOf != null || hasCardDecoding)
                  const Divider(height: 33),
              ],
              if (cover != null) ...[
                CoveringSettings(
                  settings: settings,
                  cover: cover,
                  finder: finder,
                ),
                if (zoomOf != null || hasCardDecoding)
                  const Divider(height: 33),
              ],
              if (zoomOf case final calls?) ...[
                ZoomSettings(calls: calls),
                if (hasCardDecoding) const Divider(height: 33),
              ],
              if (hasCardDecoding)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Decode streams on the graphics card',
                    style: TextStyle(fontSize: 16),
                  ),
                  subtitle: Text(
                    'Watching takes less of the processor this way. It works for '
                    'streams that were also encoded on a graphics card, or in OBS. '
                    'The processor does the others. Turn it off if streams flicker '
                    'or show wrong colors.',
                    style: TextStyle(
                      fontSize: 14,
                      color: context.palette.muted,
                    ),
                  ),
                  value: CardDecoding.isWanted(settings),
                  onChanged: (value) => CardDecoding.want(settings, value),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
