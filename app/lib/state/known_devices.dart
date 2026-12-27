import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/server_address.dart';
import '../call/call_key_link.dart';
import '../call/keys/names.dart';

/// Why the app may know less about people than the person expects.
enum KnownDevicesProblem {
  /// The key store has lost everything, or it is damaged.
  lost(
    "The list of people you verified is gone from the system's key store. Compare codes "
    'with them again.',
  ),

  /// The key store can't be read now, so nobody is known until the app starts again.
  unreadable(
    "The list of people you verified can't be read from the system's key store, so "
    'everyone shows as not verified until you start Null9 again.',
  ),

  /// The last change is gone once the app closes.
  notKept(
    "The system's key store can't be used, so this change is gone once you close Null9.",
  );

  const KnownDevicesProblem(this.message);

  /// For the person.
  final String message;
}

/// A device that the person verified.
@immutable
class VerifiedDevice {
  const VerifiedDevice({
    required this.userId,
    required this.deviceKey,
    required this.name,
    required this.username,
    required this.day,
  });

  final String userId;
  final String deviceKey;

  /// Both names as they were on that [day], which has no time and no time zone.
  final String name;
  final String username;
  final DateTime day;
}

/// What another account left on this device.
@immutable
class LeftBehind {
  const LeftBehind._(this._owner, this.username, this.verifiedCount);

  final _Owner _owner;
  final String username;
  final int verifiedCount;

  String get server => _owner.server;
}

typedef _Owner = ({String server, String account});
typedef _Device = ({String userId, String key});

/// Which devices the person verified, and which ones were in their calls.
///
/// All of it stays in the system's key store. Each account on each server has a list of its
/// own, and never sees another. "Verifying a person once" in `docs/call-keys.md` has the
/// rules.
class KnownDevices extends ChangeNotifier {
  KnownDevices(
    this._store, {
    this._now = DateTime.now,
    this._shapesOf = _realShapes,
  });

  static const _forgetAfter = Duration(days: 90);
  static const _mostSeen = 1000;

  static Iterable<String> _realShapes(String name) => nameShapes(name: name);

  /// Null keeps everything in memory only.
  final SecretStore? _store;
  final DateTime Function() _now;
  final Iterable<String> Function(String name) _shapesOf;

  Iterable<String> Function(String userId) _namesOf = (_) => const [];
  void Function(KnownDevicesProblem problem) _onProblem = (_) {};

  Map<_Owner, _DeviceList> _lists = {};
  _Owner? _owner;

  /// What is wrong with the key store now, or was since the app started.
  KnownDevicesProblem? get problem => _problem;
  KnownDevicesProblem? _problem;

  void _report(KnownDevicesProblem problem) {
    _problem = problem;
    _onProblem(problem);
    notifyListeners();
  }

  /// Whether the list of whoever is signed in was looked for. Before that, an empty
  /// [verified] says nothing.
  bool get isOpen => _lists.containsKey(_owner);

  /// Runs when the person deletes what another account left here, so that everything else of
  /// that account can go too. Answers whether it is gone.
  Future<bool> Function(String server, String accountId)? onLeftBehindDeleted;

  /// Whether [_lists] has everything that is in the store. Saving would otherwise erase
  /// the rest.
  bool _isRead = false;

  /// False while the key store has a list that can't be read. An empty list then does not
  /// mean that nobody was verified.
  bool get isReadable => _isRead || !_wasSaved;

  /// Runs one use of the store after another.
  Future<void> _last = Future.value();

  /// Without a time zone, so that days can be counted.
  DateTime get _today {
    final now = _now();
    return DateTime.utc(now.year, now.month, now.day);
  }

  _DeviceList get _mine => _lists[_owner] ?? _DeviceList('');

  /// [namesOf] gives every name that someone has now, as far as the app knows.
  void listen({
    required Iterable<String> Function(String userId) namesOf,
    required void Function(KnownDevicesProblem problem) onProblem,
  }) {
    _namesOf = namesOf;
    _onProblem = onProblem;
  }

  /// Uses the list of [account] from now on. Any other list stays as it is.
  Future<void> open(ServerAddress server, Account account) {
    final owner = _owner = (server: '$server', account: account.id);
    return _opening = _open(owner, account);
  }

  /// Until this is done, a change would be lost. It can take long, when the system asks for
  /// the password of the key store first.
  Future<void> _opening = Future.value();

  Future<void> _open(_Owner owner, Account account) async {
    await _inTurn(() async {
      if (!_isRead) await _read();
    });
    final mine = _lists[owner] ??= _DeviceList(account.username);
    mine.username = account.username;
    if (mine.mayStay) {
      // The person decided this about a list that nobody was using.
      mine.mayStay = false;
      await _save();
    }
    notifyListeners();
  }

  Future<T> _inTurn<T>(Future<T> Function() action) {
    final result = _last.then((_) => action());
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }

  bool get _wasSaved => _store?.wasSaved ?? false;

  Future<void> _read() async {
    final String? saved;
    try {
      saved = await _store?.load();
    } on SecretStoreException {
      if (_wasSaved) _report(KnownDevicesProblem.unreadable);
      return;
    }
    _isRead = true;
    if (_problem == KnownDevicesProblem.unreadable) _problem = null;
    if (saved != null) {
      if (_decode(saved) case final lists?) {
        _lists = lists;
        return;
      }
    }
    if (saved == null && !_wasSaved) return;
    _report(KnownDevicesProblem.lost);
    try {
      // So that this is said only once.
      await _store?.clear();
    } on SecretStoreException {
      // It is said again next time.
    }
  }

  /// Answers whether the store has everything now.
  Future<bool> _save() => _inTurn(() async {
    if (!_isRead) return false;
    try {
      // The newest state, also when this waited for an older one.
      final lists = {
        for (final MapEntry(:key, :value) in _lists.entries)
          if (!value.isEmpty) key: value,
      };
      if (lists.isEmpty) {
        await _store?.clear();
      } else {
        await _store?.save(_encode(lists));
      }
      if (_problem == KnownDevicesProblem.notKept) {
        _problem = null;
        notifyListeners();
      }
      return true;
    } on SecretStoreException {
      return false;
    }
  });

  Future<void> _change() async {
    if (await _tryChange()) return;
    // Then it was said already, and is the reason for this.
    if (_problem == KnownDevicesProblem.unreadable) {
      _onProblem(KnownDevicesProblem.notKept);
    } else {
      _report(KnownDevicesProblem.notKept);
    }
  }

  Future<bool> _tryChange() {
    notifyListeners();
    return _save();
  }

  /// The list of whoever is signed in now, once it can be changed.
  Future<_DeviceList> _toChange() async {
    final owner = _owner;
    await _opening;
    return _lists[owner] ?? _DeviceList('');
  }

  /// Everyone verified by this account, the first one first.
  List<VerifiedDevice> get verified => List.unmodifiable(_mine.verified);

  /// The device as it was verified, or null if it never was.
  VerifiedDevice? verifiedAs(String userId, String deviceKey) => _mine.verified
      .where((one) => one.userId == userId && one.deviceKey == deviceKey)
      .firstOrNull;

  DeviceTrust trustOf(String userId, String deviceKey) {
    final mine = _mine;
    // Nobody is verified under a key that is someone else's, so the first match is enough.
    for (final one in mine.verified) {
      if (one.deviceKey != deviceKey) continue;
      return one.userId == userId
          ? DeviceTrust.verified
          : DeviceTrust.wrongPerson;
    }
    if (mine.removed.any((one) => one.key == deviceKey)) {
      return DeviceTrust.removed;
    }
    if (mine.verified.any((one) => one.userId == userId)) {
      return DeviceTrust.otherDevice;
    }
    if (_lookAlikes(userId).isNotEmpty) return DeviceTrust.sameName;
    final keys = _seenKeys(userId);
    return keys.isEmpty || keys.contains(deviceKey)
        ? DeviceTrust.notVerified
        : DeviceTrust.newDevice;
  }

  /// Whether this person was in an earlier call with this device, or it was verified.
  bool hasMet(String userId, String deviceKey) =>
      verifiedAs(userId, deviceKey) != null ||
      _mine.seen.containsKey((userId: userId, key: deviceKey));

  /// The verified device that a warning about this one is about, or null if there is none.
  /// The last one, if there are several.
  VerifiedDevice? mixedUpWith(String userId, String deviceKey) =>
      switch (trustOf(userId, deviceKey)) {
        DeviceTrust.wrongPerson => _mine.verified.lastWhere(
          (one) => one.deviceKey == deviceKey,
        ),
        DeviceTrust.otherDevice => _mine.verified.lastWhere(
          (one) => one.userId == userId,
        ),
        DeviceTrust.sameName => _lookAlikes(userId).last,
        _ => null,
      };

  Set<String> _seenKeys(String userId) => {
    for (final device in _mine.seen.keys)
      if (device.userId == userId) device.key,
  };

  /// The verified devices whose person has a name like this one.
  Iterable<VerifiedDevice> _lookAlikes(String userId) {
    final verified = _mine.verified;
    if (verified.isEmpty) return const [];
    final own = {for (final name in _namesOf(userId)) ..._shapes(name)};
    return verified.where(
      (one) => [
        one.name,
        one.username,
        ..._namesOf(one.userId),
      ].any((name) => _shapes(name).any(own.contains)),
    );
  }

  final Map<String, Iterable<String>> _knownShapes = {};

  Iterable<String> _shapes(String name) {
    // A server can make up any number of names.
    if (_knownShapes.length > 10000) _knownShapes.clear();
    return _knownShapes[name] ??= _shapesOf(name);
  }

  /// Notes that the person compared a code with this device. Only the person may cause
  /// this, never the app by itself or anything that a server sent.
  ///
  /// Does nothing for a key that is verified for someone else.
  Future<void> verify({
    required String userId,
    required String deviceKey,
    required String name,
    required String username,
  }) async {
    final mine = await _toChange();
    bool isSame(VerifiedDevice one) => one.deviceKey == deviceKey;
    if (mine.verified.any((one) => isSame(one) && one.userId != userId)) return;
    mine
      ..removed.removeWhere((one) => one.key == deviceKey)
      ..verified.removeWhere(isSame)
      ..verified.add(
        VerifiedDevice(
          userId: userId,
          deviceKey: deviceKey,
          name: name,
          username: username,
          day: _today,
        ),
      );
    await _change();
  }

  /// Takes back that [device] was verified. The app warns when it comes back.
  Future<void> remove(VerifiedDevice device) async {
    (await _toChange())
      ..verified.removeWhere((one) => one.deviceKey == device.deviceKey)
      ..removed.add((userId: device.userId, key: device.deviceKey));
    await _change();
  }

  /// Notes who was in a call. Ask only once for each call, because some key stores write
  /// everything again each time.
  Future<void> saw(Set<(String userId, String deviceKey)> devices) async {
    if (devices.isEmpty) return;
    final seen = (await _toChange()).seen;
    for (final (userId, key) in devices) {
      final device = (userId: userId, key: key);
      // The newest are at the end.
      seen.remove(device);
      seen[device] = _today;
    }
    while (seen.length > _mostSeen) {
      seen.remove(seen.keys.first);
    }
    // Nobody misses this enough to be told that it is not kept.
    await _tryChange();
  }

  /// Lists of other accounts, which the person has not decided about yet. Only the person
  /// may delete one, because a server can say that an account changed or is gone.
  List<LeftBehind> get leftBehind => _others(mayStay: false);

  /// Lists of other accounts that the person wanted to keep.
  List<LeftBehind> get kept => _others(mayStay: true);

  List<LeftBehind> _others({required bool mayStay}) => [
    for (final MapEntry(:key, :value) in _lists.entries)
      if (key != _owner && value.mayStay == mayStay && !value.isEmpty)
        LeftBehind._(key, value.username, value.verified.length),
  ];

  Future<void> keepLeftBehind(LeftBehind list) async {
    _lists[list._owner]?.mayStay = true;
    await _change();
  }

  Future<void> deleteLeftBehind(LeftBehind list) async {
    final (:server, :account) = list._owner;
    _lists.remove(list._owner);
    final isSaved = await _tryChange();
    final isRestGone = await onLeftBehindDeleted?.call(server, account) ?? true;
    if (!isSaved || !isRestGone) _report(KnownDevicesProblem.notKept);
  }

  /// Deletes the list of this account. Answers whether nothing of it is left.
  Future<bool> delete() async {
    final owner = _owner;
    await _opening;
    if (!_isRead) {
      // The others in the store must stay, so look again.
      await _inTurn(_read);
      if (!_isRead) return !_wasSaved;
    }
    final before = _lists.remove(owner);
    final after = _owner == owner && before != null
        ? _lists[owner!] = _DeviceList(before.username)
        : null;
    notifyListeners();
    if (await _save() || !_wasSaved) return true;
    // It is still in the store, so nobody may take it for gone.
    if (before != null && _lists[owner] == after && (after?.isEmpty ?? true)) {
      _lists[owner!] = before;
      notifyListeners();
    }
    return false;
  }

  String _encode(Map<_Owner, _DeviceList> lists) => jsonEncode({
    'lists': [
      for (final MapEntry(:key, :value) in lists.entries)
        {'server': key.server, 'account': key.account, ...value.toJson()},
    ],
  });

  /// Null if any of it is damaged.
  Map<_Owner, _DeviceList>? _decode(String saved) {
    try {
      final json = jsonDecode(saved) as Json;
      return {
        for (final list in (json['lists'] as List).cast<Json>())
          (
            server: list['server'] as String,
            account: list['account'] as String,
          ): _DeviceList.fromJson(
            list,
            seenSince: _today.subtract(_forgetAfter),
          ),
      };
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }
}

/// What one account on one server knows.
class _DeviceList {
  _DeviceList(this.username);

  _DeviceList.fromJson(Json json, {required DateTime seenSince})
    : username = json['username'] as String,
      mayStay = json['may_stay'] as bool {
    for (final one in (json['verified'] as List).cast<Json>()) {
      verified.add(
        VerifiedDevice(
          userId: one['user'] as String,
          deviceKey: one['key'] as String,
          name: one['name'] as String,
          username: one['username'] as String,
          day: _date(one['day'] as String),
        ),
      );
    }
    for (final one in (json['removed'] as List).cast<Json>()) {
      removed.add(_device(one));
    }
    for (final one in (json['seen'] as List).cast<Json>()) {
      final day = _date(one['day'] as String);
      if (!day.isBefore(seenSince)) seen[_device(one)] = day;
    }
  }

  String username;

  /// Whether the person wants to keep this list while another account is signed in.
  bool mayStay = false;
  final List<VerifiedDevice> verified = [];
  final Set<_Device> removed = {};

  /// The day of the last call with each one.
  final Map<_Device, DateTime> seen = {};

  bool get isEmpty => verified.isEmpty && removed.isEmpty && seen.isEmpty;

  static _Device _device(Json json) =>
      (userId: json['user'] as String, key: json['key'] as String);

  static DateTime _date(String day) => DateTime.parse('${day}T00:00Z');

  static String _day(DateTime day) => day.toIso8601String().substring(0, 10);

  Json toJson() => {
    'username': username,
    'may_stay': mayStay,
    'verified': [
      for (final one in verified)
        {
          'user': one.userId,
          'key': one.deviceKey,
          'name': one.name,
          'username': one.username,
          'day': _day(one.day),
        },
    ],
    'removed': [
      for (final one in removed) {'user': one.userId, 'key': one.key},
    ],
    'seen': [
      for (final MapEntry(:key, :value) in seen.entries)
        {'user': key.userId, 'key': key.key, 'day': _day(value)},
    ],
  };
}
