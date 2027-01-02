import 'package:material_ui/material_ui.dart';

import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../state/settings.dart';
import '../theme/people_look.dart';
import '../theme/person_looks.dart';
import 'picture_frame.dart';
import 'profile_pictures.dart';
import 'profile_window.dart';

/// Gives everything below it, windows included, the pictures of the people that the
/// signed-in person shares a server with.
class ProfileScope extends InheritedNotifier<Session> {
  const ProfileScope({
    super.key,
    required Session? session,
    required this.motion,
    this.showsLooks = false,
    this.showsBanners = false,
    required super.child,
  }) : super(notifier: session);

  final PictureMotion motion;

  /// Whether names and pictures have the effects and frames that people chose.
  final bool showsLooks;
  final bool showsBanners;

  static ProfileScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ProfileScope>();

  /// The effect on a name. Null where names are plain.
  static NameEffect? effectOf(BuildContext context, String userId) =>
      NameEffect.named(_lookOf(context, userId)?.effect);

  /// The frame around a picture. Null where pictures are plain.
  static PictureFrame? frameOf(BuildContext context, String userId) =>
      PictureFrame.named(_lookOf(context, userId)?.frame);

  static ({String? effect, String? frame})? _lookOf(
    BuildContext context,
    String userId,
  ) {
    final scope = of(context);
    return scope == null ||
            !scope.showsLooks ||
            MediaQuery.highContrastOf(context) ||
            // Such a page has a style of its own for people.
            PeopleLook.of(context) != null
        ? null
        : scope.notifier?.lookOf(userId);
  }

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
      motion != oldWidget.motion ||
      showsLooks != oldWidget.showsLooks ||
      showsBanners != oldWidget.showsBanners ||
      super.updateShouldNotify(oldWidget);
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
    this.picture,
    this.size = 38,
    this.isLarge = false,
    this.opensProfile = false,
    this.takesFocus = true,
    this.showsFrame = true,
    this.ring,
  });

  final String id;
  final String name;

  /// The id of the picture, for someone who shares no server with the person yet.
  final String? picture;
  final double size;

  /// Whether it is what the person came to see, so that it moves without being pointed at.
  final bool isLarge;

  /// Whether a press shows the person's profile.
  final bool opensProfile;

  /// Whether the keyboard stops at it. For a long list with another way to the profile.
  final bool takesFocus;

  /// Whether it has the frame that the person chose, if it is large enough for one.
  final bool showsFrame;

  /// The color of a ring around the picture that says who talks. A frame that looks like it
  /// is left out, or its owner would seem to talk all the time.
  final Color? ring;

  @override
  State<PersonPicture> createState() => _PersonPictureState();
}

class _PersonPictureState extends State<PersonPicture> {
  bool _isPointedAt = false;

  /// The picture that has been on screen. While it starts or stops moving, it stays there.
  String? _shown;

  @override
  Widget build(BuildContext context) {
    final PersonPicture(:id, :name) = widget;
    final chosen = widget.showsFrame && widget.size >= FramedPicture.smallest
        ? ProfileScope.frameOf(context, id)
        : null;
    final ring = widget.ring;
    final frame =
        chosen != null &&
            ring != null &&
            context.palette.isFrameLike(chosen, ring)
        ? null
        : chosen;
    // The frame lies inside the room of the picture, so that nothing around it moves.
    final size = frame == null
        ? widget.size
        : widget.size * FramedPicture.inside;
    final scope = ProfileScope.of(context);
    final session = scope?.notifier;
    final picture = widget.picture ?? session?.pictureOf(id);
    final letter = Avatar(id: id, name: name, size: size);
    Widget result = letter;
    if (scope != null && session != null && picture != null) {
      final isMoving = scope.moves(
        context,
        isPointedAt: _isPointedAt,
        isLarge: widget.isLarge,
      );
      result = MouseRegion(
        onEnter: (_) => setState(() => _isPointedAt = true),
        onExit: (_) => setState(() => _isPointedAt = false),
        child: ClipRRect(
          borderRadius: Avatar.cornersOf(context, size),
          child: Image(
            image: ProfileImage(
              session.pictures,
              picture,
              isMoving: isMoving,
              side: ProfileImage.sideFor(
                size * MediaQuery.devicePixelRatioOf(context),
              ),
            ),
            width: size,
            height: size,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: _shown == picture,
            excludeFromSemantics: true,
            frameBuilder: (_, image, frame, _) {
              if (frame != null) _shown = picture;
              return _shown == picture ? image : letter;
            },
            errorBuilder: (_, _, _) => letter,
          ),
        ),
      );
    }
    if (PeopleLook.of(context) != null) result = BlackAndWhite(child: result);
    if (frame != null) {
      result = FramedPicture(frame: frame, size: widget.size, child: result);
    }
    if (context.dependOnInheritedWidgetOfExactType<PictureShade>()
        case final shade?) {
      result = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          color: shade.colour,
          borderRadius: Avatar.cornersOf(context, widget.size),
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
                borderRadius: Avatar.cornersOf(context, widget.size),
                onTap: open,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
