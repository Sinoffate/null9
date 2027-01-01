import 'package:flutter/foundation.dart';

import '../state/session.dart';
import '../state/settings.dart';
import 'models.dart';

enum StandInNoteKind {
  // For the owner.
  ownerWanted,
  youAreBack,
  theyStopped,
  stillRight,

  // For the stand-in.
  asked,
  canStepIn,
  steppingIn,
  ownerIsBack,
  noLonger,

  // For both of them.
  startedAnew,

  // After the change.
  takeBack,
  yoursAgain,
  youOwnIt,
  newOwner,

  // For administrators.
  someoneStepsIn,
  ownerStays,
}

/// One notice at the top of the window.
@immutable
class StandInNote {
  const StandInNote(
    this.kind, {
    required this.serverId,
    required this.server,
    this.owner = '',
    this.person = '',
    this.daysLeft,
    this.byHost = false,
    this.wasStepping = false,
    this.isNews = false,
    this.isOwn = false,
    this.about = '',
  });

  final StandInNoteKind kind;
  final String serverId;

  /// The names of the server, of its owner, or the old one, and of the stand-in.
  final String server;
  final String owner;
  final String person;
  final int? daysLeft;
  final bool byHost;

  /// Whether the stand-in had begun to step in before the owner came back.
  final bool wasStepping;

  /// Whether the server keeps in mind that this person read it.
  final bool isNews;

  /// Whether the server belongs to this person, who did not take it over just now.
  final bool isOwn;

  /// What makes another notice of the same kind a new one.
  final String about;

  String get id => '${kind.name}/$serverId/$about';
}

/// What to say at the top now, the most urgent first. Without [triesLater], only to people who
/// have a part in it already.
List<StandInNote> standInNotes(Session session) {
  final StandInList(:standIns, :waysBack) = session.standIns.all;
  final ownId = session.account.id;
  final notes = [
    for (final one in standIns)
      for (final (kind, isNews) in _kindsOf(one, session.triesLater))
        StandInNote(
          kind,
          serverId: one.serverId,
          server: one.serverName,
          owner: one.owner.displayName,
          person: one.person.displayName,
          daysLeft: one.daysLeft,
          wasStepping: one.isNews && one.ended == StandInEnd.ownerIsBack,
          isNews: isNews,
        ),
    for (final one in waysBack)
      if (one.oldOwner.id == ownId || one.isNews)
        StandInNote(
          one.oldOwner.id == ownId
              ? StandInNoteKind.takeBack
              : StandInNoteKind.youOwnIt,
          serverId: one.serverId,
          server: one.serverName,
          owner: one.oldOwner.displayName,
          person: one.newOwner.displayName,
          daysLeft: one.daysLeft,
          isNews: one.isNews,
          // "Later" is for one day.
          about: one.oldOwner.id == ownId ? '${one.daysLeft}' : '',
        ),
    if (session.triesLater && session.standIns.isKnown)
      for (final server in session.servers)
        if (session.detailsOf(server.id)?.ownerChange case final change?)
          if (change.byHost ||
              change.oldOwner.id != ownId && change.newOwner.id != ownId)
            StandInNote(
              StandInNoteKind.newOwner,
              serverId: server.id,
              server: server.name,
              owner: change.oldOwner.displayName,
              person: change.newOwner.displayName,
              byHost: change.byHost,
              isOwn: change.newOwner.id == ownId,
              about: change.newOwner.id,
            ),
  ];
  return notes..sort((a, b) => a.kind.index.compareTo(b.kind.index));
}

Iterable<(StandInNoteKind, bool isNews)> _kindsOf(
  StandIn one,
  bool triesLater,
) sync* {
  final ended = one.isNews ? one.ended : null;
  switch (one.part) {
    case StandInPart.owner:
      if (one.phase == StandInPhase.stepping) {
        yield (StandInNoteKind.ownerWanted, false);
      } else if (one.asksAgain) {
        // Closing any other notice would answer this one too.
        yield (StandInNoteKind.stillRight, false);
      } else if (ended case final ended?) {
        yield (
          switch (ended) {
            StandInEnd.ownerIsBack => StandInNoteKind.youAreBack,
            StandInEnd.calledOff => StandInNoteKind.theyStopped,
            StandInEnd.startedAnew => StandInNoteKind.startedAnew,
          },
          true,
        );
      }
    case StandInPart.standIn:
      if (one.phase == StandInPhase.asked) {
        if (triesLater) yield (StandInNoteKind.asked, false);
      } else if (one.phase == StandInPhase.stepping) {
        yield (StandInNoteKind.steppingIn, false);
      } else {
        if (ended == StandInEnd.ownerIsBack) {
          yield (StandInNoteKind.ownerIsBack, true);
        } else if (ended == StandInEnd.startedAnew) {
          yield (StandInNoteKind.startedAnew, true);
        }
        if (one.canStepIn) yield (StandInNoteKind.canStepIn, false);
      }
    case StandInPart.administrator:
      if (!triesLater) return;
      if (one.phase == StandInPhase.stepping) {
        yield (StandInNoteKind.someoneStepsIn, false);
      } else if (one.ended != null) {
        yield (StandInNoteKind.ownerStays, false);
      }
  }
}

/// Which notices this person closed on this device, and where they were the stand-in, to say
/// once that it has ended. Holds ids only, and only for the account that used it last.
class StandInMemory extends ChangeNotifier {
  StandInMemory(this._session, this._device) {
    _session.standIns.addListener(_onList);
    _session.addListener(notifyListeners);
    _onList();
  }

  final Session _session;
  final Settings _device;

  static const _closed = 'closed_stand_in_notes', _was = 'stood_in_on';

  /// Servers that this person took back since the app started.
  final _regained = <String>{};

  /// Where this person ended it, so that nobody has to tell them.
  final _ownEnds = <String>{};

  Set<String> _read(String key) =>
      switch (_device.choice<String>(key)?.split(' ')) {
        [final account, ...final ids] when account == _session.account.id => {
          ...ids,
        },
        _ => {},
      };

  void _write(String key, Set<String> ids) {
    if (setEquals(ids, _read(key))) return;
    _device.setChoice(
      key,
      ids.isEmpty ? null : [_session.account.id, ...ids].join(' '),
    );
  }

  /// An administrator hears how it ended only where they saw that it began.
  static String _seen(String serverId) => 'seen/$serverId/';

  void _onList() {
    final all = _session.standIns;
    if (all.isKnown && !all.hasFailed) {
      _keepPlaces(all.all);
      _keepClosed(all.all);
    }
    notifyListeners();
  }

  void _keepPlaces(StandInList list) {
    final now = {
      for (final one in list.standIns)
        if (one.part == StandInPart.standIn && one.phase != StandInPhase.asked)
          one.serverId,
    };
    final others = _read(_was).difference(now)
      ..removeAll(_ownEnds)
      // They own it, which another notice says.
      ..removeWhere((id) => list.waysBack.any((one) => one.serverId == id));
    if (_session.isLoaded) {
      final servers = {for (final server in _session.servers) server.id};
      others.removeWhere((id) => !servers.contains(id));
    }
    _ownEnds.removeAll(now);
    _write(_was, {...now, ...others});
  }

  void _keepClosed(StandInList list) {
    final ids = {for (final note in standInNotes(_session)) note.id};
    final administered = {
      for (final one in list.standIns)
        if (one.part == StandInPart.administrator) one,
    };
    bool isCurrent(String id) => switch (id.split('/')) {
      ['seen', final server, ...] => administered.any(
        (one) => one.serverId == server,
      ),
      // Its server may not have loaded yet.
      [final kind, final server, ...]
          when kind == StandInNoteKind.newOwner.name =>
        ids.contains(id) || _session.detailsOf(server) == null,
      _ => ids.contains(id),
    };
    _write(_closed, {
      ..._read(_closed).where(isCurrent),
      for (final one in administered)
        if (one.phase == StandInPhase.stepping && _session.triesLater)
          _seen(one.serverId),
    });
  }

  /// What to show now.
  List<StandInNote> get notes {
    final closed = _read(_closed);
    final list = _session.standIns;
    String nameOf(String serverId) =>
        _session.servers
            .where((server) => server.id == serverId)
            .firstOrNull
            ?.name ??
        'a server';
    return [
      for (final note in standInNotes(_session))
        if (!closed.contains(note.id) &&
            (note.kind != StandInNoteKind.ownerStays ||
                closed.contains(_seen(note.serverId))))
          note,
      for (final id in _regained)
        StandInNote(
          StandInNoteKind.yoursAgain,
          serverId: id,
          server: nameOf(id),
        ),
      if (list.isKnown)
        for (final id in _read(_was))
          if (_session.detailsOf(id)?.ownerId != _session.account.id &&
              !list.all.standIns.any(
                (one) => one.serverId == id && one.part == StandInPart.standIn,
              ))
            StandInNote(
              StandInNoteKind.noLonger,
              serverId: id,
              server: nameOf(id),
            ),
    ];
  }

  /// Closes [note] on this device.
  void close(StandInNote note) {
    switch (note.kind) {
      case StandInNoteKind.yoursAgain:
        _regained.remove(note.serverId);
      case StandInNoteKind.noLonger:
        _write(_was, _read(_was)..remove(note.serverId));
      case _:
        _write(_closed, _read(_closed)..add(note.id));
    }
    notifyListeners();
  }

  void tookBack(String serverId) {
    _regained.add(serverId);
    notifyListeners();
  }

  /// To call before this person stops being the stand-in by themselves.
  void endsItself(String serverId) => _ownEnds.add(serverId);

  @override
  void dispose() {
    _session.standIns.removeListener(_onList);
    _session.removeListener(notifyListeners);
    super.dispose();
  }
}
