import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../notifications/phone_notifications.dart';
import '../screens/channel_list.dart' show channelSections;
import '../screens/parts.dart' show Avatar;
import '../state/app_model.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'widget_system.dart';

export 'widget_system.dart' show JoinFromWidget, OpenNotifications, WidgetPress;

/// Keeps the widgets on the home screen of a phone up to date, while someone may see them.
///
/// While the app has its usual connection, it knows who is in the calls. In the background
/// it asks over the quiet connection, at most once a minute, and only while the phone is in
/// use. The widgets themselves know how old the last news is, and say so.
class VoiceWidgets extends ChangeNotifier implements WidgetListener {
  VoiceWidgets({
    required this._app,
    required this._settings,
    required this._phone,
    required this._system,
    this._now = DateTime.now,
  }) {
    _phone
      ..onQuietConnected = _onQuietConnected
      ..onCalls = _onCalls;
    _all.addListener(_update);
    unawaited(_system.start(this));
    _update();
  }

  /// Between two questions, and between two signs that nothing changed.
  static const _pause = Duration(minutes: 1);

  /// After this long without an answer, the connection is taken to be dead.
  static const _patience = Duration(seconds: 10);

  /// Someone who pressed a channel longer ago does not expect to join it any more.
  static const _pressLasts = Duration(seconds: 30);

  /// How long to wait for the server before saying that it can't be reached.
  static const _choicesWait = Duration(seconds: 15);

  /// The server looks at no more, and an older one hangs up on a longer question.
  static const _mostChannels = 20;

  /// The most people that fit beside a channel.
  static const _mostPeople = 3;

  static const _numbers = 'voice_widgets.numbers';

  /// Whether widgets say how many people are in a channel, and not who.
  static bool showsNumbersIn(Settings settings) =>
      settings.choice<bool>(_numbers) ?? false;
  static void setShowsNumbers(Settings settings, bool shows) =>
      settings.setChoice(_numbers, shows ? true : null);

  final AppModel _app;
  final Settings _settings;
  final PhoneNotifications _phone;
  final WidgetSystem _system;
  final DateTime Function() _now;

  late final _all = Listenable.merge([
    _app,
    _settings,
    _app.streamerMode,
    _phone,
  ]);
  Session? _session;
  List<PlacedWidget> _placed = const [];
  bool _isInUse = false;
  bool? _isOffered;

  /// What the widgets show, apart from who is in the calls.
  String? _shown;

  /// Who is in the calls, as last shown from the usual connection.
  String? _shownCalls;

  /// When the last news was shown or asked for.
  DateTime? _lastNews;
  Timer? _next;
  Timer? _unanswered;

  /// Whether this server is known to answer. An older one never does.
  bool _hasAnswered = false;
  WidgetPress? _press;
  DateTime? _pressedAt;
  bool _isDisposed = false;

  bool get _showsNumbers => showsNumbersIn(_settings) || _app.streamerMode.isOn;

  /// What was pressed and is not done yet.
  WidgetPress? get press {
    final at = _pressedAt;
    if (at == null || _now().difference(at).abs() > _pressLasts) pressDone();
    return _press;
  }

  void pressDone() {
    _press = null;
    _pressedAt = null;
  }

  @override
  void onPress(WidgetPress press) {
    _press = press;
    _pressedAt = _now();
    notifyListeners();
  }

  @override
  void onPlaced(List<PlacedWidget> widgets) {
    _placed = widgets;
    _shown = _shownCalls = null;
    _update();
  }

  @override
  void onInUse(bool isInUse) {
    _isInUse = isInUse;
    if (isInUse && _placed.isNotEmpty) _connect();
    _update();
  }

  @override
  void onChoosing(bool isChoosing) => _phone.isLookedAt = isChoosing;

  @override
  void onShowsNumbers(bool showsNumbers) =>
      setShowsNumbers(_settings, showsNumbers);

  void _use(Session? session) {
    if (session == _session) return;
    _session?.removeListener(_update);
    _session = session;
    _hasAnswered = false;
    _lastNews = null;
    _shownCalls = null;
    // Pressed under another account.
    if (session == null) pressDone();
    session?.addListener(_update);
  }

  void _update() {
    if (_isDisposed) return;
    final isOffered = _settings.triesLater;
    if (isOffered != _isOffered) {
      _isOffered = isOffered;
      unawaited(_system.offer(isOffered));
    }
    if (_app.isStarting) return;
    _use(_app.session);
    if (!isOffered || _placed.isEmpty) {
      _next?.cancel();
      _next = null;
      return;
    }
    final picture = _picture();
    final now = jsonEncode(picture);
    if (now != _shown) {
      _shown = now;
      unawaited(_system.show(picture));
    }
    _tellNews();
  }

  /// Everything but who is in the calls. A widget is left out until its server has loaded,
  /// and then goes on showing what it did.
  Json _picture() {
    final session = _session;
    return {
      'isSignedIn': session != null,
      'staysConnected': _phone.isOn && !_phone.hasStopped,
      'showsNumbers': _showsNumbers,
      'widgets': [
        if (session != null && session.isLoaded)
          for (final widget in _placed)
            if (session.loadedServer(widget.serverId) case final server?)
              {
                'id': widget.id,
                'server': server.name,
                'channels': [
                  for (final channel in _voiceChannels(session, server))
                    if (widget.channelIds.contains(channel.id))
                      {'id': channel.id, 'name': channel.name},
                ],
              }
            else if (!session.servers.any((one) => one.id == widget.serverId))
              {'id': widget.id, 'channels': const <Json>[]},
      ],
    };
  }

  static List<Channel> _voiceChannels(Session session, ServerDetails server) =>
      [
        for (final section in channelSections(session, server))
          for (final channel in section.channels)
            if (channel.kind == ChannelKind.voice) channel,
      ];

  bool get _isDue {
    final last = _lastNews;
    if (last == null) return true;
    final passed = _now().difference(last);
    // The clock can be set back.
    return passed >= _pause || passed.isNegative;
  }

  void _tellNews() {
    final session = _session;
    if (session == null || !_isInUse) {
      _next?.cancel();
      _next = null;
      return;
    }
    if (_isDue) _next?.cancel();
    if (session.isLive) {
      _stopWaiting();
      final calls = _callsNow(session);
      if (calls != null) {
        final now = jsonEncode(calls);
        if (now != _shownCalls || _isDue) {
          _shownCalls = now;
          _showCalls(calls);
        }
      }
    } else if (_isDue) {
      _shownCalls = null;
      _ask();
    }
    _lookLater();
  }

  void _lookLater() {
    if (_next?.isActive ?? false) return;
    final last = _lastNews;
    final passed = last == null ? Duration.zero : _now().difference(last);
    final left = passed.isNegative ? _pause : _pause - passed;
    _next = Timer(left.isNegative ? _pause : left, () {
      if (_isInUse) _connect();
      _update();
    });
  }

  /// Null until the server has said who is in the calls.
  Json? _callsNow(Session session) {
    final calls = <String, Object?>{};
    for (final widget in _placed) {
      final serverId = widget.serverId;
      if (session.loadedServer(serverId) == null) continue;
      if (!session.knowsCallsOn(serverId)) return null;
      final inCalls = session.peopleInCalls(serverId);
      for (final channelId in widget.channelIds) {
        final ids = inCalls[channelId]?.toList() ?? const [];
        if (ids.isEmpty) continue;
        final people = [
          if (!_showsNumbers)
            for (final id in ids)
              (
                id: id,
                name: [
                  session.nameOf(id, serverId: serverId),
                  // As the server says it when nobody has the app open.
                  if (session.guestSignOf(id) != null) '(guest)',
                ].join(' '),
              ),
        ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        calls[channelId] = {
          'count': ids.length,
          'people': [
            for (final (:id, :name) in people.take(_mostPeople))
              {'name': name, 'colour': _colourOf(id)},
          ],
        };
      }
    }
    return calls;
  }

  static int _colourOf(String userId) => Avatar.colourOf(userId).toARGB32();

  void _showCalls(Json calls) {
    _lastNews = _now();
    unawaited(_system.show({'calls': calls}));
  }

  void _ask() {
    final channels = {for (final widget in _placed) ...widget.channelIds};
    final quiet = _phone.quiet;
    if (quiet == null || channels.isEmpty) return;
    final isAsked = quiet.ask(
      channels.take(_mostChannels).toList(),
      withNames: !_showsNumbers,
    );
    if (!isAsked) return;
    _lastNews = _now();
    _unanswered?.cancel();
    _unanswered = Timer(_patience, () {
      if (!_hasAnswered) return;
      // A connection can die without a word while the phone sleeps.
      _hasAnswered = false;
      _lastNews = null;
      unawaited(_phone.quiet?.connect());
    });
  }

  void _stopWaiting() {
    _unanswered?.cancel();
    _unanswered = null;
  }

  /// Someone looks now, so this is no time to wait before trying again.
  void _connect() {
    final quiet = _phone.quiet;
    if (quiet != null && !quiet.isConnected) unawaited(quiet.connect());
  }

  void _onQuietConnected() {
    _stopWaiting();
    _update();
  }

  void _onCalls(Json calls) {
    _stopWaiting();
    _hasAnswered = true;
    if (_session == null || _session!.isLive) return;
    _showCalls({
      for (final MapEntry(key: channelId, :value) in calls.entries)
        if (value case {'count': final int count})
          channelId: {
            'count': count,
            'people': [
              if (!_showsNumbers)
                for (final person in (value['people'] as List? ?? const []))
                  if (person case {
                    'user_id': final String id,
                    'name': final String name,
                  })
                    {
                      // As the app says it, so that no guest passes for a member.
                      'name': person['is_guest'] == true
                          ? '$name (guest)'
                          : name,
                      'colour': _colourOf(id),
                    },
            ],
          },
    });
  }

  @override
  Future<Json> onChoices() async {
    bool isReady() =>
        !_app.isStarting &&
        switch (_app.session) {
          null => true,
          final session =>
            session.isLoaded &&
                session.servers.every(
                  (server) => session.loadedServer(server.id) != null,
                ),
        };
    if (!isReady()) {
      final ready = Completer<void>();
      Session? watched;
      void look() {
        if (watched != _app.session) {
          watched?.removeListener(look);
          watched = _app.session?..addListener(look);
        }
        if (isReady() && !ready.isCompleted) ready.complete();
      }

      _app.addListener(look);
      look();
      await ready.future.timeout(_choicesWait, onTimeout: () {});
      _app.removeListener(look);
      watched?.removeListener(look);
    }
    final session = _app.session;
    return {
      'isSignedIn': session != null || _app.isStarting,
      'isReachable': isReady(),
      'showsNumbers': showsNumbersIn(_settings),
      'staysConnected': _phone.isOn && !_phone.hasStopped,
      'servers': [
        for (final summary in session?.servers ?? const <ServerSummary>[])
          if (session!.loadedServer(summary.id) case final server?)
            {
              'id': server.id,
              'name': server.name,
              'channels': [
                for (final channel in _voiceChannels(session, server))
                  {
                    'id': channel.id,
                    'name': channel.name,
                    'isTemporary': channel.temporary != null,
                  },
              ],
            },
      ],
    };
  }

  @override
  void dispose() {
    _isDisposed = true;
    _phone
      ..onQuietConnected = null
      ..onCalls = null;
    _all.removeListener(_update);
    _session?.removeListener(_update);
    _next?.cancel();
    _unanswered?.cancel();
    super.dispose();
  }
}
