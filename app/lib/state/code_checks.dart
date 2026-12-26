import 'dart:async';

import 'package:flutter/foundation.dart';

import '../call/call_service.dart';

/// Which devices in the call this person has compared the call code with, and who
/// arrived. Everything is forgotten when the call ends.
///
/// This goes by the keys of the call alone, because whoever has them can listen.
class CodeChecks extends ChangeNotifier {
  CodeChecks(this._state) {
    _state.addListener(_onState);
    _onState();
  }

  final ValueListenable<CallState> _state;

  static const _newsFor = Duration(seconds: 10);

  /// Null without keys, and then nothing can be compared.
  String? get code => _code;
  String? _code;

  /// Every other device that has the keys. Two are never merged.
  List<CallPerson> get others => _others;
  List<CallPerson> _others = const [];

  /// Counts the times that someone arrived, or that the group began again.
  int get arrivals => _arrivals;
  int _arrivals = 0;

  /// The latest arrival that needs no warning, for a short while.
  String? get news => _news;
  String? _news;
  Timer? _newsEnds;

  /// Every key seen in this call, by the person it was shown for.
  final Map<String, Set<String>> _seen = {};
  final Set<String> _compared = {};
  final Set<String> _new = {};
  final Set<String> _warned = {};
  bool _isFirst = true;

  bool isCompared(CallPerson person) => _compared.contains(person.deviceKey);

  /// Whether they first came with another device in this call.
  bool isNew(CallPerson person) => _new.contains(person.deviceKey);

  int get comparedCount => _others.where(isCompared).length;

  /// Those on a new device that nobody has looked at yet.
  List<CallPerson> get warnings => [
    for (final person in _others)
      if (_warned.contains(person.deviceKey)) person,
  ];

  /// Someone's name, with a number when they have several devices here.
  String nameOf(CallPerson person) {
    final same = [
      for (final other in _others)
        if (other.userId == person.userId) other.id,
    ];
    return same.length < 2
        ? person.name
        : '${person.name}, device ${same.indexOf(person.id) + 1}';
  }

  /// Those with more than one device here, by name.
  Map<String, int> get withSeveral {
    final counts = <String, int>{};
    final names = <String, String>{};
    for (final person in _others) {
      counts[person.userId] = (counts[person.userId] ?? 0) + 1;
      names[person.userId] = person.name;
    }
    return {
      for (final MapEntry(key: id, value: count) in counts.entries)
        if (count > 1) names[id]!: count,
    };
  }

  /// Notes that the person compared [seen], the code on screen when they did so.
  /// Does nothing if the code has changed since.
  void mark(CallPerson person, {required String seen, required bool matches}) {
    final key = person.deviceKey;
    if (seen != _code || !_others.any((other) => other.deviceKey == key)) {
      return;
    }
    matches ? _compared.add(key!) : _compared.remove(key);
    if (matches) _warned.remove(key);
    notifyListeners();
  }

  void dismissWarnings() {
    _warned.clear();
    notifyListeners();
  }

  void _onState() {
    final state = _state.value;
    final code = state.code;
    if (code == null) {
      final isOver =
          state.phase == CallPhase.idle || state.phase == CallPhase.joining;
      final hadCode = _code != null;
      if (!hadCode && !(isOver && !_isFirst)) return;
      _code = null;
      // A new group can have other people in it, so the comparison is over.
      _compared.clear();
      if (isOver) _forget();
      notifyListeners();
      return;
    }
    final others = [
      for (final person in state.people)
        if (!person.isMe && person.deviceKey != null) person,
    ];
    final isNewGroup = _code == null;
    final before = {for (final person in _others) person.deviceKey};
    final now = {for (final person in others) person.deviceKey};
    final arrived = [
      for (final person in others)
        if (!before.contains(person.deviceKey)) person,
    ];
    final isSame =
        code == _code &&
        listEquals(_describe(others), _describe(_others)) &&
        !isNewGroup;
    if (isSame) return;
    _code = code;
    _others = others;
    if (isNewGroup || arrived.isNotEmpty) {
      _compared.clear();
      _arrivals++;
    }
    _compared.retainAll(now);
    _warned.retainAll(now);
    for (final person in state.people) {
      // Another device on this person's own account needs a warning too.
      if (person.deviceKey case final key? when person.isMe) {
        _seen.putIfAbsent(person.userId, () => {}).add(key);
      }
    }
    arrived.forEach(_onArrival);
    _isFirst = false;
    notifyListeners();
  }

  static List<String> _describe(List<CallPerson> people) => [
    for (final person in people)
      '${person.id} ${person.deviceKey} ${person.name}',
  ];

  void _onArrival(CallPerson person) {
    final key = person.deviceKey!;
    final seen = _seen.putIfAbsent(person.userId, () => {});
    final isKnown = seen.contains(key);
    final hasOthers = seen.isNotEmpty;
    seen.add(key);
    // Those who were here before us did not arrive.
    if (_isFirst) return;
    if (!isKnown && hasOthers) {
      _new.add(key);
      _warned.add(key);
      return;
    }
    _news = '${person.name} ${isKnown ? 'is back' : 'joined'}';
    _newsEnds?.cancel();
    _newsEnds = Timer(_newsFor, () {
      _news = null;
      notifyListeners();
    });
  }

  void _forget() {
    _newsEnds?.cancel();
    _news = null;
    _others = const [];
    _seen.clear();
    _new.clear();
    _warned.clear();
    _isFirst = true;
  }

  @override
  void dispose() {
    _state.removeListener(_onState);
    _newsEnds?.cancel();
    super.dispose();
  }
}
