import 'package:material_ui/material_ui.dart';

import '../interfaces/app_interface.dart';
import '../theme/palette.dart';
import 'big_screen.dart';
import 'big_view.dart';

/// The app from the couch, with a gamepad or a few keys.
final bigScreenInterface = AppInterface(
  id: BigScreen.id,
  name: 'Big screen',
  about: 'Large, for a TV or a handheld, with a gamepad or the arrow keys.',
  picture: (_) => const _Picture(),
  build: (_, host) => BigScreenView(host: host),
  hasOwnColours: false,
  isBigScreen: true,
  // It draws everything smaller or larger to fit.
  leastSize: const Size(760, 428),
);

class _Picture extends StatelessWidget {
  const _Picture();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget block(Color colour, {double? height}) => Container(
      height: height,
      decoration: BoxDecoration(
        color: colour,
        borderRadius: BorderRadius.circular(5),
      ),
    );
    return ColoredBox(
      color: palette.main,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            Expanded(
              flex: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 7,
                children: [
                  block(palette.panel, height: 20),
                  block(palette.text, height: 20),
                  block(palette.panel, height: 20),
                ],
              ),
            ),
            Expanded(child: block(palette.list)),
          ],
        ),
      ),
    );
  }
}
