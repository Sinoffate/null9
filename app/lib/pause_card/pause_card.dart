import 'dart:async';

import 'package:flutter/foundation.dart';

import '../call/call_service.dart';
import '../call/cover.dart';
import '../call/streaming.dart';
import '../state/settings.dart';
import 'card_design.dart';

/// Puts the pause card over what this person shares or streams, and takes it away.
class PauseCard {
  /// [callState] is what counts as this person's call here, which is [CallService.state]
  /// unless the call on this device can belong to someone else.
  PauseCard(this._calls, [ValueListenable<CallState>? callState])
    : _callState = callState ?? _calls.state;

  final CallService _calls;
  final ValueListenable<CallState> _callState;

  /// The newest card that was drawn, so that the next press waits for nothing.
  (CardDesign, CoverPicture?)? _drawn;

  /// Counts presses, so that a card drawn too late is left out.
  int _turn = 0;

  StreamState get _stream => _calls.streaming.state.value;
  CallState get _call => _callState.value;

  /// Whether they share something that can have the card. What comes from OBS can't,
  /// because Null9 passes it on as it is.
  bool get canCover => switch (_stream.phase) {
    StreamPhase.live || StreamPhase.reconnecting => true,
    StreamPhase.starting => false,
    StreamPhase.off =>
      !_call.isStreaming && _call.shares.any((share) => share.isMine),
  };

  final _reasons = <bool Function()>[];

  /// Nobody takes the card away while [reason] holds, whatever asks for it.
  void stayWhile(bool Function() reason) => _reasons.add(reason);

  /// Whether viewers must not see the screen again now.
  bool get mustStay => _reasons.any((holds) => holds());

  /// Whether [uncover] does something.
  bool get canUncover => covering.isOn && !mustStay;

  /// Whether the card came by itself, and goes that way too. The person's own one stays.
  bool get isAutomatic => _isAutomatic && covering.isOn;
  var _isAutomatic = false;

  /// What viewers see now. See [CallState.covering].
  Covering get covering => _stream.isOn ? _stream.covering : _call.covering;

  /// Completes with true once viewers see nothing of the screen for sure, or with false if
  /// the card was taken away first.
  /// Also with false after [patience].
  Future<bool> whenDone(Duration patience) {
    final done = Completer<bool>();
    Timer? timer;
    final changes = Listenable.merge([_callState, _calls.streaming.state]);
    void look() {
      if (covering == Covering.coming && (timer?.isActive ?? true)) return;
      timer?.cancel();
      changes.removeListener(look);
      if (!done.isCompleted) done.complete(covering.isDone);
    }

    timer = Timer(patience, look);
    changes.addListener(look);
    look();
    return done.future;
  }

  /// Draws the card as [settings] say.
  Future<CoverPicture?> getReady(Settings settings) async {
    final design = CardDesign.of(settings);
    if (_drawn case (final drawn, final picture) when drawn == design) {
      return picture;
    }
    final picture = await design.draw(settings);
    _drawn = (design, picture);
    return picture;
  }

  /// Lets go of the drawn card, which takes 8 megabytes.
  void forget() => _drawn = null;

  /// Covers at once. If the card still has to be drawn, its color comes first.
  Future<void> cover(Settings settings) {
    _isAutomatic = false;
    return _cover(settings);
  }

  /// Covers for a reason of [stayWhile], unless there is a card already.
  void coverByItself(Settings settings) {
    if (covering.isOn || !canCover) return;
    _isAutomatic = true;
    unawaited(_cover(settings));
  }

  /// Takes away what [coverByItself] put there, once no reason is left.
  void uncoverByItself() {
    if (isAutomatic) uncover();
  }

  Future<void> _cover(Settings settings) async {
    if (!canCover) return;
    final turn = ++_turn;
    final design = CardDesign.of(settings);
    void put([CoverPicture? picture]) => _put(
      Cover(
        color: design.coverColor,
        picture: picture,
        keepsSound: CardDesign.keepsSound(settings),
      ),
    );
    if (_drawn case (final drawn, final picture) when drawn == design) {
      return put(picture);
    }
    put();
    final picture = await getReady(settings);
    if (turn != _turn || picture == null || !canCover || !covering.isOn) return;
    put(picture);
  }

  /// Viewers see the screen again, unless it [mustStay] hidden.
  void uncover() {
    if (!canUncover) return;
    _isAutomatic = false;
    _turn++;
    _put(null);
  }

  void _put(Cover? cover) =>
      _stream.isOn ? _calls.streaming.cover(cover) : _calls.cover(cover);
}
