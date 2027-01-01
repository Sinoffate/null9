import 'package:flutter/widgets.dart';

import '../state/settings.dart';

/// What the tour shows, in this order.
enum TourStop {
  talk('Talk'),
  write('Write'),
  share('Share'),
  settings('Settings');

  const TourStop(this.title);

  final String title;

  /// One sentence. On a [isPhone], the box for messages is on a page of its own. An interface
  /// without the usual places has all of them in one window, which [isList] means.
  String words({required bool isPhone, bool isList = false}) => switch (this) {
    talk => 'Press a voice channel to join it and talk with everyone there.',
    write when isPhone || isList =>
      'Press a text channel to read and write messages.',
    write => 'Everyone who sees this channel can read what you write here.',
    share when isList =>
      'Show your screen on the page Streams, or with Share while you are in a '
          'call.',
    share => 'Show your screen here, or with Share while you are in a call.',
    settings when isList =>
      'Choose your microphone and the look in Settings, and see this tour again '
          'under Updates.',
    settings =>
      'Choose your microphone and the look here, and see this tour again under '
          'Updates.',
  };
}

/// A few notes that show someone new where things are. Nobody learns who skipped them.
class Tour extends ChangeNotifier {
  Tour(this._settings) : _isOn = _settings.isTourDue;

  final Settings _settings;
  final _places = <_TourTargetState>{};

  bool _isOn;
  List<TourStop> _stops = const [];
  int _at = 0;

  /// Whether there is a note to show, now or as soon as nothing else is in front.
  bool get isOn => _isOn;
  bool get hasBegun => _stops.isNotEmpty;

  List<TourStop> get stops => _stops;
  int get at => _at;
  TourStop? get stop => _stops.elementAtOrNull(_at);
  bool get isLast => _at >= _stops.length - 1;

  /// Shows it from the first note, because the person asked for it.
  void again() {
    _isOn = true;
    _stops = const [];
    _at = 0;
    notifyListeners();
  }

  /// Shows the first of [stops], which may still change until the person goes on. From here
  /// on it never comes back by itself, also if Null9 closes before its end.
  void begin(List<TourStop> stops) {
    if (!hasBegun) _settings.tourSeen();
    _stops = stops;
    notifyListeners();
  }

  void next() {
    if (isLast) return end();
    _at++;
    notifyListeners();
  }

  void end() {
    if (!_isOn) return;
    _isOn = false;
    _stops = const [];
    _at = 0;
    notifyListeners();
  }

  /// What stands on screen for [stop].
  BuildContext? placeOf(TourStop stop) {
    for (final place in _places) {
      final box = place.context.findRenderObject();
      if (place.widget.stop == stop && box is RenderBox && box.hasSize) {
        return place.context;
      }
    }
    return null;
  }
}

/// Gives everything below it the [Tour].
class TourScope extends InheritedNotifier<Tour> {
  const TourScope({
    super.key,
    required Tour tour,
    required this.isInCall,
    required this.onAgain,
    required super.child,
  }) : super(notifier: tour);

  final bool isInCall;

  /// Shows it again. Null without a server to show it on.
  final VoidCallback? onAgain;

  /// Null where there is none, such as before the sign-in.
  static TourScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TourScope>();

  @override
  bool updateShouldNotify(TourScope oldWidget) =>
      super.updateShouldNotify(oldWidget) ||
      oldWidget.isInCall != isInCall ||
      (oldWidget.onAgain == null) != (onAgain == null);
}

/// What a note of the tour points at. Null for [stop] in a row that is none of them.
class TourTarget extends StatefulWidget {
  const TourTarget({super.key, required this.stop, required this.child});

  final TourStop? stop;
  final Widget child;

  @override
  State<TourTarget> createState() => _TourTargetState();
}

class _TourTargetState extends State<TourTarget> {
  Tour? _tour;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Nothing here changes with the tour, so this does not depend on it.
    final tour = context.getInheritedWidgetOfExactType<TourScope>()?.notifier;
    if (tour == _tour) return;
    _tour?._places.remove(this);
    _tour = tour?.._places.add(this);
  }

  @override
  void dispose() {
    _tour?._places.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
