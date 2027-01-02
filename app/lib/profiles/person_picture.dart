import 'package:material_ui/material_ui.dart';

import '../files/picture_motion.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/people_look.dart';
import 'profile_pictures.dart';
import 'profile_window.dart';

/// Gives everything below it, windows included, the pictures of the people that the
/// signed-in person shares a server with.
class ProfileScope extends InheritedNotifier<Session> {
  const ProfileScope({
    super.key,
    required Session? session,
    required this.motion,
    required super.child,
  }) : super(notifier: session);

  final PictureMotion motion;

  static ProfileScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ProfileScope>();

  /// Whether a picture moves now. [isLarge] is for one that the person came to see.
  bool moves(
    BuildContext context, {
    required bool isPointedAt,
    bool isLarge = false,
  }) =>
      !MediaQuery.disableAnimationsOf(context) &&
      switch (motion) {
        PictureMotion.always => true,
        PictureMotion.pointedAt => isLarge || isPointedAt,
        PictureMotion.never => false,
      };

  @override
  bool updateShouldNotify(ProfileScope oldWidget) =>
      motion != oldWidget.motion || super.updateShouldNotify(oldWidget);
}

/// Lies over every picture below it, where an interface is too dark for bright ones.
class PictureShade extends InheritedWidget {
  const PictureShade({super.key, required this.colour, required super.child});

  final Color colour;

  @override
  bool updateShouldNotify(PictureShade old) => old.colour != colour;
}

/// The picture that someone chose for themselves, or their letter without one.
///
/// It is no proof of who someone is, because anyone can copy a picture. Where people
/// check that, use a plain [Avatar].
class PersonPicture extends StatefulWidget {
  const PersonPicture({
    super.key,
    required this.id,
    required this.name,
    this.size = 38,
    this.isLarge = false,
    this.motionButton,
    this.opensProfile = false,
    this.takesFocus = true,
  });

  final String id;
  final String name;
  final double size;

  /// Whether it is what the person came to see, so that it moves without being pointed at.
  final bool isLarge;

  /// Stands on a picture that could move, to let it.
  final Widget? motionButton;

  /// Whether a press shows the person's profile.
  final bool opensProfile;

  /// Whether the keyboard stops at it. For a long list with another way to the profile.
  final bool takesFocus;

  @override
  State<PersonPicture> createState() => _PersonPictureState();
}

class _PersonPictureState extends State<PersonPicture> {
  bool _isPointedAt = false;

  /// The picture that has been on screen. While it starts or stops moving, it stays there.
  String? _shown;

  @override
  Widget build(BuildContext context) {
    final PersonPicture(:id, :name, :size) = widget;
    final scope = ProfileScope.of(context);
    final session = scope?.notifier;
    final picture = session?.pictureOf(id);
    final letter = Avatar(id: id, name: name, size: size);
    Widget result = letter;
    if (scope != null && session != null && picture != null) {
      final isMoving = scope.moves(
        context,
        isPointedAt: _isPointedAt,
        isLarge: widget.isLarge,
      );
      final provider = ProfileImage(
        session.pictures,
        picture,
        isMoving: isMoving,
        side: ProfileImage.sideFor(
          size * MediaQuery.devicePixelRatioOf(context),
        ),
      );
      result = MouseRegion(
        onEnter: (_) => setState(() => _isPointedAt = true),
        onExit: (_) => setState(() => _isPointedAt = false),
        child: ClipRRect(
          borderRadius: Avatar.cornersOf(context, size),
          child: Image(
            image: provider,
            width: size,
            height: size,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: _shown == picture,
            excludeFromSemantics: true,
            frameBuilder: (context, image, frame, _) {
              if (frame != null) _shown = picture;
              if (_shown != picture) return letter;
              final button = widget.motionButton;
              if (button == null) return image;
              if (isMoving) {
                PictureMotionControl.sawFrame(
                  context,
                  frame,
                  of: provider.frames,
                );
              }
              return provider.frames < 2
                  ? image
                  : Stack(
                      children: [
                        image,
                        Positioned(left: 3, bottom: 3, child: button),
                      ],
                    );
            },
            errorBuilder: (_, _, _) => letter,
          ),
        ),
      );
    }
    if (PeopleLook.of(context) != null) result = BlackAndWhite(child: result);
    if (context.dependOnInheritedWidgetOfExactType<PictureShade>()
        case final shade?) {
      result = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          color: shade.colour,
          borderRadius: Avatar.cornersOf(context, size),
        ),
        child: result,
      );
    }
    if (!widget.opensProfile || session == null || !hasProfile(session, id)) {
      return result;
    }
    void open() => showProfile(context, id);
    return Semantics(
      container: true,
      button: true,
      label: id == session.account.id ? 'Your profile' : 'Profile of $name',
      onTap: open,
      excludeSemantics: true,
      child: Stack(
        children: [
          result,
          Positioned.fill(
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                canRequestFocus: widget.takesFocus,
                borderRadius: Avatar.cornersOf(context, size),
                onTap: open,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
