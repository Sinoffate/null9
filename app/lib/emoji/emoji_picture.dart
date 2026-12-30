import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../profiles/person_picture.dart';
import '../profiles/profile_pictures.dart';
import '../theme/palette.dart';

/// An emoji of a server. Shows its name until the picture is there, or if it can't be shown.
class EmojiPicture extends StatefulWidget {
  const EmojiPicture(
    this.emoji, {
    super.key,
    this.size = 22,
    this.typed,
    this.isLarge = false,
  });

  final ServerEmoji emoji;
  final double size;

  /// The text that this stands for, for whoever selects and copies it.
  final String? typed;

  /// Whether it is what the person came to see, so that it moves without being pointed at.
  final bool isLarge;

  @override
  State<EmojiPicture> createState() => _EmojiPictureState();
}

class _EmojiPictureState extends State<EmojiPicture> {
  bool _isPointedAt = false;

  /// The picture that has been on screen. While it starts or stops moving, it stays there.
  String? _shown;

  @override
  Widget build(BuildContext context) {
    final EmojiPicture(:emoji, :size, :typed) = widget;
    final scope = ProfileScope.of(context);
    final session = scope?.notifier;
    final name = Text(
      typed ?? ':${emoji.name}:',
      maxLines: 1,
      style: TextStyle(color: context.palette.muted),
    );
    if (scope == null || session == null) return name;
    Widget show(Widget image) => SizedBox.square(
      dimension: size,
      child: typed == null
          ? image
          : Stack(
              fit: StackFit.expand,
              children: [
                // Lies behind the picture to be selected and copied.
                FittedBox(
                  fit: BoxFit.fill,
                  child: Text(
                    typed,
                    maxLines: 1,
                    style: const TextStyle(color: Colors.transparent),
                  ),
                ),
                IgnorePointer(child: image),
              ],
            ),
    );
    return Semantics(
      container: true,
      label: emoji.name,
      child: ExcludeSemantics(
        child: Tooltip(
          message: ':${emoji.name}:',
          // Holding a finger on a message does something else.
          triggerMode: TooltipTriggerMode.manual,
          child: MouseRegion(
            onEnter: (_) => setState(() => _isPointedAt = true),
            onExit: (_) => setState(() => _isPointedAt = false),
            child: Image(
              image: ProfileImage(
                session.emojiPictures,
                emoji.id,
                isMoving: scope.moves(
                  context,
                  isPointedAt: _isPointedAt,
                  isLarge: widget.isLarge,
                ),
                side: ProfileImage.sideFor(
                  size * MediaQuery.devicePixelRatioOf(context),
                ),
              ),
              fit: BoxFit.contain,
              filterQuality: FilterQuality.medium,
              gaplessPlayback: _shown == emoji.id,
              excludeFromSemantics: true,
              frameBuilder: (_, image, frame, _) {
                if (frame != null) _shown = emoji.id;
                return _shown == emoji.id ? show(image) : name;
              },
              errorBuilder: (_, _, _) => name,
            ),
          ),
        ),
      ),
    );
  }
}
