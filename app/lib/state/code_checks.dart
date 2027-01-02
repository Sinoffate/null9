import 'dart:async';

import 'package:flutter/foundation.dart';

import '../guests/models.dart';
import '../call/call_key_link.dart';
import '../call/call_service.dart';
import 'known_devices.dart';

/// One device of one person. The same key under another person is another device,
/// because the key alone does not say whom someone compared the code with.
typedef _Device = (String id, String key);

/// What there is to say about a device for a moment.
enum _News {
  joined,
  isBack,
  joinedOnNew,

  /// It was here first, and is new since an earlier call.
  isOnNew;

  String about(List<String> names) {
    final isOne = names.length == 1;
    final all = isOne
        ? names.single
        : '${names.take(names.length - 1).join(', ')} and ${names.last}';
    final device = isOne ? 'a new device' : 'new devices';
    return switch (this) {
      joined => '$all joined',
      isBack => '$all ${isOne ? 'is' : 'are'} back',
      joinedOnNew => '$all joined on $device',
      isOnNew => '$all ${isOne ? 'is' : 'are'} on $device',
    };
  }
}

/// Everything on screen while two people compare their code. The code itself changes when
/// either of their devices does.
typedef PersonCheck = ({
  String id,
  String deviceKey,
  String name,
  String username,
  String code,

  /// Whether the app can know them again in later calls, which is not so for a guest.
  bool canRemember,
});

/// Which devices in the call this person has compared the call code with, and who
/// arrived. That is forgotten when the call ends. Whom they verified is not.
///
/// This goes by the keys of the call alone, because whoever has them can listen.
class CodeChecks extends ChangeNotifier {
  CodeChecks(
    this._state, {
    required this.usernameOf,
    required this._known,
    required this._personCodeOf,
    this._canRemember = _always,
    this.guestSignOf = _nobody,
  }) {
    _state.addListener(_onState);
    _known.addListener(notifyListeners);
    _onState();
  }

  final ValueListenable<CallState> _state;

  /// The name someone signs in with, which no two people share. Null if unknown.
  final String? Function(String userId) usernameOf;
  final KnownDevices _known;
  final String? Function(CallPerson person) _personCodeOf;

  /// Whether someone's device may be noted for later calls.
  final bool Function(String userId) _canRemember;

  /// What tells a guest apart, such as "guest of Ann". Null for everyone else.
  final GuestSign? Function(String userId) guestSignOf;

  static bool _always(String userId) => true;
  static GuestSign? _nobody(String userId) => null;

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
      for (final what in _News.values)
        if ([
              for (final MapEntry(key: device, value: one) in _news.entries)
                if (one.what == what) _nameNow(device) ?? one.name,
            ]
            case final names when names.isNotEmpty)
          what.about(names),
    ];
    return parts.isEmpty ? null : parts.join('. ');
  }

  final Map<_Device, ({String name, _News what, Timer ends})> _news = {};

  /// Everyone in the call, also this person.
  List<CallPerson> _people = const [];

  /// Every key seen in this call, by the person it was shown for.
  final Map<String, Set<String>> _seen = {};

  /// Every other device that was in this call, until it is noted for later calls.
  final Set<(String userId, String key)> _met = {};
  final Set<_Device> _compared = {};
  final Set<_Device> _new = {};

  /// The messages about someone that the person has closed, by what they said.
  final Set<(_Device?, DeviceTrust)> _dismissed = {};
  bool _isFirst = true;

  bool isCompared(CallPerson person) => _compared.contains(_device(person));

  /// Whether they first came with another device in this call, and never had this one in an
  /// earlier call.
  bool isNew(CallPerson person) => _new.contains(_device(person));

  int get comparedCount => _others.where(isCompared).length;

  /// Whether something is wrong with anyone here, or may well be. Closing a message about
  /// them does not change that.
  bool get hasWarning => _others.any((person) => trustOf(person).isWarning);

  /// Everyone who needs a warning, unless the person closed that message in this call. The
  /// most serious one is first.
  List<CallPerson> get warnings => [
    for (final person in sorted)
      if (trustOf(person) case final trust
          when trust.isWarning &&
              !_dismissed.contains((_device(person), trust)))
        person,
  ];

  /// [others], with those who need a look first and the verified ones last.
  List<CallPerson> get sorted {
    int place(CallPerson person) {
      final trust = trustOf(person);
      // The rest of the list goes from the most serious to the least.
      return trust == DeviceTrust.verified
          ? DeviceTrust.values.length
          : trust.index;
    }

    final all = [
      for (final (index, person) in _others.indexed)
        (place(person), index, person),
    ]..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
    return [for (final (_, _, person) in all) person];
  }

  /// Someone's name, with their username when someone else here has the same name.
  String personName(CallPerson person) {
    String plain(CallPerson one) => one.name.trim().toLowerCase();
    final isShared = _people.any(
      (other) => other.userId != person.userId && plain(other) == plain(person),
    );
    if (!isShared) return person.name;
    return '${person.name.trim()} (${noteOf(person.userId)})';
  }

  /// What tells someone apart from others with the same name.
  String noteOf(String userId) =>
      guestSignOf(userId)?.inText ?? '@${usernameOf(userId) ?? userId}';

  /// The name of a device that is still here. The server can say it after the keys did.
  String? _nameNow(_Device device) => switch (_others
      .where((person) => _device(person) == device)
      .firstOrNull) {
    final person? => personName(person),
    null => null,
  };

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
    notifyListeners();
  }

  /// What the app knows about [person]'s device from this and earlier calls.
  DeviceTrust trustOf(CallPerson person) => switch (person.deviceKey) {
    final key? => switch (_known.trustOf(person.userId, key)) {
      DeviceTrust.notVerified when isNew(person) => DeviceTrust.newDevice,
      final trust => trust,
    },
    null => DeviceTrust.notVerified,
  };

  /// Whom the person verified before, and why that makes them warn about [person]. Null if
  /// it does not.
  VerifiedDevice? verifiedInstead(CallPerson person) =>
      switch (person.deviceKey) {
        final key? => _known.mixedUpWith(person.userId, key),
        null => null,
      };

  /// What is wrong with the list of verified people, if anything is.
  KnownDevicesProblem? get knownProblem => _known.problem;

  /// The name that [person] was verified under, if they have another one now.
  String? oldNameOf(CallPerson person) {
    final key = person.deviceKey;
    if (key == null) return null;
    final name = _known.verifiedAs(person.userId, key)?.name;
    return name == person.name ? null : name;
  }

  /// What to show for comparing codes with [person]. Null if they can't be verified now.
  PersonCheck? checkOf(CallPerson person) {
    final device = _device(person);
    final now = _others.where((other) => _device(other) == device).firstOrNull;
    if (device == null || now == null || _code == null) return null;
    if (trustOf(now) == DeviceTrust.wrongPerson) return null;
    final canRemember = _canRemember(now.userId);
    final username = usernameOf(now.userId) ?? (canRemember ? null : '');
    final code = _personCodeOf(now);
    if (username == null || code == null) return null;
    return (
      id: now.id,
      deviceKey: device.$2,
      name: now.name,
      username: username,
      code: code,
      canRemember: canRemember,
    );
  }

  /// Notes that the person compared [seen], which was on screen until now. Answers false,
  /// and does nothing, if any of it has changed since. Then they have to start again.
  Future<bool> confirm(PersonCheck seen) async {
    final person = _others
        .where((other) => _device(other) == (seen.id, seen.deviceKey))
        .firstOrNull;
    if (person == null || !seen.canRemember || checkOf(person) != seen) {
      return false;
    }
    await _known.verify(
      userId: person.userId,
      deviceKey: seen.deviceKey,
      name: seen.name,
      username: seen.username,
    );
    return true;
  }

  /// Closes the message about [person]. It comes back in the next call, or when there is
  /// something else to say.
  void dismissWarning(CallPerson person) {
    _dismissed.add((_device(person), trustOf(person)));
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
    _met.addAll([
      for (final person in others) (person.userId, person.deviceKey!),
    ]);
    if (isNewGroup || arrived.isNotEmpty) {
      _compared.clear();
      _arrivals++;
    }
    _compared.retainAll(now);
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
    if (!_isFirst &&
        !isKnown &&
        hasOthers &&
        !_known.hasMet(person.userId, key)) {
      _new.add(device);
    }
    final trust = trustOf(person);
    final isOnNew = trust == DeviceTrust.newDevice;
    // It gets a warning, or was here first and is as before.
    if (trust.isWarning && isNew(person) || _isFirst && !isOnNew) return;
    _news.remove(device)?.ends.cancel();
    _news[device] = (
      name: personName(person),
      what: switch (null) {
        _ when isKnown => _News.isBack,
        _ when !isOnNew => _News.joined,
        _ => _isFirst ? _News.isOnNew : _News.joinedOnNew,
      },
      ends: Timer(_newsFor, () {
        _news.remove(device);
        notifyListeners();
      }),
    );
  }

  void _dropNews() {
    for (final one in _news.values) {
      one.ends.cancel();
    }
    _news.clear();
  }

  void _noteMet() {
    unawaited(
      _known.saw({
        for (final one in _met)
          if (_canRemember(one.$1)) one,
      }),
    );
    _met.clear();
  }

  void _forget() {
    _noteMet();
    _dropNews();
    _others = const [];
    _seen.clear();
    _new.clear();
    _dismissed.clear();
    _isFirst = true;
  }

  @override
  void dispose() {
    _state.removeListener(_onState);
    _known.removeListener(notifyListeners);
    _noteMet();
    _dropNews();
    super.dispose();
  }
}
