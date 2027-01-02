import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:material_ui/material_ui.dart';

import '../permissions/models.dart' show Role;
import '../api/null9_api.dart';
import '../permissions/names.dart' show listed, peopleText;
import '../permissions/parts.dart' show Muted;
import '../profiles/person_picture.dart';
import '../screens/call_places.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'shelf.dart';
import 'shelf_parts.dart';
import 'shelf_words.dart';

enum AudienceKind { everyone, roles, nobody }

/// Who may read a section or see a game, while someone chooses. It asks the server who that
/// is, because only the server counts.
class Audience extends ChangeNotifier {
  Audience(
    this._session,
    this.serverId,
    List<String>? roleIds, {
    this.game,
    String? verb,
  }) : verb = verb ?? (game == null ? 'see' : 'read') {
    _take(roleIds);
    unawaited(count());
    if (kind != AudienceKind.everyone) unawaited(_countEveryone());
  }

  final Session _session;
  final String serverId;

  /// The game that the section or the world is in. Null when it is about a game itself.
  ShelfGame? game;

  /// What they can do with it.
  final String verb;

  late AudienceKind _kind;
  AudienceKind get kind => _kind;
  Set<String> _roles = const {};

  /// Whether the person chose it themselves.
  bool isPicked = false;

  /// Everyone who could read it with this choice. Null while nobody knows.
  Set<String>? get readers => _readers;
  Set<String>? _readers;
  Set<String>? _everyone;
  ApiException? _problem;
  ApiException? get problem => _problem;

  /// How many there are if it is open.
  int? get everyone => _everyone?.length;

  int _counts = 0;
  bool _isDisposed = false;

  void _take(List<String>? roleIds) {
    _kind = switch (roleIds) {
      null => AudienceKind.everyone,
      [] => AudienceKind.nobody,
      _ => AudienceKind.roles,
    };
    _roles = {...?roleIds};
  }

  /// As the server takes it: null for everyone.
  List<String>? get roleIds => switch (_kind) {
    AudienceKind.everyone => null,
    AudienceKind.roles => [..._roles],
    AudienceKind.nobody => const [],
  };

  /// Whether nothing is missing. "Only these roles" needs one.
  bool get isComplete => _kind != AudienceKind.roles || _roles.isNotEmpty;

  bool holds(Role role) => _roles.contains(role.id);

  /// The roles to choose from, the highest first. Where the game is for some roles only, no
  /// other one would open anything.
  List<Role> get choices {
    final only = game?.roleIds;
    return [
      for (final role in _session.server?.roles ?? const <Role>[])
        if (!role.isEveryone &&
            (only == null || only.contains(role.id) || holds(role)))
          role,
    ];
  }

  /// Sets what the server has, without the person choosing anything.
  void reset(List<String>? roleIds) {
    isPicked = false;
    _take(roleIds);
    _changed();
  }

  /// Sets what the person chose before. Roles that are gone since then open nothing, so they
  /// don't count.
  void restore(List<String>? roleIds) {
    _take(roleIds);
    isPicked = true;
    final there = {
      for (final role in _session.server?.roles ?? const []) role.id,
    };
    _roles = _roles.intersection(there);
    _changed();
  }

  /// Whether what was chosen is on its way to the server. Nobody can change it then, or something
  /// else would be saved than what was asked about.
  bool get isLocked => _isLocked;
  bool _isLocked = false;
  set isLocked(bool isLocked) {
    if (isLocked == _isLocked || _isDisposed) return;
    _isLocked = isLocked;
    notifyListeners();
  }

  /// Leaves it to the people who may edit the shelf, as the person answered when asked.
  void close() {
    isPicked = true;
    _take(const []);
    _changed();
  }

  void pick(AudienceKind kind) {
    if (_isLocked) return;
    isPicked = true;
    if (kind == _kind) return;
    _kind = kind;
    _changed();
  }

  void pickRole(Role role, {required bool isOn}) {
    if (_isLocked) return;
    isPicked = true;
    _kind = AudienceKind.roles;
    _roles = isOn ? {..._roles, role.id} : ({..._roles}..remove(role.id));
    _changed();
  }

  void _changed() {
    _readers = null;
    unawaited(count());
    notifyListeners();
  }

  Future<Set<String>> _ask(List<String>? roleIds) async => {
    ...await _session.api.shelf.readers(
      serverId,
      roleIds: roleIds,
      gameId: game?.id,
    ),
  };

  /// Asks who can read it now. Answers whether it is still the same people as before.
  Future<bool> count() async {
    final count = ++_counts;
    final before = _readers;
    try {
      final now = await _ask(roleIds);
      if (_isDisposed || count != _counts) return false;
      _readers = now;
      _problem = null;
      if (_kind == AudienceKind.everyone) _everyone = now;
    } on ApiException catch (error) {
      if (_isDisposed || count != _counts) return false;
      _problem = error;
    }
    notifyListeners();
    return _problem == null && before != null && setEquals(before, _readers);
  }

  Future<void> _countEveryone() async {
    try {
      final all = await _ask(null);
      if (_isDisposed) return;
      _everyone = all;
      notifyListeners();
    } on ApiException {
      // The line only goes without its number.
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}

/// Lets someone choose who can read a section or see a game, and says how many that are.
class AudiencePicker extends StatelessWidget {
  const AudiencePicker({
    super.key,
    required this.session,
    required this.audience,
    this.hasPassword = false,
  });

  final Session session;
  final Audience audience;

  /// Whether what they can read has a password in it.
  final bool hasPassword;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: audience,
    builder: (context, _) {
      final palette = context.palette;
      final game = audience.game;
      final small = TextStyle(fontSize: 14, color: palette.muted);
      Widget line(AudienceKind kind, String title, String? detail) =>
          RadioListTile(
            enabled: !audience.isLocked,
            contentPadding: EdgeInsets.zero,
            value: kind,
            title: Text(title),
            subtitle: detail == null ? null : Text(detail, style: small),
          );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          RadioGroup<AudienceKind>(
            groupValue: audience.kind,
            onChanged: (kind) => audience.pick(kind!),
            child: Column(
              children: [
                line(
                  AudienceKind.everyone,
                  game == null
                      ? 'Everyone on this server'
                      : 'Everyone who sees ${game.name}',
                  switch (audience.everyone) {
                    final count? => peopleText(count),
                    null => null,
                  },
                ),
                line(
                  AudienceKind.roles,
                  'Only these roles',
                  'Pick one or more',
                ),
                line(
                  AudienceKind.nobody,
                  'Nobody else for now',
                  'Only people who may edit the shelf',
                ),
              ],
            ),
          ),
          if (audience.kind == AudienceKind.roles)
            if (audience.choices case final roles when roles.isNotEmpty)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final role in roles)
                    FilterChip(
                      label: Text(role.name),
                      selected: audience.holds(role),
                      onSelected: audience.isLocked
                          ? null
                          : (isOn) => audience.pickRole(role, isOn: isOn),
                    ),
                ],
              )
            else
              const Muted('This server has no roles yet.'),
          _Readers(session: session, audience: audience),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              Icon(Icons.info_outline, size: 18, color: palette.muted),
              Expanded(
                child: Muted(
                  'Whoever runs this server can read all of it too'
                  '${hasPassword ? ', also the password' : ''}.',
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
}

/// How many people can read it, with the faces of a few.
class _Readers extends StatelessWidget {
  const _Readers({required this.session, required this.audience});

  final Session session;
  final Audience audience;

  static const _mostFaces = 8;

  String _nameOf(String id) => session.nameOf(id, serverId: audience.serverId);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final verb = audience.verb;
    final readers = audience.readers;
    final sorted = [...?readers]
      ..sort(
        (a, b) => _nameOf(a).toLowerCase().compareTo(_nameOf(b).toLowerCase()),
      );
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              !audience.isComplete
                  ? 'Pick a role first'
                  : readers != null
                  ? '${peopleText(readers.length)} will be able to $verb it'
                  : audience.problem != null
                  ? 'Null9 could not count who can $verb it'
                  : 'Counting who can $verb it…',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
          if (sorted.isNotEmpty && audience.isComplete) ...[
            ExcludeSemantics(
              child: Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final id in sorted.take(_mostFaces))
                    PersonPicture(id: id, name: _nameOf(id), size: 24),
                ],
              ),
            ),
            TextButton(
              onPressed: () => unawaited(
                showShelfWindow(
                  context,
                  session,
                  audience.serverId,
                  _Names(
                    verb: verb,
                    people: [for (final id in sorted) (id, _nameOf(id))],
                  ),
                ),
              ),
              child: const Text('See the names'),
            ),
          ] else if (audience.problem != null && readers == null)
            OutlinedButton(
              onPressed: () => unawaited(audience.count()),
              child: const Text('Try again'),
            ),
        ],
      ),
    );
  }
}

class _Names extends StatelessWidget {
  const _Names({required this.verb, required this.people});

  final String verb;
  final List<(String, String)> people;

  @override
  Widget build(BuildContext context) => CallWindow(
    title: '${peopleText(people.length)} can $verb it',
    close: 'Close',
    children: [
      for (final (id, name) in people)
        Row(
          spacing: 12,
          children: [
            PersonPicture(id: id, name: name, size: 32),
            Expanded(child: Text(name, style: const TextStyle(fontSize: 16))),
          ],
        ),
    ],
  );
}

/// What an [audience] comes down to, such as "Only Lead and Builder".
String audienceText(Session session, Audience audience) =>
    switch (audience.kind) {
      AudienceKind.everyone when audience.game == null => 'Everyone',
      AudienceKind.everyone => 'Everyone who sees ${audience.game!.name}',
      AudienceKind.roles when !audience.isComplete => 'No role picked yet',
      _ => closedText(session.server?.roles ?? const [], audience.roleIds)!,
    };

/// Asks before fewer people can read something than before. Answers whether to go on.
Future<bool> askToClose(
  BuildContext context,
  Session session, {
  required String title,
  required Audience audience,
  required List<String>? before,
  String warning =
      'Whoever has read it may still know it, so change a password that was '
      'in it.',
}) async {
  if (before == null && audience.kind == AudienceKind.everyone) return true;
  final Set<String> old;
  try {
    old = {
      ...await session.api.shelf.readers(
        audience.serverId,
        roleIds: before,
        gameId: audience.game?.id,
      ),
    };
  } on ApiException {
    // Saving says what is wrong with the connection.
    return true;
  }
  final gone = old.difference(audience.readers ?? const {});
  if (gone.isEmpty) return true;
  if (!context.mounted) return false;
  final verb = audience.verb;
  final who = switch (audience.kind) {
    AudienceKind.roles => closedText(
      session.server?.roles ?? const [],
      audience.roleIds,
    )!,
    _ => 'Only people who may edit the shelf',
  };
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Close "$title" for ${peopleText(gone.length)}?'),
          content: SizedBox(
            width: 420,
            child: Text(
              '$who can $verb it then. $warning',
              style: const TextStyle(fontSize: 16),
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Close it'),
            ),
          ],
        ),
      ) ??
      false;
}

/// Asks before everyone can read addresses or passwords that only some people could read
/// before. Answers whether to go on.
Future<bool> askToOpen(
  BuildContext context, {
  required String title,
  required Iterable<ShelfFieldKind> holding,
  required int people,
}) async =>
    holding.isEmpty ||
    (await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Open "$title" for everyone?'),
            content: SizedBox(
              width: 420,
              child: Text(
                'There is ${listed({for (final kind in holding) kind.words})} '
                'in it. ${peopleText(people)} will be able to read it.',
                style: const TextStyle(fontSize: 16),
              ),
            ),
            actions: [
              OutlinedButton(
                autofocus: true,
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Open it'),
              ),
            ],
          ),
        ) ??
        false);

/// Asks before an address or a password goes into something that everyone can read. Answers
/// whether to leave it open, and null if the person did not say.
Future<bool?> askAboutOpen(
  BuildContext context, {
  required Iterable<ShelfFieldKind> adding,
  required int? people,
}) => showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Everyone can read this section'),
    content: SizedBox(
      width: 420,
      child: Text(
        'You are adding ${listed({for (final kind in adding) kind.words})}. '
        '${people == null ? 'Everyone who sees this game' : peopleText(people)} '
        'will be able to read it.',
        style: const TextStyle(fontSize: 16),
      ),
    ),
    actions: [
      OutlinedButton(
        onPressed: () => Navigator.pop(context, true),
        child: const Text('Leave it open'),
      ),
      FilledButton(
        autofocus: true,
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Close it first'),
      ),
    ],
  ),
);
