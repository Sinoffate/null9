import 'package:flutter/foundation.dart';

import '../theme/look.dart';

/// What someone put behind the messages of a channel, for everyone who opens it: one of the
/// app's drawings or a picture.
@immutable
class ChannelBackground {
  const ChannelBackground.scene(this.scene) : pictureId = null;
  const ChannelBackground.picture(String this.pictureId) : scene = Scene.none;

  /// Null for nothing, and for what this version of the app doesn't know.
  static ChannelBackground? read(Object? json) => switch (json) {
    {'picture': final String id} => ChannelBackground.picture(id),
    {'scene': final String name} => switch (Scene.values.asNameMap()[name]) {
      null || Scene.none => null,
      final scene => ChannelBackground.scene(scene),
    },
    _ => null,
  };

  /// [Scene.none] for a picture.
  final Scene scene;

  /// Under which the server has the picture. Another picture has another one.
  final String? pictureId;

  String get name => pictureId == null ? sceneNames[scene]! : 'A picture';

  @override
  bool operator ==(Object other) =>
      other is ChannelBackground &&
      other.scene == scene &&
      other.pictureId == pictureId;

  @override
  int get hashCode => Object.hash(scene, pictureId);
}

/// What people call the drawings.
const sceneNames = {
  Scene.none: 'None',
  Scene.aurora: 'Aurora',
  Scene.petals: 'Blossom',
  Scene.rain: 'Code rain',
  Scene.contours: 'Map lines',
  Scene.peaks: 'Mountains',
  Scene.grid: 'Neon grid',
  Scene.city: 'Night city',
  Scene.waves: 'Sea',
  Scene.embers: 'Sparks',
  Scene.stars: 'Stars',
};

/// What people call a background that the server has as [word]. One that this version of the
/// app doesn't know keeps the server's word.
String backgroundName(Object? word) => word == 'picture'
    ? 'A picture'
    : sceneNames[Scene.values.asNameMap()[word]] ?? '$word';
