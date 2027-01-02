import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../state/session.dart';
import '../state/settings.dart';
import 'start_choice.dart';

/// The call that an update cut off, to join again once Null9 runs again.
@immutable
class CutOffCall {
  const CutOffCall({
    required this.accountId,
    required this.place,
    required this.isMuted,
    required this.isDeafened,
    required this.at,
  });

  /// Null for anything that this app did not write.
  static CutOffCall? fromJson(Object? json) => switch (json) {
    {
      'account': final String accountId,
      'place': final Object place,
      'muted': final bool isMuted,
      'deafened': final bool isDeafened,
      'at': final int at,
    } =>
      switch (StartPlace.fromJson(place)) {
        final place? => CutOffCall(
          accountId: accountId,
          place: place,
          isMuted: isMuted,
          isDeafened: isDeafened,
          at: DateTime.fromMillisecondsSinceEpoch(at),
        ),
        null => null,
      },
    _ => null,
  };

  /// After this long, the person may have left the room. Others would see them in a call that
  /// they don't know of.
  static const _lasts = Duration(minutes: 10);

  /// After this long, they may no longer think of their microphone.
  static const _opens = Duration(minutes: 2);

  final String accountId;
  final StartPlace place;
  final bool isMuted;
  final bool isDeafened;

  /// When the update began.
  final DateTime at;

  bool counts(DateTime now) => _isWithin(_lasts, now);

  /// Whether the microphone may be as it was. Otherwise they come back muted.
  bool keepsMicrophone(DateTime now) => _isWithin(_opens, now);

  /// A time in the future means that a clock was wrong.
  bool _isWithin(Duration limit, DateTime now) {
    final since = now.difference(at);
    return !since.isNegative && since <= limit;
  }

  Map<String, Object> toJson() => {
    'account': accountId,
    'place': place.toJson(),
    'muted': isMuted,
    'deafened': isDeafened,
    'at': at.millisecondsSinceEpoch,
  };
}

/// Keeps a call over a restart. It never leaves this device.
extension CutOffCalls on Settings {
  static const _call = 'start.cut_off_call';

  void keepCall(CutOffCall? call) {
    if (call == null && choice<String>(_call) == null) return;
    setChoice(_call, call == null ? null : jsonEncode(call.toJson()));
  }

  /// The call that the last run was in, if that ended for an update a moment ago. Forgets it,
  /// so that it counts for one start.
  CutOffCall? takeCall(DateTime now) {
    final text = choice<String>(_call);
    if (text == null) return null;
    keepCall(null);
    try {
      final call = CutOffCall.fromJson(jsonDecode(text));
      return call != null && call.counts(now) ? call : null;
    } on FormatException {
      return null;
    }
  }
}

/// Lets an update happen during a call: leaves it, and has the next start join it again.
abstract interface class CallReturn {
  /// Whether the call of this device is one that Null9 can come back to.
  bool get isPossible;

  /// Whether the person shares or records something, which does not come back.
  bool get endsMore;

  /// Writes down the call as it is now, or that there is none. Done once it is on the disk.
  Future<void> keep();

  /// The update did not happen, so the next start joins nothing.
  void forget();

  Future<void> leave();

  /// Joins the call that [leave] left, because Null9 goes on after all.
  Future<void> comeBack();
}

class SessionCallReturn implements CallReturn {
  SessionCallReturn(
    this._settings, {
    required this._session,
    this._now = DateTime.now,
  });

  final Settings _settings;
  final Session? Function() _session;
  final DateTime Function() _now;

  /// A part of leaving that hangs must not hold up the update.
  static const _patience = Duration(seconds: 10);

  CutOffCall? _left;
  var _isKept = false;

  @override
  bool get isPossible => _session()?.callChannel != null;

  @override
  bool get endsMore {
    final calls = _session()?.calls;
    if (calls == null) return false;
    final state = calls.state.value;
    return state.ownRecording != null ||
        state.shares.any((share) => share.isMine) ||
        calls.cameras.isOn ||
        calls.streaming.state.value.isOn;
  }

  @override
  Future<void> keep() {
    final session = _session();
    final call = session?.callToKeep;
    // The state of a call also changes whenever someone talks.
    if (_isKept &&
        call?.channel.id == _left?.place.channelId &&
        call?.isMuted == _left?.isMuted &&
        call?.isDeafened == _left?.isDeafened) {
      return _settings.whenSaved();
    }
    _isKept = true;
    _left = call == null
        ? null
        : CutOffCall(
            accountId: session!.signedInId,
            place: StartPlace(
              joins: true,
              serverId: call.serverId,
              channelId: call.channel.id,
              channelName: call.channel.name,
            ),
            isMuted: call.isMuted,
            isDeafened: call.isDeafened,
            at: _now(),
          );
    _settings.keepCall(_left);
    return _settings.whenSaved();
  }

  @override
  void forget() {
    _isKept = false;
    _settings.keepCall(null);
  }

  @override
  Future<void> leave() async {
    try {
      await _session()?.leaveCall().timeout(_patience);
    } on Exception catch (error) {
      // The app closes in a moment, and that ends the call too.
      debugPrint('Leaving for an update: ${error.runtimeType}');
    }
  }

  @override
  Future<void> comeBack() async {
    final left = _left;
    final session = _session();
    if (left == null || session == null || session.hasCall) return;
    final channel = session.loadedChannel(left.place.channelId);
    if (channel == null) return;
    await session.joinAgain(
      channel,
      isMuted: left.isMuted,
      isDeafened: left.isDeafened,
    );
  }
}
