import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'badge_api.dart';

/// A badge that this person was given on a server and has not answered yet.
typedef BadgeOffer = ({String serverId, GivenBadge badge});

/// Finds the badges that wait for this person's answer, on every server.
class OfferedBadges extends ChangeNotifier {
  OfferedBadges(this._session, this._settings, {required this.onNew}) {
    _session.addListener(_follow);
    _settings.addListener(_follow);
    _news = [
      _session.badgeChanges.listen((id) => _load(id, isNews: true)),
      _session.reconnections.listen((_) => _known.forEach(_load)),
    ];
    _follow();
  }

  final Session _session;
  final Settings _settings;

  /// Hears of one that was given just now.
  final void Function(BadgeOffer offer) onNew;

  late final List<StreamSubscription<Object?>> _news;

  /// The servers that were asked.
  final Set<String> _known = {};
  final Map<String, List<GivenBadge>> _waiting = {};
  bool _isDisposed = false;

  static const _later = 'badges.later';

  /// The ids of those that the person closed without an answer, on this device. They stay on
  /// the own profile.
  Set<String> get _putOff => {...?_settings.choice<String>(_later)?.split(' ')};

  /// What to ask about now, or nothing while it is held back.
  List<BadgeOffer> get all {
    if (_isHeldBack || !_session.triesLater) return const [];
    final putOff = _putOff;
    return [
      for (final MapEntry(key: serverId, value: badges) in _waiting.entries)
        for (final badge in badges)
          if (!putOff.contains(badge.id)) (serverId: serverId, badge: badge),
    ];
  }

  bool _isHeldBack = false;
  bool get isHeldBack => _isHeldBack;

  /// Keeps them off the screen until this is false again.
  set isHeldBack(bool isHeldBack) {
    if (isHeldBack == _isHeldBack) return;
    _isHeldBack = isHeldBack;
    notifyListeners();
  }

  /// Asks each server once, and none while the switch is off.
  void _follow() {
    if (!_session.triesLater) {
      if (_known.isEmpty) return;
      _known.clear();
      _waiting.clear();
      return notifyListeners();
    }
    final ids = {for (final server in _session.servers) server.id};
    if (_known.any((id) => !ids.contains(id))) {
      _known.retainAll(ids);
      _waiting.removeWhere((id, _) => !ids.contains(id));
      notifyListeners();
    }
    for (final id in ids) {
      if (_known.add(id)) unawaited(_load(id));
    }
  }

  Future<void> _load(String serverId, {bool isNews = false}) async {
    if (!_session.triesLater) return;
    final PersonBadges? found;
    try {
      found = await _session.api.badges.of(serverId, _session.account.id);
    } on ApiException {
      // They wait on the server. The next connection asks again.
      return;
    }
    if (_isDisposed || !_known.contains(serverId)) return;
    final before = {
      for (final badge in _waiting[serverId] ?? const <GivenBadge>[]) badge.id,
      ..._putOff,
    };
    final waiting = [
      for (final badge in found?.all ?? const <GivenBadge>[])
        if (badge.state == BadgeState.waiting) badge,
    ];
    _waiting[serverId] = waiting;
    if (isNews) {
      for (final badge in waiting) {
        if (!before.contains(badge.id)) {
          onNew((serverId: serverId, badge: badge));
        }
      }
    }
    notifyListeners();
  }

  /// Shows it on the person's profile, or refuses it. Throws an [ApiException].
  Future<void> answer(BadgeOffer offer, {required bool isShown}) async {
    final badge = offer.badge;
    await (isShown
        ? _session.api.badges.show(badge.id, isShown: true)
        : _session.api.badges.refuse(badge.id));
    if (_isDisposed) return;
    _waiting[offer.serverId]?.removeWhere((one) => one.id == badge.id);
    notifyListeners();
  }

  /// Asks about none of these again.
  void putOff() {
    final ids = [for (final offer in all) offer.badge.id];
    if (ids.isEmpty) return;
    final kept = {..._putOff, ...ids};
    // Older ones are answered by now, or the person knows them well.
    _settings.setChoice(_later, kept.skip(max(0, kept.length - 200)).join(' '));
  }

  @override
  void dispose() {
    _isDisposed = true;
    _session.removeListener(_follow);
    _settings.removeListener(_follow);
    for (final one in _news) {
      unawaited(one.cancel());
    }
    super.dispose();
  }
}
