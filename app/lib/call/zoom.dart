/// How what this person shares is shown to everyone who watches.
enum Zooming {
  /// This share can't be enlarged.
  impossible,

  /// Viewers see all of it.
  off,

  /// Viewers see the part around the mouse, twice as large.
  on;

  bool get isPossible => this != impossible;
  bool get isOn => this == on;
}
