import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../notifications/notice_text.dart';
import '../state/settings.dart';
import 'models.dart';

enum StandInNewsKind {
  asked('asked'),

  /// The owner gets to lose the server, unless they use Null9.
  ownerWanted('owner_wanted'),

  /// For the stand-in, in case it wasn't them.
  steppingIn('stepping_in'),
  ownerIsBack('owner_is_back'),
  startedAnew('started_anew'),

  /// For the old owner, who can take the server back.
  ownerChanged('owner_changed'),
  youOwnIt('you_own_it');

  const StandInNewsKind(this._name);

  final String _name;
}

/// What a notification says about a stand-in.
@immutable
class StandInNews {
  const StandInNews({
    required this.kind,
    required this.serverId,
    required this.serverName,
    required this.name,
    this.daysLeft,
  });

  /// What to tell about [all] while the app is connected. The quiet connection of a phone
  /// gets the same from the server.
  static List<StandInNews> of(StandInList all, {required String ownId}) => [
    for (final one in all.standIns)
      if (_kindOf(one) case final kind?)
        StandInNews(
          kind: kind,
          serverId: one.serverId,
          serverName: one.serverName,
          name: switch (one.part) {
            StandInPart.owner => one.person.displayName,
            _ => one.owner.displayName,
          },
          daysLeft: kind == StandInNewsKind.ownerWanted
              ? _dayToTell(one.daysLeft!)
              : null,
        ),
    for (final one in all.waysBack)
      if (one.isNews)
        if (one.oldOwner.id == ownId)
          StandInNews(
            kind: StandInNewsKind.ownerChanged,
            serverId: one.serverId,
            serverName: one.serverName,
            name: one.newOwner.displayName,
          )
        else
          StandInNews(
            kind: StandInNewsKind.youOwnIt,
            serverId: one.serverId,
            serverName: one.serverName,
            name: one.oldOwner.displayName,
          ),
  ];

  static StandInNewsKind? _kindOf(StandIn one) => switch (one) {
    StandIn(part: StandInPart.administrator) => null,
    StandIn(part: StandInPart.owner) =>
      one.phase == StandInPhase.stepping && one.daysLeft != null
          ? StandInNewsKind.ownerWanted
          : null,
    StandIn(phase: StandInPhase.asked) => StandInNewsKind.asked,
    StandIn(phase: StandInPhase.stepping) => StandInNewsKind.steppingIn,
    StandIn(isNews: true, ended: StandInEnd.ownerIsBack) =>
      StandInNewsKind.ownerIsBack,
    StandIn(isNews: true, ended: StandInEnd.startedAnew) =>
      StandInNewsKind.startedAnew,
    _ => null,
  };

  /// At once, every 3 days and on the last day, as the server does for phones.
  static int _dayToTell(int left) =>
      left <= 1 ? left : 14 - (14 - left) ~/ 3 * 3;

  /// Null for a kind that this version of the app does not know.
  static StandInNews? read(Json json) {
    final kind = StandInNewsKind.values
        .where((kind) => kind._name == json['kind'])
        .firstOrNull;
    return kind == null
        ? null
        : StandInNews(
            kind: kind,
            serverId: json['server_id'] as String,
            serverName: json['server_name'] as String,
            name: json['name'] as String,
            daysLeft: json['days_left'] as int?,
          );
  }

  /// The server leaves them out if there are none.
  static List<StandInNews> readAll(Object? json) => [
    for (final one in (json as List? ?? const []).cast<Json>()) ?read(one),
  ];

  final StandInNewsKind kind;
  final String serverId;
  final String serverName;

  /// The other person's.
  final String name;

  /// Only for [StandInNewsKind.ownerWanted]. Changes with each time that the owner hears it.
  final int? daysLeft;

  bool get isForOwner => kind == StandInNewsKind.ownerWanted;

  /// Each place has one notification at a time.
  String get place => 'stand-in $serverId ${kind.name}';

  /// The same as long as there is nothing new to tell.
  String get id => '$serverId/${kind.name}/${daysLeft ?? ''}';

  static const lockedTitle = 'A server of yours needs you';
  static const lockedBody = 'Open Null9 to read more';

  String get title {
    final (who, server) = (noticeText(name), noticeText(serverName));
    return switch (kind) {
      StandInNewsKind.asked => '$who asks you to be the stand-in',
      StandInNewsKind.ownerWanted => switch (daysLeft) {
        null => '$who gets $server soon',
        <= 1 => '$who gets $server within a day',
        final days => '$who gets $server in $days days',
      },
      StandInNewsKind.steppingIn => 'You are stepping in for $who',
      StandInNewsKind.ownerIsBack => '$who is back',
      StandInNewsKind.startedAnew => 'Stepping in was called off',
      StandInNewsKind.ownerChanged => '$server belongs to $who now',
      StandInNewsKind.youOwnIt => 'You own $server now',
    };
  }

  String get body {
    final (who, server) = (noticeText(name), noticeText(serverName));
    return switch (kind) {
      StandInNewsKind.asked => 'For $server. Open Null9 to read what it means.',
      StandInNewsKind.ownerWanted =>
        'Open Null9 and press anything in it to stop that.',
      StandInNewsKind.steppingIn =>
        'On $server. Was that not you? Call it off and change your password.',
      StandInNewsKind.ownerIsBack => '$server stays with $who.',
      StandInNewsKind.startedAnew =>
        '$server was moved or restored, so all days count anew.',
      StandInNewsKind.ownerChanged => 'You can take it back for 30 days.',
      StandInNewsKind.youOwnIt => '$who can take it back for 30 days.',
    };
  }
}

/// Tells this person once about each news, also over a restart of the app. Do not disturb
/// doesn't hold it back, because the owner has to hear of it in time.
class StandInNotices {
  StandInNotices({
    required this._device,
    required this._mayShow,
    required this._show,
    required this._clear,
  });

  static const _told = 'told_stand_ins';

  final Settings _device;
  final bool Function(StandInNews news) _mayShow;
  final void Function(StandInNews news) _show;
  final void Function(StandInNews news) _clear;

  List<StandInNews> _now = const [];

  /// Those with a notification since the app started.
  final _shown = <String, StandInNews>{};

  Set<String> get _ids => {...?_device.choice<String>(_told)?.split(' ')};

  /// Takes in all that there is to tell now.
  void hear(List<StandInNews> news) {
    _now = news;
    final places = {for (final one in news) one.place};
    for (final old in [..._shown.values]) {
      if (!places.contains(old.place)) _take(old);
    }
    // What is over can happen again.
    final ids = {for (final one in news) one.id};
    _keep(_ids.intersection(ids));
    tell();
  }

  /// Shows what is new and may show. Takes away what may not show any more, and tells it
  /// again later.
  void tell() {
    final hidden = [
      for (final one in _shown.values)
        if (!_mayShow(one)) one,
    ];
    hidden.forEach(_take);
    final told = _ids..removeAll(hidden.map((one) => one.id));
    final fresh = [
      for (final one in _now)
        if (!told.contains(one.id) && _mayShow(one)) one,
    ];
    _keep(told..addAll(fresh.map((one) => one.id)));
    for (final one in fresh) {
      _shown[one.place] = one;
      _show(one);
    }
  }

  /// Someone else may sign in next. What this person heard stays told.
  void forget() {
    _now = const [];
    [..._shown.values].forEach(_take);
  }

  /// Shows everything once more, because others can see the screen from now on and the words
  /// are different then.
  void showAgain() {
    final shown = [..._shown.values];
    shown.forEach(_take);
    _keep(_ids..removeAll(shown.map((one) => one.id)));
    tell();
  }

  void _take(StandInNews news) {
    _shown.remove(news.place);
    _clear(news);
  }

  void _keep(Set<String> ids) {
    if (setEquals(ids, _ids)) return;
    _device.setChoice(_told, ids.isEmpty ? null : ids.join(' '));
  }
}
