import 'dart:async';

import 'package:flutter/foundation.dart';

import '../call/call_service.dart';
import '../call/screen_part.dart';
import '../pause_card/pause_card.dart';
import '../state/settings.dart';

/// The frame around the part of a screen that this person shares or streams. While it is
/// being moved, and after the screen has changed, viewers see the pause card.
class ShareFrame extends ChangeNotifier {
  /// [_hasChannel] says whether a stream there is of this session, and not of another one.
  ShareFrame(
    this._calls,
    this._callState,
    this._card,
    this._settings, {
    required this._hasChannel,
  }) {
    _changes.addListener(_look);
    _card.stayWhile(() => _isMoving || framing == Framing.lost);
  }

  final CallService _calls;

  /// What counts as this person's call here, as for the pause card.
  final ValueListenable<CallState> _callState;
  final PauseCard _card;
  final Settings? _settings;
  final bool Function(String channelId) _hasChannel;
  late final _changes = Listenable.merge([_callState, _calls.streaming.state]);

  bool get _isStream => _calls.streaming.state.value.isOn;

  Framing get framing {
    final stream = _calls.streaming.state.value;
    if (!stream.isOn) return _callState.value.framing;
    return _hasChannel(stream.channelId ?? '') ? stream.framing : Framing.whole;
  }

  SharedPart? get _shared =>
      _isStream ? _calls.streaming.sharedPart : _calls.sharedPart;

  /// Whether the person is choosing another part now.
  bool get isMoving => _isMoving;
  var _isMoving = false;
  var _isOver = false;

  /// Whether the card goes once the person has chosen.
  bool get isCardOurs => _card.isAutomatic;

  void _look() {
    if (framing == Framing.lost) _cover();
  }

  void _cover() {
    if (_settings case final settings?) _card.coverByItself(settings);
  }

  /// Has [ask] let the person choose another part, or none. Viewers see nothing of the screen
  /// meanwhile, and after that only if the part counts.
  Future<void> move(Future<ScreenPart?> Function(SharedPart shared) ask) async {
    final shared = _shared;
    if (shared == null || _isMoving) return;
    _isMoving = true;
    _cover();
    notifyListeners();
    ScreenPart? part;
    try {
      part = await ask(shared);
    } finally {
      _isMoving = false;
      // It may have ended, and another one may have begun.
      if (_shared?.look == shared.look) {
        if (part != null) _shared!.place(part);
        if (framing == Framing.part) _card.uncoverByItself();
      }
      // The person can have signed out meanwhile.
      if (!_isOver) notifyListeners();
    }
  }

  @override
  void dispose() {
    _isOver = true;
    _changes.removeListener(_look);
    super.dispose();
  }
}
