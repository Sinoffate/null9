import 'dart:async';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../call/tolerant_connectivity.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'call_return.dart';
import 'start_choice.dart';

/// Why Null9 did not start as the person chose.
@immutable
class StartNotice {
  const StartNotice(
    this.title,
    this.text, {
    this.isProblem = false,
    this.offersChoice = false,
  });

  final String title;
  final String text;

  /// Whether something is broken, and not only different than before.
  final bool isProblem;

  /// Whether only another choice helps.
  final bool offersChoice;
}

/// Goes to the channel that the person chose, each time they start Null9 themselves. After an
/// update that cut off a call, it goes back to that call instead.
///
/// It tries once. Later the person may have left the room, and others would see them in a call
/// that they don't know of.
class Starter extends ChangeNotifier {
  Starter(
    this._settings, {
    this._now = DateTime.now,
    this._isOffline = _hasNoConnection,
  });

  final Settings _settings;
  final DateTime Function() _now;
  final Future<bool> Function() _isOffline;

  /// How long the server may take to say what there is.
  static const patience = Duration(seconds: 20);

  /// How long the call panel says why the person is in the call.
  static const _reminds = Duration(minutes: 1);

  Session? _session;

  /// Whether the app has looked for a session already.
  var _isReady = false;
  var _isWanted = false;

  /// The call that an update cut off, for the next start. To set before [use].
  CutOffCall? cutOff;

  /// The same, while the person is being taken back to it. Null for the place they chose.
  CutOffCall? _goingBack;

  /// Where the person is being taken now.
  StartPlace? _place;
  DateTime? _end;
  Timer? _tooLate;
  Timer? _forget;
  String? _joinedId;
  var _shows = false;
  var _isDisposed = false;

  /// What to tell the person, until they close it.
  StartNotice? get notice => _notice;
  StartNotice? _notice;

  /// Whether the person is in their call only because Null9 started a moment ago.
  bool get hasJustJoined =>
      _joinedId != null && _joinedId == _session?.callChannel?.id;

  /// What to say while [hasJustJoined].
  String get reason => _reason;
  var _reason = '';

  /// Whether to bring the channel in front of its list now. Answers it once.
  bool takeShow() {
    final shows = _shows;
    _shows = false;
    return shows;
  }

  /// The person started Null9, and nothing else did. On a phone it can be running already.
  void personStarted() {
    if (!_isReady) {
      _isWanted = true;
    } else if (_session != null) {
      _begin();
    }
  }

  /// Follows whoever is signed in. To call once the app knows that, and with every change.
  void use(Session? session) {
    _stop();
    _forget?.cancel();
    _joinedId = null;
    _notice = null;
    _shows = false;
    _session = session;
    _isReady = true;
    // Whoever signed out starts afresh.
    if (session == null) cutOff = null;
    final isWanted = _isWanted;
    // Whoever has to sign in first is at the app already.
    _isWanted = false;
    if (isWanted && session != null) _begin();
    _tell();
  }

  void dismiss() {
    _notice = null;
    _tell();
  }

  void _begin() {
    final session = _session!;
    final back = switch (cutOff) {
      final call?
          when call.accountId == session.signedInId && call.counts(_now()) =>
        call,
      _ => null,
    };
    cutOff = null;
    final place =
        back?.place ??
        (session.triesLater
            ? _settings.startPlaceOf(session.signedInId)
            : null);
    if (place == null || session.hasCall) return;
    _stop();
    _notice = null;
    _place = place;
    _goingBack = back;
    session.openFirst(place.serverId, place.channelId);
    session.addListener(_look);
    if (place.joins) {
      _end = _now().add(patience);
      _tooLate = Timer(patience, _giveUp);
    }
    _look();
  }

  void _stop() {
    _session?.removeListener(_look);
    _tooLate?.cancel();
    _place = null;
    _end = null;
  }

  void _look() {
    final session = _session!;
    final place = _place;
    if (place == null) return;
    // They were faster, or changed their mind.
    if (session.hasCall ||
        _goingBack == null &&
            _settings.startPlaceOf(session.signedInId) != place) {
      return _stop();
    }
    // The computer can have slept meanwhile.
    final isLate = _end?.isBefore(_now()) ?? false;
    if (place.joins && (isLate || session.problem != null)) return _giveUp();
    if (!session.isLoaded) return;
    final server = session.detailsOf(place.serverId);
    if (server == null) {
      if (session.servers.any((one) => one.id == place.serverId)) return;
      return _say(_gone(place.channelName));
    }
    final channel = server.channels
        .where((one) => one.id == place.channelId)
        .firstOrNull;
    if (channel == null) return _say(_gone(place.channelName));
    if (!place.joins) {
      _stop();
      _keepName(place, channel);
      // They may have gone elsewhere while it loaded.
      if (session.channel?.id == channel.id) _show();
      return;
    }
    if (_refusal(server, channel) case final refusal?) return _say(refusal);
    if (!session.knowsCalls) return;
    _stop();
    _keepName(place, channel);
    // The server may not have noticed yet that the version before this one is gone.
    final isElsewhere = _goingBack == null
        ? session.isInSomeCall
        : session.isInCallOutside(channel.id);
    if (isElsewhere) {
      _show();
      return _say(
        StartNotice(
          'You are in a call on another device',
          'So Null9 only opened ${channel.name} here.',
        ),
      );
    }
    unawaited(_join(session, server, channel));
  }

  /// Another choice only helps if they chose this one.
  StartNotice _gone(String name) => _noMore('$name is gone');

  StartNotice _noMore(String title) => _goingBack == null
      ? StartNotice(
          title,
          'Choose another channel to start in.',
          offersChoice: true,
        )
      : StartNotice(title, 'You were in its call before the update.');

  StartNotice? _refusal(ServerDetails server, Channel channel) {
    final now = 'You can\'t join ${channel.name} now';
    if (server.timedOutUntil != null) {
      return StartNotice(now, 'You are in a timeout on ${server.name}.');
    }
    if (channel.isTakenOut) {
      return StartNotice(now, 'A moderator took you out of its call.');
    }
    return channel.may('connect') ? null : _closed(channel.name);
  }

  StartNotice _closed(String name) =>
      _noMore('You may not join $name any more');

  /// So that a message about it has the name that the person knows.
  void _keepName(StartPlace place, Channel channel) {
    if (_goingBack != null || channel.name == place.channelName) return;
    _settings.setStartPlace(_session!.signedInId, place.named(channel.name));
  }

  Future<void> _join(
    Session session,
    ServerDetails server,
    Channel channel,
  ) async {
    _show();
    final back = _goingBack;
    final isLate = !(back?.keepsMicrophone(_now()) ?? true);
    try {
      await (back == null
          ? session.joinMuted(channel)
          : session.joinAgain(
              channel,
              isMuted: back.isMuted || isLate,
              isDeafened: back.isDeafened,
            ));
    } on ApiException catch (error) {
      if (session != _session) return;
      switch (error.problem) {
        case ApiProblem.conflict:
          _say(
            StartNotice(
              '${channel.name} is full',
              'You can join once someone leaves.',
            ),
          );
        case ApiProblem.forbidden:
          _say(_closed(channel.name));
        case ApiProblem.notFound:
          _say(_gone(channel.name));
        case ApiProblem.offline || ApiProblem.notNull9:
          await _sayNoAnswer(session, server.name, channel.name);
        default:
          _say(
            StartNotice(
              'You are not in ${channel.name}',
              error.message,
              isProblem: true,
            ),
          );
      }
      return;
    }
    if (session != _session || session.callChannel?.id != channel.id) return;
    _joinedId = channel.id;
    _reason = back == null
        ? 'Joined when Null9 started'
        : isLate && !back.isMuted
        ? 'Back after the update, now muted'
        : 'Back after the update';
    _forget?.cancel();
    _forget = Timer(_reminds, () {
      _joinedId = null;
      _tell();
    });
    _tell();
  }

  void _giveUp() {
    final session = _session!;
    final place = _place;
    if (place == null) return;
    _stop();
    final server = session.servers
        .where((one) => one.id == place.serverId)
        .firstOrNull;
    unawaited(_sayNoAnswer(session, server?.name, place.channelName));
  }

  Future<void> _sayNoAnswer(
    Session session,
    String? serverName,
    String channelName,
  ) async {
    final isOffline = await _isOffline();
    if (session != _session || session.hasCall) return;
    _say(
      isOffline
          ? StartNotice(
              'This device is offline',
              'You are not in $channelName. Join it when you are online again.',
              isProblem: true,
            )
          : StartNotice(
              "${serverName ?? 'The server'} doesn't answer",
              'You are not in $channelName. Join it when the server is back.',
              isProblem: true,
            ),
    );
  }

  static Future<bool> _hasNoConnection() async {
    final found = await TolerantConnectivity(ConnectivityPlatform.instance)
        .checkConnectivity();
    return found.every((one) => one == ConnectivityResult.none);
  }

  void _show() {
    _shows = true;
    _tell();
  }

  void _say(StartNotice notice) {
    _stop();
    _notice = notice;
    _tell();
  }

  void _tell() {
    if (!_isDisposed) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _stop();
    _forget?.cancel();
    _session = null;
    super.dispose();
  }
}
