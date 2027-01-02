import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../activity/game_sharing.dart';
import '../call/call_service.dart';
import '../game_settings/game_switcher.dart';
import '../interfaces/app_interface.dart';
import '../state/settings.dart';
import 'season.dart';

/// Knows which season shows today, and whether it has to stand still because something else
/// needs the computer.
///
/// It never looks for games by itself. It only hears of one when the person already lets
/// Null9 look, to show others what they play or for settings of its own. Any other game is in
/// front of Null9, where nothing moves either.
class SeasonWatch extends ChangeNotifier {
  SeasonWatch(
    this._settings,
    this._calls, {
    this._games,
    this._switcher,
    this._powerSaving,
    this._clock = DateTime.now,
  }) {
    _settings.addListener(_update);
    _calls.state.addListener(_update);
    _calls.streaming.state.addListener(_update);
    _games?.addListener(_update);
    _switcher?.addListener(_update);
    _update();
  }

  final Settings _settings;
  final CallService _calls;
  final GameSharing? _games;
  final GameSwitcher? _switcher;

  /// Says whether the phone saves power, now and whenever that changes. Null on a computer.
  final Stream<bool>? _powerSaving;
  final DateTime Function() _clock;

  /// What shows today, or null.
  Season? get season => _season;
  Season? _season;

  /// Whether it stands still for now.
  bool get isResting => _isResting;
  bool _isResting = false;

  Timer? _tomorrow;
  StreamSubscription<bool>? _fromPower;
  bool _savesPower = false;

  /// How long drawing one picture may take. A graphics card needs a few milliseconds. Without
  /// one, the processor draws the whole window, and a few flakes would keep it busy.
  static const mostForPicture = Duration(milliseconds: 20);

  /// How many pictures it looks at, and how long it rests if they took too long. Something
  /// else may have kept the computer busy, so then it tries again.
  static const picturesToJudge = 15;
  static const slowRest = Duration(minutes: 10);

  bool _isTiming = false;
  final _times = <Duration>[];

  /// Runs while drawing takes too long here.
  Timer? _slow;

  /// The state of a call changes many times a second, and few of those matter here.
  void _update() {
    final now = _clock();
    // The other interfaces draw worlds of their own.
    final season = _settings.hasAnySeason && chosenInterface(_settings) == null
        ? _settings.seasonOn(YearDay.of(now.month, now.day)!)
        : null;
    _watchClock(now);
    _watchPower(season != null);
    final isResting =
        season != null &&
        (_slow != null ||
            _savesPower ||
            _calls.streaming.state.value.isOn ||
            _calls.state.value.shares.any((share) => share.isMine) ||
            (_games?.seesGame ?? false) ||
            _switcher?.playing != null);
    _watchPictures(season != null && !isResting);
    if (season == _season && isResting == _isResting) return;
    _season = season;
    _isResting = isResting;
    notifyListeners();
  }

  void _watchClock(DateTime now) {
    if (!_settings.hasAnySeason) {
      _tomorrow?.cancel();
      _tomorrow = null;
      return;
    }
    if (_tomorrow?.isActive ?? false) return;
    // At least once an hour, because a timer stands still while a computer sleeps.
    final left = DateTime(now.year, now.month, now.day + 1).difference(now);
    const hour = Duration(hours: 1);
    _tomorrow = Timer(left < hour ? left : hour, _update);
  }

  void _watchPictures(bool isMoving) {
    if (isMoving == _isTiming) return;
    _isTiming = isMoving;
    _times.clear();
    final scheduler = SchedulerBinding.instance;
    isMoving
        ? scheduler.addTimingsCallback(_onTimings)
        : scheduler.removeTimingsCallback(_onTimings);
  }

  void _onTimings(List<FrameTiming> timings) {
    _times.addAll(timings.map((one) => one.rasterDuration));
    if (_times.length < picturesToJudge) return;
    // Half of them, so that a few slow ones don't count.
    final middle = (_times..sort())[_times.length ~/ 2];
    _times.clear();
    if (middle <= mostForPicture) return;
    _slow = Timer(slowRest, () {
      _slow = null;
      _update();
    });
    _update();
  }

  void _watchPower(bool isNeeded) {
    if (!isNeeded) {
      unawaited(_fromPower?.cancel());
      _fromPower = null;
      _savesPower = false;
      return;
    }
    _fromPower ??= _powerSaving?.listen((savesPower) {
      _savesPower = savesPower;
      _update();
    });
  }

  @override
  void dispose() {
    _settings.removeListener(_update);
    _calls.state.removeListener(_update);
    _calls.streaming.state.removeListener(_update);
    _games?.removeListener(_update);
    _switcher?.removeListener(_update);
    _tomorrow?.cancel();
    _slow?.cancel();
    _watchPictures(false);
    unawaited(_fromPower?.cancel());
    super.dispose();
  }
}

/// Hands today's season to the messages below it. Only the normal view has one.
class SeasonScope extends InheritedNotifier<SeasonWatch> {
  const SeasonScope({
    super.key,
    required SeasonWatch watch,
    required super.child,
  }) : super(notifier: watch);

  static SeasonWatch? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SeasonScope>()?.notifier;
}
