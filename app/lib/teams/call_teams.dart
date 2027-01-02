import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../recording/recording_parts.dart' show namesInWords;
import '../state/session.dart';
import 'team_models.dart';

/// A channel that is split, with what is going on there.
typedef SplitChannel = ({Channel channel, SplitNow split});

/// Whether this person moves too: out of what they share, and where to.
typedef MoveQuestion = ({
  Channel channel,

  /// Where they would go.
  Channel to,
  String by,

  /// Whether that ends something they share.
  bool isSharing,
});

/// What came of a split, for whoever did it.
typedef TeamNews = ({String title, String text});

/// Splitting calls into teams. The server says what is going on, and decides everything.
class CallTeams extends ChangeNotifier {
  CallTeams(this._session);

  final Session _session;

  /// By server, and then by channel.
  final _splits = <String, Map<String, SplitNow>>{};
  final _shown = <String, Map<String, ShownTeams>>{};

  /// Whether the server of the call knows teams.
  bool isKnown = false;

  bool get _isOn => _session.triesLater;

  /// What the server says now. Answers whether that is news.
  bool hear(
    String serverId,
    Map<String, SplitNow> splits,
    Map<String, ShownTeams> shown,
  ) {
    final isSame =
        mapEquals(_splits[serverId] ?? const {}, splits) &&
        mapEquals(_shown[serverId] ?? const {}, shown);
    _splits[serverId] = splits;
    _shown[serverId] = shown;
    // Another server says nothing about this person's call.
    if (serverId != _session.callServerId) return !isSame;
    final asked = _asked();
    if (asked?.split.question != _answered) _answered = null;
    if (shown[_session.callChannel?.id] != _closed) _closed = null;
    return !isSame;
  }

  void forget(String serverId) {
    _splits.remove(serverId);
    _shown.remove(serverId);
  }

  /// The split that [channel] is a part of, as the first one or as that of a team.
  SplitChannel? around(Channel channel) {
    if (!_isOn) return null;
    final id = channel.temporary?.splitFrom ?? channel.id;
    final first = _session.loadedChannel(id);
    for (final splits in _splits.values) {
      if (splits[id] case final split? when first != null) {
        return (channel: first, split: split);
      }
    }
    return null;
  }

  /// Whether someone in the call can be in a team. The pass of a guest is for one channel, so
  /// they stay in the first one.
  bool canBeIn(String id) => _session.guestSignOf(id) == null;

  /// The channel of each team, as far as this person sees them.
  List<Channel> channelsOf(SplitNow split) => [
    for (final id in split.teams) ?_session.loadedChannel(id),
  ];

  SplitChannel? _asked() {
    final call = _session.callChannel;
    final around = call == null ? null : this.around(call);
    return around?.split.question == null ? null : around;
  }

  TeamQuestion? _answered;

  /// What this device's call is asked now. Null once it is answered.
  MoveQuestion? get question {
    final asked = _asked();
    final question = asked?.split.question;
    if (asked == null || question == null || question == _answered) return null;
    final to = _session.loadedChannel(question.toChannelId);
    if (to == null) return null;
    final own = _session.callersInCall[_session.account.id];
    final calls = _session.calls;
    return (
      channel: asked.channel,
      to: to,
      by: question.by,
      isSharing:
          (own?.isSharing ?? false) ||
          (own?.watchGroups.isNotEmpty ?? false) ||
          calls.state.value.shares.any((share) => share.isMine) ||
          calls.streaming.state.value.isOn,
    );
  }

  Future<void> answer({required bool go}) async {
    final asked = _asked();
    if (asked == null) return;
    _answered = asked.split.question;
    notifyListeners();
    try {
      await _session.api.answerTeams(asked.channel.id, go: go);
    } on ApiException catch (error) {
      // Whoever wanted to stay does so without an answer too.
      if (go) _say('You stay here', error.message);
    }
  }

  ShownTeams? _closed;

  /// The teams that someone shows in this person's call.
  ShownTeams? get shown {
    if (!_isOn) return null;
    final shown = _shown[_session.callServerId]?[_session.callChannel?.id];
    return shown == _closed ? null : shown;
  }

  /// Closes them. Only whoever shows them ends that for everyone.
  Future<void> closeShown() async {
    final shown = this.shown;
    final channel = _session.callChannel;
    _closed = shown;
    notifyListeners();
    if (channel == null || shown?.by != _session.account.id) return;
    try {
      await _session.api.hideTeams(channel.id);
    } on ApiException {
      // They go by themselves with the call.
    }
  }

  TeamNews? get news => _news;
  TeamNews? _news;

  void _say(String title, String text) {
    _news = (title: title, text: text);
    notifyListeners();
  }

  void dismissNews() {
    _news = null;
    notifyListeners();
  }

  String _name(String id) => id == _session.account.id
      ? 'You'
      : _session.nameOf(id, serverId: _session.callServerId);

  /// Throws an [ApiException] if nobody was moved.
  Future<void> split(Channel channel, List<Team> teams) async {
    final results = await _session.api.splitCall(channel.id, teams);
    final refused = _those(results, MoveResult.refused);
    if (refused.isEmpty) return dismissNews();
    _say(
      '${namesInWords(refused)} could not be moved',
      'They may not join that channel, or the server could not reach them.',
    );
  }

  /// The same for bringing everyone back.
  Future<void> bringBack(Channel channel) async {
    final results = await _session.api.endTeams(channel.id);
    final asked = _those(results, MoveResult.asked);
    final refused = _those(results, MoveResult.refused);
    final inCalls = _session.peopleInCalls(_session.callServerId ?? '');
    final elsewhere = [
      for (final id in _ids(results, MoveResult.elsewhere))
        if (inCalls.values.any((people) => people.contains(id))) _name(id),
    ];
    String are(List<String> names, String one, String more) =>
        '${namesInWords(names)} '
        '${names.length == 1 && names.first != 'You' ? one : more}';
    final count = _ids(results, MoveResult.moved).length;
    _say(
      switch (count) {
        0 when asked.isEmpty && refused.isEmpty =>
          'Everyone is back in ${channel.name}',
        0 => 'Nobody is back in ${channel.name} yet',
        1 => '1 person is back in ${channel.name}',
        _ => '$count people are back in ${channel.name}',
      },
      [
        if (asked.isNotEmpty)
          '${are(asked, 'was', 'were')} asked first, and can answer for a '
              'minute.',
        if (refused.isNotEmpty) '${namesInWords(refused)} could not be moved.',
        if (elsewhere.isNotEmpty)
          '${are(elsewhere, 'is in another channel now and stays', 'are in other channels now and stay')} there.',
      ].join(' '),
    );
  }

  static Iterable<String> _ids(
    Map<String, MoveResult> results,
    MoveResult wanted,
  ) => [
    for (final MapEntry(key: id, value: result) in results.entries)
      if (result == wanted) id,
  ];

  List<String> _those(Map<String, MoveResult> results, MoveResult wanted) => [
    for (final id in _ids(results, wanted)) _name(id),
  ];

  /// Why someone was moved from one channel to another. Null if it has nothing to do with
  /// teams.
  static String? whyMoved(String by, Channel? from, Channel to) {
    final fromTeam = from?.temporary?.splitFrom;
    final toTeam = to.temporary?.splitFrom;
    if (toTeam != null && toTeam == from?.id) {
      return '$by split the call into teams.';
    }
    if (fromTeam == null) return null;
    return switch (fromTeam) {
      _ when fromTeam == to.id => '$by brought everyone back.',
      _ when fromTeam == toTeam => '$by changed the teams.',
      _ => null,
    };
  }
}
