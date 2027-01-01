import 'dart:math';

/// Who plays in which of the two teams, before it starts. People are meant by their ids.
class PickBanTeams {
  final List<List<String>> _teams = [[], []];
  final List<String?> _chosen = [null, null];

  List<String> of(int team) => List.unmodifiable(_teams[team]);

  /// The one who chooses for the team. Null without anyone in it.
  String? decides(int team) => _teams[team].contains(_chosen[team])
      ? _chosen[team]
      : _teams[team].firstOrNull;

  /// Null for someone who only watches.
  int? teamOf(String person) =>
      switch (_teams.indexWhere((team) => team.contains(person))) {
        -1 => null,
        final team => team,
      };

  bool get isComplete => _teams.every((team) => team.isNotEmpty);

  void set(List<String> first, List<String> second) {
    _teams[0] = [...first];
    _teams[1] = [...second];
    _chosen.fillRange(0, 2, null);
  }

  void shuffle(List<String> people, Random random) {
    final mixed = [...people]..shuffle(random);
    final half = (mixed.length + 1) ~/ 2;
    set(mixed.sublist(0, half), mixed.sublist(half));
  }

  /// With null they only watch.
  void put(String person, int? team) {
    for (final team in _teams) {
      team.remove(person);
    }
    if (team != null) _teams[team].add(person);
  }

  void decide(String person) {
    if (teamOf(person) case final team?) _chosen[team] = person;
  }

  /// Takes out everyone else, such as those who left the call.
  void keepOnly(Set<String> here) {
    for (final team in _teams) {
      team.retainWhere(here.contains);
    }
  }

  List<Object?> toJson() => [
    for (final team in const [0, 1])
      {'people': _teams[team], 'decides': decides(team)},
  ];
}
