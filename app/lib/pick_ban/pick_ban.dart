import 'dart:math';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import 'order.dart';

enum PickBanEnd { finished, stopped }

@immutable
class PickBanTeam {
  const PickBanTeam({required this.people, required this.decides, this.freeIn});

  /// Their ids.
  final List<String> people;

  /// The one of them who chooses for the team.
  final String decides;

  /// While [decides] is gone, the seconds until someone else can take over.
  final int? freeIn;
}

@immutable
class PickBanStep {
  const PickBanStep({
    required this.kind,
    required this.team,
    this.name,
    this.by,
  });

  final StepKind kind;

  /// 0 or 1.
  final int team;

  /// The place of the name that was chosen. Null until then.
  final int? name;

  /// Null with a [name] if the time was up, and chance decided.
  final String? by;
}

/// Two teams take turns to ban and pick names, as the server says it. Names, teams and steps
/// are meant by their place in the lists.
@immutable
class PickBan {
  const PickBan._({
    required this.id,
    required this.startedBy,
    required this.names,
    required this.teams,
    required this.steps,
    required this.hasLast,
    required this.last,
    required this.current,
    required this.stepSeconds,
    required this.secondsLeft,
    required this.startsIn,
    required this.waits,
    required this.looksAt,
    required this.end,
    required this.endedBy,
  });

  static const kind = 'pick_and_ban';

  /// Null for another kind of round, and for one that this version of the app can't show.
  static PickBan? fromJson(Json json) {
    if (json['kind'] != kind) return null;
    try {
      final names = (json['names'] as List).cast<String>().toList();
      final steps = [
        for (final step in json['steps'] as List) _readStep(step, names.length),
      ];
      final teams = [for (final team in json['teams'] as List) _readTeam(team)];
      if (teams.length != 2) throw const FormatException('Not two teams');
      return PickBan._(
        id: json['id'] as String,
        startedBy: json['started_by'] as String,
        names: names,
        teams: teams,
        steps: steps,
        hasLast: json['has_last'] as bool,
        last: _place(json['last'], names.length),
        current: _place(json['current'], steps.length),
        stepSeconds: json['step_seconds'] as int,
        secondsLeft: json['seconds_left'] as int,
        startsIn: json['starts_in'] as int,
        waits: json['waits'] as int?,
        looksAt: _place(json['looks_at'], names.length),
        end: switch (json['ended']) {
          null => null,
          'finished' => PickBanEnd.finished,
          _ => PickBanEnd.stopped,
        },
        endedBy: json['ended_by'] as String?,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  static PickBanTeam _readTeam(Object? json) => switch (json) {
    {'people': final List<Object?> people, 'decides': final String decides} =>
      PickBanTeam(
        people: people.cast<String>().toList(),
        decides: decides,
        freeIn: json['free_in'] as int?,
      ),
    _ => throw const FormatException('Not a team'),
  };

  static PickBanStep _readStep(Object? json, int names) => switch (json) {
    {'what': final what, 'team': final int team} when team == 0 || team == 1 =>
      PickBanStep(
        kind:
            StepKind.read(what) ??
            (throw const FormatException('Unknown kind')),
        team: team,
        name: _place(json['name'], names),
        by: json['by'] as String?,
      ),
    _ => throw const FormatException('Not a step'),
  };

  static int? _place(Object? json, int length) => switch (json) {
    null => null,
    final int place when place >= 0 && place < length => place,
    _ => throw const FormatException('Not a place in the list'),
  };

  final String id;
  final String startedBy;
  final List<String> names;
  final List<PickBanTeam> teams;
  final List<PickBanStep> steps;
  final bool hasLast;

  /// The name that was left at the end, if [hasLast].
  final int? last;

  /// The step that is next. Null at the end.
  final int? current;
  final int stepSeconds;

  /// For this step. It stands still while it [waits].
  final int secondsLeft;

  /// Until the coin has landed.
  final int startsIn;

  /// For how many seconds it still waits at most for whoever decides, if it does.
  final int? waits;

  /// The name that is about to be chosen. Only the team whose turn it is knows.
  final int? looksAt;
  final PickBanEnd? end;
  final String? endedBy;

  PickBanStep? get step => switch (current) {
    final at? when end == null => steps[at],
    _ => null,
  };

  /// The team whose turn it is.
  PickBanTeam? get teamNow => switch (step) {
    final step? => teams[step.team],
    null => null,
  };

  /// The step that was settled last.
  PickBanStep? get lastDone =>
      steps.where((step) => step.name != null).lastOrNull;

  bool isTaken(int name) => steps.any((step) => step.name == name);

  /// The team that someone is in. Null for those who watch.
  int? teamOf(String person) =>
      switch (teams.indexWhere((team) => team.people.contains(person))) {
        -1 => null,
        final team => team,
      };

  /// What is played, in its order. The last one is of no team.
  List<({int name, int? team})> get maps => [
    for (final step in steps)
      if (step case PickBanStep(kind: StepKind.pick, :final name?))
        (name: name, team: step.team),
    if (last case final last?) (name: last, team: null),
  ];

  /// The same, [time] after the server said it, if nothing else happened.
  PickBan after(Duration time) {
    final seconds = time.inSeconds;
    int less(int from) => max(0, from - seconds);
    return PickBan._(
      id: id,
      startedBy: startedBy,
      names: names,
      teams: [
        for (final team in teams)
          PickBanTeam(
            people: team.people,
            decides: team.decides,
            freeIn: switch (team.freeIn) {
              final free? => less(free),
              null => null,
            },
          ),
      ],
      steps: steps,
      hasLast: hasLast,
      last: last,
      current: current,
      stepSeconds: stepSeconds,
      secondsLeft: waits != null
          ? secondsLeft
          : max(0, secondsLeft - max(0, seconds - startsIn)),
      startsIn: less(startsIn),
      waits: switch (waits) {
        final waits? => less(waits),
        null => null,
      },
      looksAt: looksAt,
      end: end,
      endedBy: endedBy,
    );
  }
}
