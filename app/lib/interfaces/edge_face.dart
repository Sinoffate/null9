import 'package:material_ui/material_ui.dart';

import '../profiles/person_picture.dart';
import '../theme/palette.dart';
import 'scene_people.dart';

/// Someone in the call, in an edge bar. Whoever talks has a ring and a wave.
class EdgeFace extends StatelessWidget {
  const EdgeFace(
    this.caller, {
    super.key,
    this.isOpen = false,
    this.height = 58,
  });

  /// Then the signs lie over the picture.
  static const least = 48.0;

  final SceneCaller caller;

  /// Whether more about them is on screen.
  final bool isOpen;
  final double height;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SizedBox(
      width: 52,
      height: height,
      child: Stack(
        alignment: Alignment.topCenter,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                width: 3,
                color: caller.isTalking
                    ? palette.listAccent
                    : isOpen
                    ? palette.listText
                    : Colors.transparent,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: PersonPicture(
                id: caller.id,
                name: caller.name,
                size: 38,
                takesFocus: false,
                ring: palette.listAccent,
              ),
            ),
          ),
          if (caller.isTalking)
            Positioned(
              right: 0,
              top: 0,
              child: TalkingSign(
                colour: palette.listAccent,
                ink: palette.bar,
                size: 20,
              ),
            ),
          Align(
            alignment: Alignment.bottomCenter,
            child: CallerSigns(caller, isNarrow: true),
          ),
        ],
      ),
    );
  }
}
