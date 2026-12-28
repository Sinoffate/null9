import 'package:material_ui/material_ui.dart';

import '../call/card_decoding.dart';
import '../state/settings.dart';
import '../theme/palette.dart';

/// The page of the settings about watching streams.
class StreamsPage extends StatelessWidget {
  const StreamsPage({super.key, required this.settings});

  final Settings settings;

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
                  style: TextStyle(fontSize: 14, color: context.palette.muted),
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
