import 'dart:async';

import 'package:flutter/foundation.dart';

import '../call/call_service.dart';
import '../state/settings.dart';

/// Where this person hears the others from, on the server that they are in a call on. It
/// stays on this device: neither the server nor anyone else learns it.
class PeoplePlaces extends ChangeNotifier {
  /// The [server] is the id of the one with the call, or null outside one. With [state],
  /// only while the call there is the one that they are for. Those whom [canKeep] denies have
  /// their place until the call ends.
  PeoplePlaces(
    this._calls,
    this._settings, {
    required this._server,
    ValueListenable<CallState>? state,
    bool Function(String userId)? canKeep,
  }) : _state = state ?? _calls.state,
       _canKeep = canKeep ?? ((_) => true) {
    _state.addListener(_update);
    _calls.placingProblem.addListener(notifyListeners);
    _settings.addListener(_update);
    _update();
  }

  /// In degrees from the middle. Straight to the side is 90, and hard to tell from behind.
  static const farthest = 85.0;

  /// How far the arrows move someone.
  static const step = 15.0;

  static const _prefix = 'place.';
  static const _on = '${_prefix}on';

  /// Removes what was kept about everyone.
  static void forget(Settings settings) => settings.dropChoices(_prefix);

  final CallService _calls;
  final Settings _settings;
  final String? Function() _server;
  final ValueListenable<CallState> _state;
  final bool Function(String userId) _canKeep;

  /// The places of those who are not kept, by user id.
  final _forNow = <String, double>{};

  /// What was chosen and not kept yet, by user id.
  final _moving = <String, double>{};

  /// Where those stand who were never placed on this server, until this is turned on.
  var _planned = const <String, double>{};

  var _people = const <CallPerson>[];
  String? _newest;
  bool _isUpdating = false;

  /// Whether the app shows anything of this. It is for a version after 0.5.0.
  bool get isOffered => _calls.canPlacePeople && _settings.triesLater;

  bool get isOn => isOffered && (_settings.choice<bool>(_on) ?? false);

  /// Turning it on gives a place to everyone who has none, and evenly if nobody has one.
  set isOn(bool isOn) {
    _settings.setChoice(_on, isOn ? true : null);
    unawaited(_calls.lookAtPlaces());
  }

  PlacingProblem? get problem => _calls.placingProblem.value;

  /// Looks again whether placing works, such as after another speaker was plugged in.
  Future<void> look() => _calls.lookAtPlaces();

  /// The others in the call. Someone who is here with two devices is one person.
  List<CallPerson> get people => _people;

  /// Who took a place last, because they were never placed on this server before.
  CallPerson? get newest =>
      _people.where((person) => person.userId == _newest).firstOrNull;

  /// In degrees, from the left below 0 to the right.
  double of(String userId) =>
      _moving[userId] ?? _kept(userId) ?? _planned[userId] ?? 0;

  double? _kept(String userId) =>
      _forNow[userId] ??
      _settings
          .choice<num>('$_prefix${_server()}.$userId')
          ?.toDouble()
          .clamp(-farthest, farthest);

  void _keep(String userId, double degrees) {
    final place = degrees.roundToDouble().clamp(-farthest, farthest);
    if (_canKeep(userId)) {
      _settings.setChoice('$_prefix${_server()}.$userId', place);
    } else {
      _forNow[userId] = place;
      _update();
    }
  }

  /// Moves someone for now, such as while they are dragged. It is heard at once.
  void move(String userId, double degrees) {
    _moving[userId] = degrees.clamp(-farthest, farthest);
    _update();
  }

  /// Keeps where someone was moved to.
  void keep(String userId) {
    if (_moving.remove(userId) case final degrees?) _keep(userId, degrees);
  }

  /// Moves someone by one [step] to the left or the right.
  void nudge(String userId, {required bool toTheLeft}) =>
      _keep(userId, of(userId) + (toTheLeft ? -step : step));

  void spreadEvenly() {
    final people = [..._people]
      ..sort((one, other) => of(one.userId).compareTo(of(other.userId)));
    _change({
      for (final (i, person) in people.indexed)
        person.userId: evenly(i, people.length),
    });
  }

  void putAllInTheMiddle() =>
      _change({for (final person in _people) person.userId: 0});

  /// Tells the call once, and not after each person.
  void _change(Map<String, double> places) {
    _isUpdating = true;
    _moving.clear();
    places.forEach(_keep);
    _isUpdating = false;
    _update();
  }

  /// The place of one of [count] people who stand evenly.
  static double evenly(int index, int count) =>
      count < 2 ? 0 : farthest * (2 * index / (count - 1) - 1);

  /// The place farthest from everyone who stands at [taken].
  static double largestGap(Iterable<double> taken) {
    final places = [...taken]..sort();
    if (places.isEmpty) return 0;
    var (best, room) = (-farthest, places.first + farthest);
    void look(double place, double distance) {
      if (distance > room) (best, room) = (place, distance);
    }

    for (var i = 1; i < places.length; i++) {
      look((places[i - 1] + places[i]) / 2, (places[i] - places[i - 1]) / 2);
    }
    look(farthest, farthest - places.last);
    return best;
  }

  /// Such as "A little left".
  static String inWords(double degrees) {
    final side = degrees < 0 ? 'left' : 'right';
    return switch (degrees.abs()) {
      < 8 => 'In the middle',
      < 30 => 'A little $side',
      < 70 => side == 'left' ? 'Left' : 'Right',
      _ => 'Far $side',
    };
  }

  void _update() {
    if (_isUpdating) return;
    _isUpdating = true;
    _calls.preparesPlaces = isOffered;
    if (_state.value.phase == CallPhase.idle) _forNow.clear();
    final seen = <String>{};
    _people = [
      if (_server() != null)
        for (final person in _state.value.people)
          if (!person.isMe && seen.add(person.userId)) person,
    ];
    _planned = _planForNewcomers();
    if (isOn) {
      _planned.forEach(_keep);
      _planned = const {};
    }
    unawaited(
      _calls.setPlaces(
        isOn
            ? {for (final person in _people) person.userId: of(person.userId)}
            : null,
      ),
    );
    _isUpdating = false;
    notifyListeners();
  }

  Map<String, double> _planForNewcomers() {
    final taken = [
      for (final person in _people)
        if (_kept(person.userId) case final degrees?)
          _moving[person.userId] ?? degrees,
    ];
    final fresh = [
      for (final person in _people)
        if (_kept(person.userId) == null) person.userId,
    ];
    if (taken.isEmpty) {
      return {
        for (final (i, userId) in fresh.indexed)
          userId: evenly(i, fresh.length),
      };
    }
    final planned = <String, double>{};
    for (final userId in fresh) {
      taken.add(planned[userId] = largestGap(taken));
      if (isOn) _newest = userId;
    }
    return planned;
  }

  @override
  void dispose() {
    _state.removeListener(_update);
    _calls.placingProblem.removeListener(notifyListeners);
    _settings.removeListener(_update);
    super.dispose();
  }
}
