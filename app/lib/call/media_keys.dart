import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

/// A program of its own that encrypts with one of the keys. Each command completes once it
/// has been done, or once the program has ended.
abstract interface class KeyHolder {
  /// Puts a key in a slot. [sound] is the one for the sound that goes along, if any.
  Future<void> setKey(int slot, Uint8List key, [Uint8List? sound]);

  /// Overwrites a key.
  Future<void> forget(int slot);

  /// Encrypts with this slot from now on. Without one, it sends nothing.
  Future<void> useSlot(int? slot);
}

const _soundOf = 'sound:';

/// The name of the key for the sounds that [person] plays from a soundboard. No person has
/// such a name.
String soundKeyOf(String person) => '$_soundOf$person';

/// Whether [name] is the name of such a key.
bool isSoundKey(String name) => name.startsWith(_soundOf);

const _cameraOf = 'camera:';

/// The name of the key for the picture from the camera of [person].
String cameraKeyOf(String person) => '$_cameraOf$person';

/// The person whose key has this name, for their voice, their sounds or their camera.
String personOfKey(String name) {
  for (final kind in const [_soundOf, _cameraOf]) {
    if (name.startsWith(kind)) return name.substring(kind.length);
  }
  return name;
}

/// Gives the media library the keys of a call at the right moments, and overwrites them
/// when they are no longer needed. See "Media keys" in `docs/call-keys.md`.
///
/// The library has 16 slots for each sender. The keys of an epoch go in slot
/// *epoch modulo 16*, and every packet names the slot of its key.
class MediaKeys {
  MediaKeys({
    required this.me,
    this.sound,
    this.camera,
    required this._write,
    required this._use,
    required this._onFailed,
    this._onUsing,
  });

  static const _slots = 16;
  static int slotOf(int epoch) => epoch % _slots;

  /// How long we keep sending with the old key while others get the new one.
  static const _switchAfter = Duration(seconds: 2);

  /// How long others' packets with an old key can still arrive.
  static const _forgetAfter = Duration(seconds: 10);

  final String me;

  /// The name of our other key, for the sounds from our soundboard, if there is one. We
  /// send with both at the same time.
  final String? sound;

  /// The same for the picture from our camera.
  final String? camera;
  final Future<void> Function(String place, int slot, Uint8List key) _write;
  final Future<void> Function(int slot) _use;
  final void Function() _onFailed;

  /// Runs when everything that we send, also from another program, uses a slot.
  final void Function(int slot)? _onUsing;

  /// The keys of each epoch that may still be needed, oldest first.
  final _epochs = <int, Map<String, Uint8List>>{};
  final _timers = <Timer>[];

  /// Whose keys each place in the library holds. We encrypt with those named after us.
  /// Each receiver has its own, because it can carry someone else later.
  late final _places = <String, String>{
    me: me,
    ?sound: ?sound,
    ?camera: ?camera,
  };

  /// The slots of each place that hold a real key.
  final _filled = <String, Set<int>>{};
  int? _sending;

  /// Counts the groups, because each one starts with the same epoch numbers.
  int _group = 0;
  Future<void> _work = Future.value();

  /// The slot that what we send must use, or null while the library has no key.
  int? get slot => _slot;
  int? _slot;

  /// Takes the keys of the next epoch, one for each person in the call. They are
  /// overwritten once they are no longer needed.
  void load(int epoch, Map<String, Uint8List> keys) {
    _epochs[epoch] = keys;
    _run(() => _writeAll(epoch, keys));
    if (_sending == null) {
      _switchTo(epoch);
    } else {
      _rewriteCurrent();
      // Each epoch has its own wait, which later ones do not restart.
      _after(_switchAfter, () => _switchTo(epoch));
    }
  }

  /// Everyone can use the keys of this epoch, so there is no need to wait.
  void everyoneHas(int epoch) {
    if (_epochs.containsKey(epoch)) _switchTo(epoch);
  }

  /// Sends with the keys of this epoch from now on. Completes once the library does.
  Future<void> useNow(int epoch) {
    everyoneHas(epoch);
    return _work;
  }

  /// Gives a place in the library to [person], or to nobody. Completes once it holds
  /// their keys and none of anyone else's.
  Future<void> place(String place, String? person) {
    _run(() async {
      person == null ? _places.remove(place) : _places[place] = person;
      final epochs = [
        for (final MapEntry(key: epoch, value: keys) in _epochs.entries)
          if (keys.containsKey(person)) epoch,
      ];
      for (final slot in {
        ...?_filled[place],
      }.difference({...epochs.map(slotOf)})) {
        await _empty(place, slot);
      }
      for (final epoch in epochs) {
        await _fill(place, epoch);
      }
    }, always: true);
    return _work;
  }

  KeyHolder? _holder;

  /// Whose keys are for the sound that [_holder] sends.
  String? _holderSound;
  bool _holderHasKeys = false;

  /// The place of [_holder], which the library does not know.
  static const _holderPlace = 'another program';

  /// Gives the key of [person] to a program, and every later one too. It says which of
  /// them to use. Only one program may have a key at a time, so that no two ever encrypt
  /// with the same one. With [sound], it gets the keys of that name too, each together
  /// with the other key of the same epoch.
  Future<void> lend(KeyHolder holder, String person, {String? sound}) {
    if (_holder != null) throw StateError('Another program has a key.');
    _holder = holder;
    _holderSound = sound;
    _holderHasKeys = false;
    unawaited(place(_holderPlace, person));
    _run(() async {
      if (_holder != holder) return;
      _holderHasKeys = true;
      if (_isLendingPaused) return;
      if (_slot case final slot?) await holder.useSlot(slot);
    }, always: true);
    return _work;
  }

  /// While this is true, the other program sends nothing, though it keeps its keys.
  bool get isLendingPaused => _isLendingPaused;
  bool _isLendingPaused = false;
  set isLendingPaused(bool isPaused) {
    if (isPaused == _isLendingPaused) return;
    _isLendingPaused = isPaused;
    if (!_holderHasKeys) return;
    // Stopping waits for nothing.
    if (isPaused) return unawaited(_holder?.useSlot(null));
    _run(() async {
      if (_isLendingPaused) return;
      if (_slot case final slot?) await _holder?.useSlot(slot);
    });
  }

  /// Call this once the program has ended.
  void takeBack(KeyHolder holder) {
    if (_holder != holder) return;
    _holder = null;
    _places.remove(_holderPlace);
    _filled.remove(_holderPlace);
  }

  /// Completes when the program that had a key at the last [clear] sends nothing any
  /// more. Null if there was none.
  Future<void>? get lendingStopped => _lendingStopped;
  Future<void>? _lendingStopped;

  /// Overwrites every key at once, because the group has ended. Completes when the
  /// library has none of them left.
  Future<void> clear() {
    _group++;
    for (final timer in _timers) {
      timer.cancel();
    }
    _timers.clear();
    _sending = null;
    _slot = null;
    // It can't see for itself that the group has ended.
    _lendingStopped = _holder?.useSlot(null);
    _epochs.keys.toList().forEach(_forget);
    return _work;
  }

  void _switchTo(int epoch) {
    final old = _sending;
    if (old != null && epoch <= old) return;
    _sending = epoch;
    _rewriteCurrent();
    _run(() async {
      if (_sending != epoch) return;
      final slot = _slot = epoch % _slots;
      await Future.wait([
        if (_holderHasKeys && !_isLendingPaused) ?_holder?.useSlot(slot),
        _use(slot),
      ]);
      if (_sending == epoch) _onUsing?.call(slot);
    });
    final done = _epochs.keys.where((other) => other < epoch).toList();
    _after(_forgetAfter, () {
      done.forEach(_forget);
      _rewriteCurrent();
    });
  }

  void _forget(int epoch) {
    final keys = _epochs.remove(epoch);
    if (keys == null) return;
    _run(() async {
      final slot = epoch % _slots;
      for (final MapEntry(key: sender, value: key) in keys.entries) {
        key.fillRange(0, key.length, 0);
        final isReused = _epochs.entries.any(
          (newer) =>
              newer.key % _slots == slot && newer.value.containsKey(sender),
        );
        if (isReused) continue;
        for (final place in _placesOf(sender)) {
          await _empty(place, slot);
        }
      }
    }, always: true);
  }

  /// Writing any key also makes its slot the one that our new tracks start on, so the
  /// key we send with has to be written last.
  void _rewriteCurrent() {
    final epoch = _sending;
    if (epoch == null) return;
    for (final own in [me, ?sound, ?camera]) {
      _run(() => _fill(own, epoch));
    }
  }

  Future<void> _writeAll(int epoch, Map<String, Uint8List> keys) async {
    for (final sender in keys.keys) {
      for (final place in _placesOf(sender)) {
        await _fill(place, epoch);
      }
    }
  }

  List<String> _placesOf(String person) => [
    for (final MapEntry(key: place, value: owner) in _places.entries)
      if (owner == person) place,
  ];

  /// Gives a place its key of [epoch], unless that has been overwritten since.
  Future<void> _fill(String place, int epoch) {
    final keys = _epochs[epoch];
    final key = keys?[_places[place]];
    final isLent = place == _holderPlace;
    if (key == null || isLent && _holder == null) return Future.value();
    final slot = slotOf(epoch);
    (_filled[place] ??= {}).add(slot);
    return isLent
        ? _holder!.setKey(slot, key, keys![_holderSound])
        : _write(place, slot, key);
  }

  Future<void> _empty(String place, int slot) async {
    if (place == _holderPlace) {
      _filled[place]?.remove(slot);
      return _holder?.forget(slot);
    }
    final random = Random.secure();
    final junk = [for (var i = 0; i < 32; i++) random.nextInt(256)];
    await _write(place, slot, Uint8List.fromList(junk));
    _filled[place]?.remove(slot);
  }

  /// Runs everything in order. After a failure, or for a group that has ended, it only
  /// overwrites keys.
  void _run(Future<void> Function() action, {bool always = false}) {
    final group = _group;
    _work = _work.then((_) async {
      if ((_hasFailed || group != _group) && !always) return;
      try {
        await action();
      } catch (_) {
        if (!_hasFailed) _onFailed();
        _hasFailed = true;
      }
    });
  }

  bool _hasFailed = false;

  void _after(Duration time, void Function() action) {
    late final Timer timer;
    timer = Timer(time, () {
      _timers.remove(timer);
      action();
    });
    _timers.add(timer);
  }
}
