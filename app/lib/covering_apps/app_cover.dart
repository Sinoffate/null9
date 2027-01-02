import 'dart:async';

import 'package:flutter/foundation.dart';

import '../call/call_service.dart';
import '../pause_card/pause_card.dart';
import '../state/settings.dart';
import 'app_list.dart';

/// Shows viewers the pause card while an app of the person's list is open on the screen that
/// they share. The share part lets nothing of the screen out meanwhile, whatever happens here.
class AppCover extends ChangeNotifier {
  /// [_hasChannel] says whether a stream there is of this session, and not of another one.
  AppCover(
    this._calls,
    this._callState,
    this._card,
    this._settings, {
    required this._hasChannel,
  }) {
    _changes.addListener(_look);
    _settings?.addListener(_takeList);
    _card.stayWhile(() => check.isOpen || check.isFailed);
    _takeList();
  }

  final CallService _calls;

  /// What counts as this person's call here, as for the pause card.
  final ValueListenable<CallState> _callState;
  final PauseCard _card;
  final Settings? _settings;
  final bool Function(String channelId) _hasChannel;
  late final _changes = Listenable.merge([_callState, _calls.streaming.state]);

  /// The apps that count now.
  List<CoveringApp> get apps => _apps;
  List<CoveringApp> _apps = const [];

  ScreenCheck get check {
    final stream = _calls.streaming.state.value;
    if (!stream.isOn) return _callState.value.check;
    return _hasChannel(stream.channelId ?? '')
        ? stream.check
        : ScreenCheck.none;
  }

  /// Whether nobody looks for the apps in what the person shares now, because it began before
  /// there was a list, or is no whole screen.
  bool get isLate =>
      _apps.isNotEmpty && _card.canCover && check == ScreenCheck.none;

  /// Whether viewers have just begun to see the screen again.
  bool get isBack => _back != null;
  Timer? _back;
  var _wasHidden = false;

  void _takeList() {
    final settings = _settings;
    final apps = settings != null && settings.triesLater
        ? AppList.of(settings)
        : const <CoveringApp>[];
    if (listEquals(apps, _apps)) return;
    _apps = List.unmodifiable(apps);
    _calls.coverFor(_apps);
    notifyListeners();
  }

  void _look() {
    final check = this.check;
    if (check.isOpen || check.isFailed) {
      _wasHidden = true;
      _endNotice();
      if (_settings case final settings? when check.isOpen) {
        _card.coverByItself(settings);
      }
      return;
    }
    if (!_wasHidden) return;
    _wasHidden = false;
    _card.uncoverByItself();
    // The person's own card stays, and nothing is left to say once the share is over.
    if (!_card.canCover || _card.covering.isOn) return;
    _back = Timer(const Duration(seconds: 5), _endNotice);
    notifyListeners();
  }

  void _endNotice() {
    if (_back == null) return;
    _back!.cancel();
    _back = null;
    notifyListeners();
  }

  /// Looks again after a check that failed.
  void checkAgain() => _calls.streaming.state.value.isOn
      ? _calls.streaming.checkAgain()
      : _calls.checkAgain();

  @override
  void dispose() {
    _changes.removeListener(_look);
    _settings?.removeListener(_takeList);
    _back?.cancel();
    super.dispose();
  }
}
