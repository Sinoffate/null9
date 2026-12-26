import 'dart:async';

import 'package:flutter/foundation.dart';

import '../call/call_service.dart';

/// One device of one person. The same key under another person is another device,
/// because the key alone does not say whom someone compared the code with.
typedef _Device = (String id, String key);

/// Which devices in the call this person has compared the call code with, and who
/// arrived. Everything is forgotten when the call ends.
///
/// This goes by the keys of the call alone, because whoever has them can listen.
class CodeChecks extends ChangeNotifier {
  CodeChecks(this._state, {required this.usernameOf}) {
    _state.addListener(_onState);
    _onState();
  }

  final ValueListenable<CallState> _state;

  /// The name someone signs in with, which no two people share. Null if unknown.
  final String? Function(String userId) usernameOf;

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

  /// Everyone who arrived a short while ago and needs no warning, or null. Nobody is
  /// left out, because someone who listens in secret can arrive together with others.
  String? get news {
    final parts = [
      for (final isBack in [false, true])
        if (_news.values.where((one) => one.isBack == isBack).toList()
            case final some when some.isNotEmpty)
          _sentence([for (final one in some) one.name], isBack: isBack),
    ];
    return parts.isEmpty ? null : parts.join('. ');
  }

  final Map<_Device, ({String name, bool isBack, Timer ends})> _news = {};

  /// Everyone in the call, also this person.
  List<CallPerson> _people = const [];

  /// Every key seen in this call, by the person it was shown for.
  final Map<String, Set<String>> _seen = {};
  final Set<_Device> _compared = {};
  final Set<_Device> _new = {};
  final Set<_Device> _warned = {};
  bool _isFirst = true;

  bool isCompared(CallPerson person) => _compared.contains(_device(person));

  /// Whether they first came with another device in this call.
  bool isNew(CallPerson person) => _new.contains(_device(person));

  int get comparedCount => _others.where(isCompared).length;

  /// Those on a new device that nobody has looked at yet.
  List<CallPerson> get warnings => [
    for (final person in _others)
      if (_warned.contains(_device(person))) person,
  ];

  /// Someone's name, with their username when someone else here has the same name.
  String personName(CallPerson person) {
    String plain(CallPerson one) => one.name.trim().toLowerCase();
    final isShared = _people.any(
      (other) => other.userId != person.userId && plain(other) == plain(person),
    );
    return isShared
        ? '${person.name.trim()} (@${usernameOf(person.userId) ?? person.userId})'
        : person.name;
  }

  /// The same, with a number when they have several devices here.
  String nameOf(CallPerson person) {
    final same = [
      for (final other in _others)
        if (other.userId == person.userId) other.id,
    ];
    return same.length < 2
        ? personName(person)
        : '${personName(person)}, device ${same.indexOf(person.id) + 1}';
  }

  /// Everyone with more than one device here, and how many.
  List<(String name, int count)> get withSeveral {
    final devices = <String, List<CallPerson>>{};
    for (final person in _others) {
      (devices[person.userId] ??= []).add(person);
    }
    return [
      for (final same in devices.values)
        if (same.length > 1) (personName(same.first), same.length),
    ];
  }

  /// Notes that the person compared [seen], the code on screen when they did so.
  /// Does nothing if the code has changed since.
  void mark(CallPerson person, {required String seen, required bool matches}) {
    final device = _device(person);
    if (device == null ||
        seen != _code ||
        !_others.any((other) => _device(other) == device)) {
      return;
    }
    matches ? _compared.add(device) : _compared.remove(device);
    if (matches) _warned.remove(device);
    notifyListeners();
  }

  void dismissWarnings() {
    _warned.clear();
    notifyListeners();
  }

  static _Device? _device(CallPerson person) => switch (person.deviceKey) {
    final key? => (person.id, key),
    null => null,
  };

  void _onState() {
    final state = _state.value;
    _people = state.people;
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
    final before = {for (final person in _others) _device(person)};
    final now = {for (final person in others) _device(person)};
    final arrived = [
      for (final person in others)
        if (!before.contains(_device(person))) person,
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

  static List<Object> _describe(List<CallPerson> people) => [
    for (final person in people)
      (person.id, person.deviceKey, person.name, person.isConnected),
  ];

  void _onArrival(CallPerson person) {
    final device = _device(person)!;
    final (_, key) = device;
    final seen = _seen.putIfAbsent(person.userId, () => {});
    final isKnown = seen.contains(key);
    final hasOthers = seen.isNotEmpty;
    seen.add(key);
    // Those who were here before us did not arrive.
    if (_isFirst) return;
    if (!isKnown && hasOthers) {
      _new.add(device);
      _warned.add(device);
      return;
    }
    _news.remove(device)?.ends.cancel();
    _news[device] = (
      name: personName(person),
      isBack: isKnown,
      ends: Timer(_newsFor, () {
        _news.remove(device);
        notifyListeners();
      }),
    );
  }

  static String _sentence(List<String> names, {required bool isBack}) {
    final all = names.length == 1
        ? names.single
        : '${names.take(names.length - 1).join(', ')} and ${names.last}';
    if (!isBack) return '$all joined';
    return '$all ${names.length == 1 ? 'is' : 'are'} back';
  }

  void _dropNews() {
    for (final one in _news.values) {
      one.ends.cancel();
    }
    _news.clear();
  }

  void _forget() {
    _dropNews();
    _others = const [];
    _seen.clear();
    _new.clear();
    _warned.clear();
    _isFirst = true;
  }

  @override
  void dispose() {
    _state.removeListener(_onState);
    _dropNews();
    super.dispose();
  }
}
