import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../state/settings.dart';
import 'commands.dart';
import 'program_door.dart';
import 'request_desk.dart';

/// What a program did last, or why Null9 refused.
@immutable
class ProgramNote {
  const ProgramNote(this.text, this.at, {this.isRefusal = false});

  /// What it did, such as "muted you", or why it was refused.
  final String text;
  final DateTime at;
  final bool isRefusal;
}

/// A program that the person lets in.
@immutable
class ControlProgram {
  const ControlProgram({
    required this.id,
    required this.name,
    required this.keyHash,
    required this.permits,
    this.last,
    this.stoppedAt,
  });

  final String id;

  /// What the person calls it.
  final String name;

  /// The key itself is not kept.
  final String keyHash;
  final Set<Permit> permits;
  final ProgramNote? last;

  /// When it sent too much. Null unless it waits for the person since then.
  final DateTime? stoppedAt;

  ControlProgram having({
    String? keyHash,
    Set<Permit>? permits,
    ProgramNote? last,
    DateTime? Function()? stoppedAt,
  }) => ControlProgram(
    id: id,
    name: name,
    keyHash: keyHash ?? this.keyHash,
    permits: permits ?? this.permits,
    last: last ?? this.last,
    stoppedAt: stoppedAt == null ? this.stoppedAt : stoppedAt(),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'key_hash': keyHash,
    'permits': [for (final permit in permits) permit.name],
    if (last case final last?)
      'last': {
        'text': last.text,
        'at': last.at.toIso8601String(),
        if (last.isRefusal) 'refused': true,
      },
    'stopped_at': ?stoppedAt?.toIso8601String(),
  };

  /// Null if it can't be read.
  static ControlProgram? fromJson(Object? json) {
    if (json case {
      'id': final String id,
      'name': final String name,
      'key_hash': final String keyHash,
      'permits': final List<Object?> permits,
    }) {
      final known = Permit.values.asNameMap();
      return ControlProgram(
        id: id,
        name: name,
        keyHash: keyHash,
        // One that this version doesn't know is not given.
        permits: {for (final permit in permits) ?known[permit]},
        last: switch (json['last']) {
          {'text': final String text, 'at': final String at} && final last =>
            switch (DateTime.tryParse(at)) {
              final at? => ProgramNote(
                text,
                at,
                isRefusal: last['refused'] == true,
              ),
              null => null,
            },
          _ => null,
        },
        stoppedAt: switch (json['stopped_at']) {
          final String at => DateTime.tryParse(at),
          _ => null,
        },
      );
    }
    return null;
  }
}

/// Something that a program did to this person.
typedef ProgramDeed = ({ControlProgram program, Command command, String text});

/// Whether programs can reach Null9.
enum DoorState {
  /// Nothing listens.
  closed,
  opening,
  open,

  /// It should be open, but something else has its place. It is tried again and again.
  failed,

  /// This computer has no place for it.
  missing,
}

/// The programs that may control Null9, and what they may do. Nothing listens before the
/// person turns it on and lets one in.
class Programs extends ChangeNotifier {
  Programs(this._settings, {required this._door, this._now = DateTime.now}) {
    _programs = _load();
    _settings.addListener(_update);
    _update();
  }

  final Settings _settings;
  final ProgramDoor? _door;
  final DateTime Function() _now;

  static const _on = 'programs.on', _list = 'programs';
  static const longestName = 40;

  /// More would be a mistake.
  static const most = 20;

  late List<ControlProgram> _programs;
  List<ControlProgram> get all => _programs;

  DoorState _state = DoorState.closed;
  DoorState get state => _state;

  /// What does the work, while someone is signed in.
  CommandRunner? runner;

  /// What programs did, for the person to see and hear.
  Stream<ProgramDeed> get deeds => _deeds.stream;
  final _deeds = StreamController<ProgramDeed>.broadcast(sync: true);

  bool _isDisposed = false;
  Timer? _again, _saving;
  static const _pause = Duration(seconds: 30);

  /// Whether the person turned it on.
  bool get isOn => _settings.choice<bool>(_on) ?? false;
  set isOn(bool isOn) {
    _settings.setChoice(_on, isOn ? true : null);
    notifyListeners();
  }

  bool get _isWanted => _settings.triesLater && isOn && _programs.isNotEmpty;

  List<ControlProgram> _load() {
    try {
      if (_settings.choice<Object>(_list) case final String kept) {
        if (jsonDecode(kept) case final List<Object?> saved) {
          return List.unmodifiable([
            for (final one in saved) ?ControlProgram.fromJson(one),
          ]);
        }
      }
    } on FormatException {
      // Someone changed the file by hand.
    }
    return const [];
  }

  bool _wasWanted = false, _isOpen = false, _isSettling = false;

  void _update() {
    if (_isDisposed || _isWanted == _wasWanted) return;
    _wasWanted = _isWanted;
    _again?.cancel();
    _set(
      !_isWanted
          ? DoorState.closed
          : _door == null
          ? DoorState.missing
          : DoorState.opening,
    );
    unawaited(_settle());
  }

  void _set(DoorState state) {
    if (_state == state || _isDisposed) return;
    _state = state;
    // The settings tell their listeners in the middle of a change.
    scheduleMicrotask(() {
      if (!_isDisposed) notifyListeners();
    });
  }

  /// Opens or closes the door until it is as the person wants it. They can change their mind
  /// while it opens.
  Future<void> _settle() async {
    final door = _door;
    if (door == null || _isSettling) return;
    _isSettling = true;
    try {
      while (_isOpen != _shouldBeOpen) {
        if (_isOpen) {
          _isOpen = false;
          await door.close();
          continue;
        }
        _isOpen = await door.open(
          onRequest: _onRequest,
          onFlood: _onFlood,
          onGone: _fail,
        );
        if (!_isOpen) return _fail();
        if (_shouldBeOpen) {
          _tellKeys();
          _set(DoorState.open);
        }
      }
    } finally {
      _isSettling = false;
    }
  }

  bool get _shouldBeOpen => !_isDisposed && _isWanted;

  void _fail() {
    _isOpen = false;
    if (!_shouldBeOpen) return;
    _set(DoorState.failed);
    _again?.cancel();
    _again = Timer(_pause, () => unawaited(_settle()));
  }

  void _tellKeys() => _door?.allow({
    for (final program in _programs)
      if (program.stoppedAt == null) program.keyHash: program.id,
  });

  // The person's choices

  /// Lets a program in, and answers its key. Nobody can see the key again.
  ({ControlProgram program, String key}) add(String name) {
    final key = _newKey();
    final program = ControlProgram(
      id: _letters(8),
      name: name,
      keyHash: hashOfKey(key),
      permits: {
        for (final permit in Permit.values)
          if (permit.startsOn) permit,
      },
    );
    _change([..._programs, program]);
    return (program: program, key: key);
  }

  /// The old key stops working at once.
  String renewKey(ControlProgram program) {
    final key = _newKey();
    _replace(program.id, (old) => old.having(keyHash: hashOfKey(key)));
    return key;
  }

  void setPermit(
    ControlProgram program,
    Permit permit, {
    required bool isGiven,
  }) => _replace(
    program.id,
    (old) => old.having(
      permits: isGiven
          ? {...old.permits, permit}
          : old.permits.difference({permit}),
    ),
  );

  void remove(ControlProgram program) => _change([
    for (final other in _programs)
      if (other.id != program.id) other,
  ]);

  /// Undoes [remove], with the same key.
  void bringBack(ControlProgram program, {required int at}) {
    if (_find(program.id) != null) return;
    _change([..._programs]..insert(min(at, _programs.length), program));
  }

  /// Lets a program go on that sent too much.
  void forgive(ControlProgram program) {
    _door?.forgive(program.id);
    _replace(program.id, (old) => old.having(stoppedAt: () => null));
  }

  static final _random = Random.secure();

  /// 32 of them, without the ones that look alike.
  static const _alphabet = 'abcdefghijkmnpqrstuvwxyz23456789';
  static String _letters(int count) =>
      [for (var i = 0; i < count; i++) _alphabet[_random.nextInt(32)]].join();

  /// 140 random bits, so nobody guesses it.
  static String _newKey() =>
      [for (var i = 0; i < 7; i++) _letters(4)].join('-');

  ControlProgram? _find(String id) =>
      _programs.where((program) => program.id == id).firstOrNull;

  void _replace(
    String id,
    ControlProgram Function(ControlProgram old) change, {
    bool isPressing = true,
  }) => _change([
    for (final program in _programs)
      program.id == id ? change(program) : program,
  ], isPressing: isPressing);

  void _change(List<ControlProgram> programs, {bool isPressing = true}) {
    _programs = List.unmodifiable(programs);
    if (isPressing) {
      _tellKeys();
      _save();
    } else {
      // Saving tells the whole app, which is too much for each command.
      _saving ??= Timer(const Duration(seconds: 5), _save);
    }
    notifyListeners();
  }

  void _save() {
    _saving?.cancel();
    _saving = null;
    _settings.setChoice(
      _list,
      _programs.isEmpty ? null : jsonEncode(_programs),
    );
  }

  // What programs ask

  Future<String> _onRequest(ProgramRequest request) async {
    final (:command, :name, program: id) = request;
    final program = _find(id);
    if (program == null || program.stoppedAt != null || !_isWanted) {
      return ProgramDoor.refused;
    }
    final permit = command.permit;
    final result = permit != null && !program.permits.contains(permit)
        ? CommandRefused('you did not allow "${permit.title}"')
        : await runner?.run(
                command,
                name: name,
                mayUnmute: program.permits.contains(Permit.unmute),
              ) ??
              const CommandRefused('you are not signed in');
    switch (result) {
      case CommandAnswer(:final text):
        return text;
      case CommandRefused(:final why):
        _note(program, why, isRefusal: true);
        return ProgramDoor.refused;
      case CommandDone(:final deed, :final isNews):
        if (isNews) {
          _note(program, deed);
          if (!_isDisposed) {
            _deeds.add((program: program, command: command, text: deed));
          }
        }
        return ProgramDoor.done;
    }
  }

  void _note(ControlProgram program, String text, {bool isRefusal = false}) {
    if (_isDisposed) return;
    final note = ProgramNote(text, _now(), isRefusal: isRefusal);
    _replace(program.id, (old) => old.having(last: note), isPressing: false);
  }

  void _onFlood(String id) {
    if (_isDisposed) return;
    _replace(id, (old) => old.having(stoppedAt: _now));
  }

  @override
  void dispose() {
    _isDisposed = true;
    _again?.cancel();
    _saving?.cancel();
    _settings.removeListener(_update);
    unawaited(_deeds.close());
    unawaited(_settle());
    super.dispose();
  }
}

/// Gives everything below it the [Programs]. There are none on a phone.
class ProgramsScope extends InheritedNotifier<Programs> {
  const ProgramsScope({
    super.key,
    required Programs? programs,
    this.openPage,
    required super.child,
  }) : super(notifier: programs);

  /// Opens their page of the settings. Null while there is none.
  final VoidCallback? openPage;

  static Programs? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ProgramsScope>()?.notifier;

  static VoidCallback? pageOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ProgramsScope>()?.openPage;
}
