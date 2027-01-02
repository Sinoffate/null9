import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../state/session.dart';
import 'models.dart';
import 'names.dart';
import 'navigation.dart';
import 'parts.dart' show problemText;
import 'ranks.dart';

extension RoleLooks on Session {
  /// Whether the person can look at the server as someone with a role.
  bool mayLookAs(String roleId) =>
      triesLater &&
      (server?.hasRolePreviews ?? false) &&
      outranks(Subject.role(roleId)) &&
      mayOpen(PreviewPlace(Subject.role(roleId)));
}

/// What to look at as someone with a role, and how to ask the server for it.
class LookFrom {
  const LookFrom({
    required this.roleId,
    this.channelId,
    required this.hasChanges,
    required this.load,
  });

  final String roleId;

  /// The channel that the changes are about, if it is one.
  final String? channelId;

  /// Whether this is with changes that are not saved yet.
  final bool hasChanges;

  /// Asks what someone with these roles sees now, and with the changes. Saves nothing.
  final Future<Compared> Function(Set<String> roleIds) load;
}

/// What the changes do to something for the roles that one looks as.
enum LookMark { same, isNew, gone, changed }

/// The server as someone with some roles sees it, while the person looks at it.
class RoleLook extends ChangeNotifier {
  RoleLook(this.session, this.from)
    : serverId = session.serverId!,
      roleIds = {from.roleId},
      _seq = session.server!.seq {
    session.addListener(_onSession);
    unawaited(load());
  }

  /// In [openId], for what counts in the whole server.
  static const wholeServer = '';

  final Session session;
  final LookFrom from;
  final String serverId;

  /// The roles that someone would have together.
  Set<String> roleIds;

  /// The channel that the person opened, or [wholeServer].
  String? openId;

  Compared? seen;

  /// Why it could not be loaded, if so.
  String? problem;

  /// Whether someone changed permissions after [seen] was loaded.
  bool isOld = false;
  bool isEnded = false;
  int _seq;
  int _attempt = 0;

  bool get isLoading => seen == null && problem == null;

  Future<void> load() async {
    final attempt = ++_attempt;
    problem = null;
    Compared? loaded;
    String? why;
    try {
      loaded = await from.load(roleIds);
    } on ApiException catch (error) {
      why = problemText(session, error);
    }
    if (isEnded || attempt != _attempt) return;
    seen = loaded;
    problem = why;
    isOld = false;
    notifyListeners();
  }

  void _onSession() {
    final server = session.server;
    if (session.serverId != serverId || server == null || server.seq == _seq) {
      return;
    }
    _seq = server.seq;
    unawaited(_lookAgain());
  }

  /// Finds out whether what is on screen still holds. It changes only when the person asks, so
  /// that nothing moves while they read.
  Future<void> _lookAgain() async {
    final before = seen;
    if (before == null) return;
    final attempt = _attempt;
    final Compared now;
    try {
      now = await from.load(roleIds);
    } on ApiException {
      // Also when a role is gone: loading it again says so.
      if (!isEnded && attempt == _attempt) {
        isOld = true;
        notifyListeners();
      }
      return;
    }
    if (isEnded || attempt != _attempt || now.isSameAs(before)) return;
    isOld = true;
    notifyListeners();
  }

  /// Every role that can be chosen, the highest first.
  List<Role> get choices => [
    for (final role in session.server?.roles ?? const <Role>[])
      if (!role.isEveryone && session.outranks(Subject.role(role.id))) role,
  ];

  void setRole(String roleId, {required bool isIn}) {
    final everyone = session.server?.roles
        .where((role) => role.isEveryone)
        .firstOrNull
        ?.id;
    final chosen = {
      for (final id in roleIds)
        if (id != roleId && id != everyone) id,
      if (isIn) roleId,
    };
    // Without a role, someone still has what everyone may do.
    if (chosen.isEmpty && everyone != null) chosen.add(everyone);
    if (chosen.isEmpty) return;
    roleIds = chosen;
    seen = null;
    unawaited(load());
    notifyListeners();
  }

  void open(String? id) {
    openId = id;
    notifyListeners();
  }

  void end() {
    if (isEnded) return;
    isEnded = true;
    session.removeListener(_onSession);
    notifyListeners();
    dispose();
  }

  /// Who one looks as, within a sentence.
  String get who {
    final ids = [
      for (final role in session.server?.roles ?? const <Role>[])
        if (!role.isEveryone && roleIds.contains(role.id)) role.id,
    ];
    return switch (ids) {
      [] => 'someone without a role',
      [final only] => session.roleName(only),
      _ => 'someone with ${listed(ids.map(session.roleName))}',
    };
  }

  /// The same, at its start.
  String get whoFirst => '${who[0].toUpperCase()}${who.substring(1)}';

  LookMark markOf(Channel channel) {
    final Compared(:before, :after) = seen!;
    final then = before.channels[channel.id], now = after.channels[channel.id];
    if (then == null) return now == null ? LookMark.same : LookMark.isNew;
    if (now == null) return LookMark.gone;
    return setEquals(then, now) ? LookMark.same : LookMark.changed;
  }

  LookMark get serverMark =>
      setEquals(seen!.before.permissions, seen!.after.permissions)
      ? LookMark.same
      : LookMark.changed;

  /// The channels that they see, or saw before the changes.
  bool shows(Channel channel) =>
      seen!.before.channels.containsKey(channel.id) ||
      seen!.after.channels.containsKey(channel.id);

  /// Where the changes show best, for a window that has room for the list and a page.
  String get bestId {
    final channels = [...?session.server?.channels.where(shows)];
    final changed = [
      for (final channel in channels)
        if (markOf(channel) != LookMark.same) channel.id,
    ];
    final about = from.channelId;
    return channels.any((channel) => channel.id == about)
        ? about!
        : changed.firstOrNull ??
              (serverMark != LookMark.same || channels.isEmpty
                  ? wholeServer
                  : channels.first.id);
  }
}
