import 'dart:async';

import 'package:dbus/dbus.dart';

import 'held_keys.dart';
import 'hold_trigger.dart';
import 'hold_watcher.dart';
import 'hotkey.dart';
import 'hotkey_presses.dart';
import 'hotkey_watcher.dart';
import 'screen_lock.dart';
import 'shortcut_signals.dart';
import 'start_result.dart';

const _portal = 'org.freedesktop.portal.Desktop';
final _portalPath = DBusObjectPath('/org/freedesktop/portal/desktop');
const _shortcuts = 'org.freedesktop.portal.GlobalShortcuts';
const _request = 'org.freedesktop.portal.Request';
const _session = 'org.freedesktop.portal.Session';

/// Uses the shortcut service that Wayland desktops offer, the GlobalShortcuts portal.
///
/// The desktop asks the person first, and tells the app only about the shortcuts they
/// agreed to.
///
/// The talk key, the other keys to hold and the hotkeys share one request. KDE forgets every shortcut that an app's
/// newest request leaves out, and asks the person again when it comes back.
class PortalShortcuts {
  PortalShortcuts({
    required this.appId,
    required this.nameOf,
    this.silenceLimit,
    this.trustsReleases = true,
    DBusClient Function()? connect,
  }) : _connect = connect ?? DBusClient.session;

  /// The name of the app's installed `.desktop` file, without its ending.
  final String appId;

  /// The name of an action, which the desktop shows to the person.
  final String Function(String action) nameOf;
  final Duration? silenceLimit;

  /// Whether a key was let go for certain when the desktop says so.
  final bool trustsReleases;
  final DBusClient Function() _connect;

  late final HoldWatcher talk = _talk;
  late final HeldKeysWatcher held = _held;
  late final HotkeyWatcher hotkeys = _presses;
  late final _talk = _PortalTalk(this);
  late final _held = _PortalHeldKeys(this);
  late final _presses = _PortalHotkeys(this);

  HoldKey? _talkKey;
  var _heldKeys = const <String, HoldKey>{};
  var _hotkeys = const <String, Hotkey>{};
  _Connection? _connection;

  /// Says what to ask the desktop for as soon as either one starts, so that it hears about
  /// all of it at once.
  void choose({
    required HoldTrigger? talkKey,
    required Map<String, HoldTrigger> held,
    required Map<String, Hotkey> hotkeys,
  }) {
    _talkKey = talkKey is HoldKey && _canUse(talkKey) ? talkKey : null;
    _heldKeys = _usable(held);
    _hotkeys = {...hotkeys}
      ..removeWhere((_, hotkey) => !_canUse(hotkey.trigger));
  }

  static bool _canUse(HoldTrigger trigger) =>
      trigger is HoldKey && trigger.shortcutName != null;

  static Map<String, HoldKey> _usable(Map<String, HoldTrigger> keys) => {
    for (final MapEntry(key: action, value: key) in keys.entries)
      if (key is HoldKey && _canUse(key)) action: key,
  };

  /// Opens the desktop's own settings for these shortcuts. False if it can't, and then the
  /// person has to open the desktop's keyboard settings.
  Future<bool> openDesktopSettings() async =>
      await _connection?.configure() ?? false;

  /// Asks for everything chosen on behalf of [side], unless that was done already.
  Future<_Answer> _ask(_Side side) async {
    final turn = side.turn;
    var connection = _open(side);
    var answer = await connection.answer;
    // Another side may have asked for something newer, which includes this.
    while (answer is _Failed && answer.wasStopped && turn == side.turn) {
      final newer = _connection;
      if (newer == null || identical(newer, connection)) break;
      connection = newer;
      answer = await connection.answer;
    }
    return turn == side.turn ? answer : _Failed.stopped();
  }

  _Connection _open(_Side side) {
    final wanted = [
      if (_talkKey case final key?) ..._Shortcut.forTalking(key),
      for (final MapEntry(key: action, value: key) in _heldKeys.entries)
        ..._Shortcut.forHolding(action, key, nameOf(action)),
      for (final MapEntry(key: action, value: hotkey) in _hotkeys.entries)
        _Shortcut.forAction(action, hotkey, nameOf(action)),
    ];
    final old = _connection;
    if (old != null && old.covers(wanted)) return old;
    return _replace(old, wanted, askedBy: side);
  }

  /// Takes the old one's place before any wait, so that stopping always finds the new one.
  _Connection _replace(
    _Connection? old,
    List<_Shortcut> wanted, {
    _Side? askedBy,
  }) {
    final connection = _connection = _Connection(
      _connect(),
      wanted,
      ShortcutSignals(_talk.state, silenceLimit: silenceLimit),
      HotkeyPresses(_presses.pressed),
      _HeldSignals(this),
      isTalkWatched: () => _talk.isOn,
    );
    connection.answer = _bind(connection, old, askedBy);
    return connection;
  }

  Future<_Answer> _bind(
    _Connection connection,
    _Connection? old,
    _Side? askedBy,
  ) async {
    await old?.close();
    _Answer answer;
    try {
      answer = await connection.bind(appId);
    } on _Closed {
      answer = _Failed.stopped();
    } on DBusUnknownInterfaceException {
      answer = _Failed.because(CannotWatchReason.noShortcutService);
    } on DBusServiceUnknownException {
      answer = _Failed.because(CannotWatchReason.noShortcutService);
    } on Object {
      answer = _Failed.because(CannotWatchReason.systemError);
    }
    if (answer is _Bound) {
      unawaited(
        connection.closed.then((_) {
          // Whoever closes it on purpose lets go of it first.
          if (!identical(_connection, connection)) return;
          _connection = null;
          _tellLost();
        }),
      );
      return answer;
    }
    await connection.close();
    if (!identical(_connection, connection)) return answer;
    _connection = null;
    final before = old?.bound ?? const <_Shortcut>[];
    if (before.isEmpty) return answer;
    if (answer is _Failed && answer.result is! Refused) {
      _tellLost(except: askedBy);
      return answer;
    }
    // The person refused what one side asked for. The others keep what they had.
    final kept = [
      for (final shortcut in before)
        if (_sideOf(shortcut) case final side
            when side.isOn && !identical(side, askedBy))
          shortcut,
    ];
    if (kept.isNotEmpty) _replace(null, kept);
    return answer;
  }

  _Side _sideOf(_Shortcut shortcut) => switch (shortcut.use) {
    _Use.talk => _talk,
    _Use.hold => _held,
    _Use.press => _presses,
  };

  void _tellLost({_Side? except}) {
    for (final side in <_Side>[_talk, _held, _presses]) {
      if (side.isOn && !identical(side, except)) side.lostEvents.add(null);
    }
  }

  Future<void> _closeIfUnused() async {
    if (_talk.isOn || _held.isOn || _presses.isOn) return;
    final connection = _connection;
    _connection = null;
    await connection?.close();
  }
}

/// The talk key, the other keys to hold, or the hotkeys.
class _Side {
  _Side(this.portal);

  final PortalShortcuts portal;
  final lostEvents = StreamController<void>.broadcast();
  var isOn = false;

  /// Counts starts and stops, so that an older start gives way.
  var turn = 0;

  Stream<void> get lost => lostEvents.stream;
}

class _PortalTalk extends _Side implements HoldWatcher {
  _PortalTalk(super.portal);

  final state = HeldState();

  @override
  Stream<bool> get changes => state.changes;

  @override
  bool get isHeld => state.isHeld;

  @override
  Future<StartResult> start(
    HoldTrigger trigger, {
    // The desktop reports only new presses.
    bool afterRelease = false,
  }) async {
    if (trigger is! HoldKey || !PortalShortcuts._canUse(trigger)) {
      await stop();
      return const CannotWatch(CannotWatchReason.triggerNotSupported);
    }
    turn++;
    isOn = true;
    state.set(false);
    portal._talkKey = trigger;
    final answer = await portal._ask(this);
    return answer.resultFor(_Shortcut.talkName(trigger, ''));
  }

  @override
  Future<void> stop() async {
    turn++;
    isOn = false;
    await portal._closeIfUnused();
    state.set(false);
  }
}

class _PortalHeldKeys extends _Side implements HeldKeysWatcher {
  _PortalHeldKeys(super.portal);

  final keys = HeldKeys();

  @override
  Stream<(String, HeldSign)> get changes => keys.changes;

  @override
  Future<Map<String, StartResult>> start(Map<String, HoldTrigger> keys) async {
    this.keys.loseAll();
    final usable = portal._heldKeys = PortalShortcuts._usable(keys);
    _Answer? answer;
    if (usable.isEmpty) {
      await stop();
    } else {
      turn++;
      isOn = true;
      answer = await portal._ask(this);
    }
    return {
      for (final action in keys.keys)
        action: switch (usable[action]) {
          final key? => answer!.resultFor(_Shortcut.holdName(action, key, '')),
          null => const CannotWatch(CannotWatchReason.triggerNotSupported),
        },
    };
  }

  @override
  Future<void> stop() async {
    turn++;
    isOn = false;
    keys.loseAll();
    await portal._closeIfUnused();
  }
}

/// Follows the desktop's signals about the keys to hold, other than the talk key.
///
/// [ShortcutSignals] says what the desktops do wrong. A wrong release closes the talk key a
/// little early, but here it would open the normal microphone while the person whispers. So
/// it only counts as one where the desktop is right about it.
class _HeldSignals {
  _HeldSignals(this._portal);

  final PortalShortcuts _portal;
  final _silences = <String, Timer>{};
  var _isLocked = false;

  HeldKeys get _keys => _portal._held.keys;
  bool get trustsReleases => _portal.trustsReleases;

  void activated(String action) {
    if (_isLocked || !_portal._held.isOn) return;
    _keys.down(action);
    _silences.remove(action)?.cancel();
    if (_portal.silenceLimit case final limit?) {
      _silences[action] = Timer(limit, () => _keys.lose(action));
    }
  }

  /// The release of [action]'s key, or of the talk key if that is null.
  void deactivated(String? action) {
    if (!trustsReleases) return loseAll();
    if (action == null) return;
    _silences.remove(action)?.cancel();
    _keys.up(action);
  }

  void lockChanged({required bool locked}) {
    _isLocked = locked;
    if (locked) loseAll();
  }

  void loseAll() {
    for (final timer in _silences.values) {
      timer.cancel();
    }
    _silences.clear();
    _keys.loseAll();
  }
}

class _PortalHotkeys extends _Side implements HotkeyWatcher {
  _PortalHotkeys(super.portal);

  final _events = StreamController<String>.broadcast();

  @override
  Stream<String> get presses => _events.stream;

  void pressed(String name) {
    if (!isOn) return;
    for (final MapEntry(key: action, value: hotkey)
        in portal._hotkeys.entries) {
      if (_Shortcut.actionName(action, hotkey) == name) _events.add(action);
    }
  }

  @override
  Future<Map<String, StartResult>> start(Map<String, Hotkey> hotkeys) async {
    final usable = {...hotkeys}
      ..removeWhere((_, hotkey) => !PortalShortcuts._canUse(hotkey.trigger));
    portal._hotkeys = usable;
    _Answer? answer;
    if (usable.isEmpty) {
      await stop();
    } else {
      turn++;
      isOn = true;
      answer = await portal._ask(this);
    }
    return {
      for (final MapEntry(key: action, value: hotkey) in hotkeys.entries)
        action: usable.containsKey(action)
            ? answer!.resultFor(_Shortcut.actionName(action, hotkey))
            : const CannotWatch(CannotWatchReason.triggerNotSupported),
    };
  }

  @override
  Future<void> stop() async {
    turn++;
    isOn = false;
    await portal._closeIfUnused();
  }
}

enum _Use { talk, hold, press }

/// One shortcut as the desktop sees it.
///
/// Desktops remember a shortcut by its name and ignore a new key for it, so each key gets
/// names of its own.
class _Shortcut {
  const _Shortcut(
    this.use,
    this.name,
    this.description,
    this.keys, {
    this.action,
  });

  factory _Shortcut.forAction(
    String action,
    Hotkey hotkey,
    String description,
  ) => _Shortcut(
    _Use.press,
    actionName(action, hotkey),
    description,
    [
      if (hotkey.ctrl) 'CTRL',
      if (hotkey.shift) 'SHIFT',
      if (hotkey.alt) 'ALT',
      (hotkey.trigger as HoldKey).shortcutName!,
    ].join('+'),
  );

  static List<_Shortcut> forTalking(HoldKey key) => _withHeld(
    key,
    _Use.talk,
    'Push to talk',
    nameWith: (held) => talkName(key, held),
  );

  static List<_Shortcut> forHolding(
    String action,
    HoldKey key,
    String description,
  ) => _withHeld(
    key,
    _Use.hold,
    description,
    action: action,
    nameWith: (held) => holdName(action, key, held),
  );

  /// Without the combinations, the key does nothing while Shift or Ctrl is held, as it is
  /// when running or crouching in many games.
  static List<_Shortcut> _withHeld(
    HoldKey key,
    _Use use,
    String description, {
    required String Function(String held) nameWith,
    String? action,
  }) => [
    for (final MapEntry(key: held, value: prefix) in _held.entries)
      _Shortcut(
        use,
        nameWith(held),
        '$description${_whileHeld[held]}',
        '$prefix${key.shortcutName}',
        action: action,
      ),
  ];

  final _Use use;

  /// What the app calls it, for [_Use.hold].
  final String? action;

  final String name;

  /// The desktop shows this to the person.
  final String description;
  final String keys;

  static String talkName(HoldKey key, String held) =>
      held.isEmpty ? 'talk-${key.id}' : 'talk-${key.id}-$held';

  static String holdName(String action, HoldKey key, String held) =>
      held.isEmpty ? 'hold-$action-${key.id}' : 'hold-$action-${key.id}-$held';

  static String actionName(String action, Hotkey hotkey) =>
      'do-$action-${hotkey.id}';

  static const _held = {
    '': '',
    'shift': 'SHIFT+',
    'ctrl': 'CTRL+',
    'alt': 'ALT+',
    'ctrl-shift': 'CTRL+SHIFT+',
  };

  static const _whileHeld = {
    '': '',
    'shift': ' while Shift is held',
    'ctrl': ' while Ctrl is held',
    'alt': ' while Alt is held',
    'ctrl-shift': ' while Ctrl and Shift are held',
  };

  DBusValue toDBus() => DBusStruct([
    DBusString(name),
    DBusDict.stringVariant({
      'description': DBusString(description),
      'preferred_trigger': DBusString(keys),
    }),
  ]);
}

sealed class _Answer {
  const _Answer();

  StartResult resultFor(String name);
}

class _Bound extends _Answer {
  const _Bound(this.keys);

  /// What the desktop calls each shortcut's key. Empty for those without one.
  final Map<String, String> keys;

  bool get isComplete => keys.values.every((key) => key.isNotEmpty);

  @override
  StartResult resultFor(String name) {
    final key = keys[name] ?? '';
    return key.isEmpty ? const NoKeyChosen() : Watching(chosenByDesktop: key);
  }
}

class _Failed extends _Answer {
  const _Failed(this.result);
  _Failed.because(CannotWatchReason reason) : this(CannotWatch(reason));
  _Failed.stopped() : this.because(CannotWatchReason.stopped);

  final StartResult result;

  bool get wasStopped => switch (result) {
    CannotWatch(reason: CannotWatchReason.stopped) => true,
    _ => false,
  };

  @override
  StartResult resultFor(String name) => result;
}

class _Closed implements Exception {}

/// One connection to the desktop, for one list of shortcuts.
class _Connection {
  _Connection(
    this._client,
    this._wanted,
    this._signals,
    this._presses,
    this._holds, {
    required this.isTalkWatched,
  }) {
    // Nobody may be waiting when it closes.
    _closed.future.ignore();
  }

  final DBusClient _client;
  final List<_Shortcut> _wanted;
  final ShortcutSignals _signals;
  final HotkeyPresses _presses;
  final _HeldSignals _holds;
  final bool Function() isTalkWatched;

  /// Completes once the desktop has answered, and the person if it asks them.
  late final Future<_Answer> answer;
  _Bound? _bound;
  final _subscriptions = <StreamSubscription<void>>[];
  final _waiting = <String, Completer<(int, Map<String, DBusValue>)>>{};
  final _closed = Completer<Never>();
  DBusObjectPath? _sessionPath;
  var _count = 0;

  /// What the desktop agreed to.
  List<_Shortcut> get bound => _bound == null ? const [] : _wanted;

  /// Whether asking for [wanted] again could change nothing. The person can give a shortcut
  /// without a key one later, so that is worth asking.
  bool covers(List<_Shortcut> wanted) {
    if (_closed.isCompleted || !(_bound?.isComplete ?? true)) return false;
    final names = {for (final shortcut in _wanted) shortcut.name};
    return names.length == wanted.length &&
        wanted.every((shortcut) => names.contains(shortcut.name));
  }

  Future<void> get closed => _closed.future.then((_) {}, onError: (_) {});

  Future<_Answer> bind(String appId) async {
    if (_closed.isCompleted) throw _Closed();
    await Future.any([_client.ping(), _closed.future]);
    await _register(appId);
    final version = await _version();
    if (version < 1) {
      return _Failed.because(CannotWatchReason.noShortcutService);
    }
    await _listen();

    final (created, session) = await _ask('CreateSession', const [], {
      'session_handle_token': const DBusString('null9'),
    });
    if (created != 0) {
      return _Failed.because(CannotWatchReason.systemError);
    }
    _sessionPath = DBusObjectPath(session['session_handle']!.asString());

    final (bound, answer) = await _ask('BindShortcuts', [
      _sessionPath!,
      DBusArray(DBusSignature('(sa{sv})'), [
        for (final shortcut in _wanted) shortcut.toDBus(),
      ]),
      // The window the prompt belongs to. Flutter can't name its window here.
      const DBusString(''),
    ], const {});
    if (bound == 1) return const _Failed(Refused());
    if (bound != 0) {
      return _Failed.because(CannotWatchReason.systemError);
    }
    _presses.begin();
    return _bound = _Bound(_keys(answer['shortcuts']));
  }

  static Map<String, String> _keys(DBusValue? shortcuts) => {
    for (final shortcut in shortcuts?.asArray() ?? const <DBusValue>[])
      if (shortcut.asStruct() case [final name, final details])
        name.asString(): _readable(
          details.asStringVariantDict()['trigger_description']?.asString() ??
              '',
        ),
  };

  /// GNOME 50 says `Press <Shift><Control>m`. Other text stays as it is.
  static String _readable(String key) {
    final match = RegExp(r'^Press ((?:<\w+>)*)(\w+)$').firstMatch(key);
    if (match == null) return key;
    final last = match[2]!.replaceAll('_', ' ');
    return [
      for (final held in RegExp(r'\w+').allMatches(match[1]!))
        held[0] == 'Control' ? 'Ctrl' : held[0]!,
      if (last.length == 1) last.toUpperCase() else last,
    ].join(' + ');
  }

  /// Tells the desktop which app is asking. Older desktops have no way to, and some refuse
  /// when the app is not installed. Asking for the shortcut then shows if it matters.
  Future<void> _register(String appId) async {
    try {
      await _call('org.freedesktop.host.portal.Registry', 'Register', [
        DBusString(appId),
        DBusDict.stringVariant(const {}),
      ]);
    } on DBusMethodResponseException {
      return;
    }
  }

  Future<int> _version() async {
    final answer = await _call('org.freedesktop.DBus.Properties', 'Get', const [
      DBusString(_shortcuts),
      DBusString('version'),
    ]);
    return answer.values.single.asVariant().asUint32();
  }

  Future<void> _listen() async {
    void on(String interface, String? name, void Function(DBusSignal) handle) =>
        _on(
          DBusSignalStream(
            _client,
            sender: _portal,
            interface: interface,
            name: name,
          ),
          handle,
        );

    on(_request, 'Response', (signal) {
      final [code, results] = signal.values;
      _waiting.remove(signal.path.value)?.complete((
        code.asUint32(),
        results.asStringVariantDict(),
      ));
    });
    // Together, because two streams can swap a press and its release.
    on(_shortcuts, null, (signal) {
      switch (signal.name) {
        case 'Activated' when _isOurs(signal):
          _activated(signal.values[1].asString());
        case 'Deactivated' when _isOurs(signal):
          _deactivated(signal.values[1].asString());
      }
    });
    on(_session, 'Closed', (signal) {
      if (signal.path == _sessionPath) unawaited(close());
    });
    _on(_client.nameOwnerChanged, (event) {
      if (event.name == _portal && event.newOwner == null) unawaited(close());
    });
    for (final changes in screenLockChanges(_client)) {
      _on(changes, _lockChanged);
    }
    // The bus answers in order, so every subscription above is in place after this.
    await Future.any([_client.ping(), _closed.future]);
    final locked = await Future.any([isScreenLocked(_client), _closed.future]);
    if (locked) _lockChanged(true);
  }

  void _activated(String name) {
    // The desktop can still remember a shortcut from before, which must not open the
    // microphone.
    final shortcut = _find(name);
    switch (shortcut?.use) {
      case _Use.press:
        _presses.activated(name);
      case _Use.hold:
        _holds.activated(shortcut!.action!);
      case _Use.talk when isTalkWatched():
        _signals.activated();
      case _:
    }
  }

  void _deactivated(String name) {
    final shortcut = _find(name);
    if (shortcut?.use == _Use.press) return _presses.deactivated(name);
    _holds.deactivated(shortcut?.action);
    // Where releases are wrong, their names can be too.
    if (shortcut?.use != _Use.hold || !_holds.trustsReleases) {
      _signals.deactivated();
    }
  }

  void _lockChanged(bool locked) {
    _signals.lockChanged(locked: locked);
    _holds.lockChanged(locked: locked);
    _presses.lockChanged(locked: locked);
  }

  _Shortcut? _find(String name) =>
      _wanted.where((shortcut) => shortcut.name == name).firstOrNull;

  void _on<T>(Stream<T> stream, void Function(T) handle) {
    // An error here means that we could miss a release, so stop.
    _subscriptions.add(
      stream.listen(handle, onError: (_) => unawaited(close())),
    );
  }

  bool _isOurs(DBusSignal signal) => signal.values.first == _sessionPath;

  /// Calls a portal method and waits for its answer, which can take as long as the person
  /// takes to decide.
  Future<(int, Map<String, DBusValue>)> _ask(
    String method,
    List<DBusValue> values,
    Map<String, DBusValue> options,
  ) async {
    final token = 'null9_${_count++}';
    final sender = _client.uniqueName.substring(1).replaceAll('.', '_');
    final path = '/org/freedesktop/portal/desktop/request/$sender/$token';
    final answer = _waiting[path] = Completer();
    await _call(_shortcuts, method, [
      ...values,
      DBusDict.stringVariant({'handle_token': DBusString(token), ...options}),
    ]);
    return Future.any([answer.future, _closed.future]);
  }

  Future<DBusMethodSuccessResponse> _call(
    String interface,
    String method,
    List<DBusValue> values,
  ) => Future.any([
    _client.callMethod(
      destination: _portal,
      path: _portalPath,
      interface: interface,
      name: method,
      values: values,
    ),
    _closed.future,
  ]);

  Future<bool> configure() async {
    final session = _sessionPath;
    if (session == null) return false;
    try {
      await _call(_shortcuts, 'ConfigureShortcuts', [
        session,
        const DBusString(''),
        DBusDict.stringVariant(const {}),
      ]);
      return true;
    } on Object {
      return false;
    }
  }

  Future<void> close() async {
    if (_closed.isCompleted) return;
    _closed.completeError(_Closed());
    _signals.release();
    _holds.loseAll();
    _presses.stop();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel().catchError((_) {}));
    }
    // Leaving the bus also ends the session and takes away an open prompt.
    await _client.close();
  }
}
