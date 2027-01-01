import 'package:flutter/widgets.dart';

import '../title_trims.dart';
import '../app_interface.dart';
import '../scene_fonts.dart';
import 'game_colours.dart';
import 'game_view.dart';
import 'pixel_art.dart';
import 'scenery.dart';

final gameInterface = AppInterface(
  id: 'role_playing_game',
  name: 'Role-playing game',
  about:
      'Friends are your party. Unread messages are a monster you beat by '
      'reading.',
  picture: (_) => const _Picture(),
  build: (_, host) => GameView(host: host),
  phone: PhoneInterface(
    build: (_, host) => GameView(host: host, isPhone: true),
    call: (_) => GameColours.palette,
    page: (_) => GameColours.palette,
  ),
  pages: GameColours.pages.of,
  trim: gameTrim,
  fonts: const [SceneFont.pixelifySans],
);

class _Picture extends StatelessWidget {
  const _Picture();

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      const Positioned.fill(child: Scenery()),
      const Positioned(
        left: 22,
        bottom: 8,
        child: PixelPicture(PixelArt.backlog, dot: 4),
      ),
      for (final (n, name) in ['ann', 'mako', 'tess'].indexed)
        Positioned(
          right: 14 + n * 32,
          bottom: 8 + (n % 2) * 6,
          child: PixelPicture(PixelArt.hero(name), dot: 2.5),
        ),
    ],
  );
}
