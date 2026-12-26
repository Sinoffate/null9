import 'dart:async';

import 'package:dbus/dbus.dart';

import 'hold_trigger.dart';
import 'hold_watcher.dart';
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
class PortalWatcher implements HoldWatcher {
  PortalWatcher({
    required this.appId,
    this.silenceLimit,
    DBusClient Function()? connect,
  }) : _connect = connect ?? DBusClient.session;

  /// The name of the app's installed `.desktop` file, without its ending.
  final String appId;
  final Duration? silenceLimit;
  final DBusClient Function() _connect;

  final _state = HeldState();
  final _lost = StreamController<void>.broadcast();
  _Connection? _connection;

  @override
  Stream<bool> get changes => _state.changes;

  @override
  bool get isHeld => _state.isHeld;

  @override
  Stream<void> get lost => _lost.stream;

  @override
  Future<StartResult> start(HoldTrigger trigger) async {
    await stop();
    if (trigger is! HoldKey || trigger.shortcutName == null) {
      return const CannotWatch(CannotWatchReason.triggerNotSupported);
    }
    final connection = _connection = _Connection(
      _connect(),
      ShortcutSignals(_state, silenceLimit: silenceLimit),
    );
    StartResult result;
    try {
      result = await connection.bind(appId, trigger);
    } on _Closed {
      result = const CannotWatch(CannotWatchReason.stopped);
    } on DBusUnknownInterfaceException {
      result = const CannotWatch(CannotWatchReason.noShortcutService);
    } on DBusServiceUnknownException {
      result = const CannotWatch(CannotWatchReason.noShortcutService);
    } on Object {
      result = const CannotWatch(CannotWatchReason.systemError);
    }
    // NoKeyChosen stays connected, because the desktop reports a key chosen later.
    if (result is Watching || result is NoKeyChosen) {
      unawaited(
        connection.closed.then((_) {
          // stop() and start() let go of the connection before they close it.
          if (!identical(_connection, connection)) return;
          _connection = null;
          _lost.add(null);
        }),
      );
    } else {
      if (identical(_connection, connection)) _connection = null;
      await connection.close();
    }
    return result;
  }

  /// Opens the desktop's own settings for these shortcuts. False if it can't, and then the
  /// person has to open the desktop's keyboard settings.
  Future<bool> openDesktopSettings() async =>
      await _connection?.configure() ?? false;

  @override
  Future<void> stop() async {
    final connection = _connection;
    _connection = null;
    await connection?.close();
    _state.set(false);
  }
}

class _Closed implements Exception {}

/// One connection to the desktop, for one chosen key.
class _Connection {
  _Connection(this._client, this._signals);

  final DBusClient _client;
  final ShortcutSignals _signals;
  final _subscriptions = <StreamSubscription<void>>[];
  final _waiting = <String, Completer<(int, Map<String, DBusValue>)>>{};
  final _closed = Completer<Never>();
  DBusObjectPath? _sessionPath;
  var _count = 0;

  Future<void> get closed => _closed.future.then((_) {}, onError: (_) {});

  Future<StartResult> bind(String appId, HoldKey key) async {
    // Nobody may be waiting when it closes.
    _closed.future.ignore();
    await _client.ping();
    await _register(appId);
    final version = await _version();
    if (version < 1) {
      return const CannotWatch(CannotWatchReason.noShortcutService);
    }
    await _listen();

    final (created, session) = await _ask('CreateSession', const [], {
      'session_handle_token': const DBusString('null9'),
    });
    if (created != 0) return const CannotWatch(CannotWatchReason.systemError);
    _sessionPath = DBusObjectPath(session['session_handle']!.asString());

    final (bound, answer) = await _ask('BindShortcuts', [
      _sessionPath!,
      DBusArray(DBusSignature('(sa{sv})'), _combinations(key)),
      // The window the prompt belongs to. Flutter can't name its window here.
      const DBusString(''),
    ], const {});
    if (bound == 1) return const Refused();
    if (bound != 0) return const CannotWatch(CannotWatchReason.systemError);
    return _describe(answer['shortcuts'], key);
  }

  /// Without the combinations, the talk key does nothing while Shift or Ctrl is held, as it
  /// is when running or crouching in many games.
  static const _held = {
    '': '',
    'shift': 'SHIFT+',
    'ctrl': 'CTRL+',
    'alt': 'ALT+',
    'ctrl-shift': 'CTRL+SHIFT+',
  };

  static const _heldNames = {
    '': 'Push to talk',
    'shift': 'Push to talk while Shift is held',
    'ctrl': 'Push to talk while Ctrl is held',
    'alt': 'Push to talk while Alt is held',
    'ctrl-shift': 'Push to talk while Ctrl and Shift are held',
  };

  /// Desktops remember a shortcut by its name and ignore a new key for it, so each key gets
  /// names of its own.
  static String _name(HoldKey key, String held) =>
      held.isEmpty ? 'talk-${key.id}' : 'talk-${key.id}-$held';

  static Iterable<DBusValue> _combinations(HoldKey key) => [
    for (final MapEntry(key: held, value: prefix) in _held.entries)
      DBusStruct([
        DBusString(_name(key, held)),
        DBusDict.stringVariant({
          'description': DBusString(_heldNames[held]!),
          'preferred_trigger': DBusString('$prefix${key.shortcutName}'),
        }),
      ]),
  ];

  static StartResult _describe(DBusValue? shortcuts, HoldKey key) {
    for (final shortcut in shortcuts?.asArray() ?? const <DBusValue>[]) {
      final [name, details] = shortcut.asStruct();
      if (name.asString() != _name(key, '')) continue;
      final chosen =
          details.asStringVariantDict()['trigger_description']?.asString() ??
          '';
      return chosen.isEmpty
          ? const NoKeyChosen()
          : Watching(chosenByDesktop: chosen);
    }
    return const NoKeyChosen();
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
    void on(String interface, String name, void Function(DBusSignal) handle) =>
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
    on(_shortcuts, 'Activated', (signal) {
      if (_isOurs(signal)) _signals.activated();
    });
    on(_shortcuts, 'Deactivated', (signal) {
      if (_isOurs(signal)) _signals.deactivated();
    });
    on(_session, 'Closed', (signal) {
      if (signal.path == _sessionPath) unawaited(close());
    });
    _on(_client.nameOwnerChanged, (event) {
      if (event.name == _portal && event.newOwner == null) unawaited(close());
    });
    for (final (name, path) in const [
      ('org.gnome.ScreenSaver', '/org/gnome/ScreenSaver'),
      ('org.freedesktop.ScreenSaver', '/ScreenSaver'),
      ('org.freedesktop.ScreenSaver', '/org/freedesktop/ScreenSaver'),
    ]) {
      _on(
        DBusSignalStream(
          _client,
          sender: name,
          path: DBusObjectPath(path),
          interface: name,
          name: 'ActiveChanged',
          signature: DBusSignature('b'),
        ),
        (signal) =>
            _signals.lockChanged(locked: signal.values.single.asBoolean()),
      );
    }
    // The bus answers in order, so every subscription above is in place after this.
    await _client.ping();
  }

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
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel().catchError((_) {}));
    }
    // Leaving the bus also ends the session and takes away an open prompt.
    await _client.close();
  }
}
