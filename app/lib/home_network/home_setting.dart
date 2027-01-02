import 'home_place.dart';

/// Whether a server works in its home network without internet, as its host sees it.
class HomeSetting {
  const HomeSetting({this.place, this.hasSpare = false});

  factory HomeSetting.fromJson(Map<String, Object?> json) => HomeSetting(
    place: switch (json['at']) {
      final Map<String, Object?> at => HomePlace.fromJson(at),
      _ => null,
    },
    hasSpare: json['has_spare'] as bool,
  );

  /// Null while it is off.
  final HomePlace? place;

  /// Both machines could take new messages without internet, so it can't be on then.
  final bool hasSpare;
}
