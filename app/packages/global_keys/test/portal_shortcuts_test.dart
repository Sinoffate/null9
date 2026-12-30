@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:global_keys/global_keys.dart';
import 'package:global_keys/src/hotkey_presses.dart';
import 'package:test/test.dart';

const service = 'org.freedesktop.portal.GlobalShortcuts';

/// Stands in for the desktop's shortcut service, on a message bus of its own.
class FakePortal extends DBusObject {
  FakePortal() : super(DBusObjectPath('/org/freedesktop/portal/desktop'));

  var hasShortcuts = true;
  int? answer = 0;
  var trigger = 'Press F9';
  String? registered;
  var configured = 0;
  var bound = <String, String>{};
  var descriptions = <String>[];
  var binds = 0;

  /// Shortcuts that the desktop has no key for.
  final withoutKey = <String>{};

  /// The answer to the next request only.
  int? nextAnswer;

  /// How long the desktop, or the person, takes to answer a request.
  var answerAfter = Duration.zero;
  late String session;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface == 'org.freedesktop.host.portal.Registry') {
      registered = call.values.first.asString();
      return DBusMethodSuccessResponse();
    }
    if (call.interface != service || !hasShortcuts) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    switch (call.name) {
      case 'CreateSession':
        session =
            '/org/freedesktop/portal/desktop/session/${_sender(call)}/null9';
        return _reply(call, 0, {'session_handle': DBusString(session)});
      case 'BindShortcuts':
        final list = call.values[1].asArray().map((s) => s.asStruct());
        bound = {
          for (final s in list)
            s.first.asString(): s.last
                .asStringVariantDict()['preferred_trigger']!
                .asString(),
        };
        descriptions = [
          for (final s in list)
            s.last.asStringVariantDict()['description']!.asString(),
        ];
        binds++;
        final code = nextAnswer ?? answer;
        nextAnswer = null;
        await Future<void>.delayed(answerAfter);
        return _reply(call, code, {
          'shortcuts': DBusArray(DBusSignature('(sa{sv})'), [
            for (final name in bound.keys)
              DBusStruct([
                DBusString(name),
                DBusDict.stringVariant({
                  'trigger_description': DBusString(
                    withoutKey.contains(name) ? '' : trigger,
                  ),
                }),
              ]),
          ]),
        });
      case 'ConfigureShortcuts':
        configured++;
        return DBusMethodSuccessResponse();
    }
    return DBusMethodErrorResponse.unknownMethod();
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async =>
      interface == service && hasShortcuts
      ? DBusGetPropertyResponse(const DBusUint32(2))
      : DBusMethodErrorResponse.unknownInterface();

  String _sender(DBusMethodCall call) =>
      call.sender!.substring(1).replaceAll('.', '_');

  /// Answers before the call returns, which the service is allowed to do. A null [code]
  /// means that the prompt is still open.
  Future<DBusMethodResponse> _reply(
    DBusMethodCall call,
    int? code,
    Map<String, DBusValue> results,
  ) async {
    final token = call.values.last
        .asStringVariantDict()['handle_token']!
        .asString();
    final path = DBusObjectPath(
      '/org/freedesktop/portal/desktop/request/${_sender(call)}/$token',
    );
    if (code != null) {
      await client!.emitSignal(
        path: path,
        interface: 'org.freedesktop.portal.Request',
        name: 'Response',
        values: [DBusUint32(code), DBusDict.stringVariant(results)],
      );
    }
    return DBusMethodSuccessResponse([path]);
  }

  Future<void> press(String name, {bool down = true, String? inSession}) =>
      emitSignal(service, down ? 'Activated' : 'Deactivated', [
        DBusObjectPath(inSession ?? session),
        DBusString(name),
        const DBusUint64(0),
        DBusDict.stringVariant(const {}),
      ]);
}

/// A lock screen that is already showing.
class FakeLock extends DBusObject {
  FakeLock() : super(DBusObjectPath('/org/gnome/ScreenSaver'));

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async =>
      call.name == 'GetActive'
      ? DBusMethodSuccessResponse([const DBusBoolean(true)])
      : DBusMethodErrorResponse.unknownMethod();
}

void main() {
  late Directory folder;
  late DBusServer server;
  late DBusAddress address;
  late DBusClient desktop;
  late FakePortal portal;
  late PortalShortcuts shortcuts;
  late HoldWatcher watcher;
  late List<bool> changes;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('null9-bus');
    server = DBusServer();
    address = await server.listenAddress(
      DBusAddress.unix(path: '${folder.path}/bus'),
    );
    desktop = DBusClient(address);
    portal = FakePortal();
    await desktop.registerObject(portal);
    await desktop.requestName('org.freedesktop.portal.Desktop');
    await desktop.requestName('org.gnome.ScreenSaver');
    shortcuts = PortalShortcuts(
      appId: 'test.app',
      nameOf: (action) => 'Name of $action',
      connect: () => DBusClient(address),
    );
    watcher = shortcuts.talk;
    changes = [];
    watcher.changes.listen(changes.add);
  });

  tearDown(() async {
    await watcher.stop();
    await desktop.close();
    await server.close();
    await folder.delete(recursive: true);
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 50));

  Future<void> lock({required bool locked}) => desktop.emitSignal(
    path: DBusObjectPath('/org/gnome/ScreenSaver'),
    interface: 'org.gnome.ScreenSaver',
    name: 'ActiveChanged',
    values: [DBusBoolean(locked)],
  );

  test('registers the key with and without Shift, Ctrl and Alt', () async {
    final result = await watcher.start(HoldKey.f9);
    expect((result as Watching).chosenByDesktop, 'F9');
    expect(portal.registered, 'test.app');
    expect(portal.bound, {
      'talk-f9': 'F9',
      'talk-f9-shift': 'SHIFT+F9',
      'talk-f9-ctrl': 'CTRL+F9',
      'talk-f9-alt': 'ALT+F9',
      'talk-f9-ctrl-shift': 'CTRL+SHIFT+F9',
    });
  });

  test('a release under another combination closes too', () async {
    await watcher.start(HoldKey.f9);
    await portal.press('talk-f9-shift');
    await settle();
    expect(watcher.isHeld, isTrue);
    await portal.press('talk-f9', down: false);
    await settle();
    expect(changes, [true, false]);
  });

  test("ignores another app's shortcuts", () async {
    await watcher.start(HoldKey.f9);
    await portal.press(
      'talk-f9',
      inSession: '/org/freedesktop/portal/desktop/session/x/y',
    );
    await settle();
    expect(changes, isEmpty);
  });

  test('ignores signals that do not come from the desktop', () async {
    await watcher.start(HoldKey.f9);
    final stranger = DBusClient(address);
    await stranger.emitSignal(
      path: portal.path,
      interface: service,
      name: 'Activated',
      values: [
        DBusObjectPath(portal.session),
        const DBusString('talk-f9'),
        const DBusUint64(0),
        DBusDict.stringVariant(const {}),
      ],
    );
    await settle();
    await stranger.close();
    expect(changes, isEmpty);
  });

  test('locking the screen closes', () async {
    await watcher.start(HoldKey.f9);
    await portal.press('talk-f9');
    await settle();
    await lock(locked: true);
    await settle();
    expect(changes, [true, false]);
  });

  test('closes and says so when the service goes away', () async {
    await watcher.start(HoldKey.f9);
    final lost = expectLater(watcher.lost, emits(null));
    await portal.press('talk-f9');
    await settle();
    await desktop.releaseName('org.freedesktop.portal.Desktop');
    await lost;
    expect(changes, [true, false]);
  });

  test('closes and says so when the desktop ends the session', () async {
    await watcher.start(HoldKey.f9);
    final lost = expectLater(watcher.lost, emits(null));
    await portal.press('talk-f9');
    await settle();
    await desktop.emitSignal(
      path: DBusObjectPath(portal.session),
      interface: 'org.freedesktop.portal.Session',
      name: 'Closed',
    );
    await lost;
    expect(changes, [true, false]);
  });

  test('stopping closes, and later signals do nothing', () async {
    await watcher.start(HoldKey.f9);
    var lost = 0;
    watcher.lost.listen((_) => lost++);
    await portal.press('talk-f9');
    await settle();
    await watcher.stop();
    await portal.press('talk-f9');
    await settle();
    expect(changes, [true, false]);
    expect(lost, 0);
  });

  test('stopping while the prompt is open ends the wait', () async {
    portal.answer = null;
    final result = watcher.start(HoldKey.f9);
    await settle();
    await watcher.stop();
    expect((await result as CannotWatch).reason, CannotWatchReason.stopped);
  });

  test('stopping right after starting ends the start', () async {
    final result = watcher.start(HoldKey.f9);
    await watcher.stop();
    expect((await result as CannotWatch).reason, CannotWatchReason.stopped);
    expect(portal.bound, isEmpty);
  });

  test('ignores the key when the screen is locked from the start', () async {
    await desktop.registerObject(FakeLock());
    await watcher.start(HoldKey.f9);
    await portal.press('talk-f9');
    await settle();
    expect(changes, isEmpty);
    await lock(locked: false);
    await settle();
    await portal.press('talk-f9');
    await settle();
    expect(changes, [true]);
  });

  test('says when the person refuses', () async {
    portal.answer = 1;
    expect(await watcher.start(HoldKey.f9), isA<Refused>());
  });

  test(
    'says when the desktop has no key for it, and hears one chosen later',
    () async {
      portal.trigger = '';
      expect(await watcher.start(HoldKey.f9), isA<NoKeyChosen>());
      expect(await shortcuts.openDesktopSettings(), isTrue);
      expect(portal.configured, 1);
      await portal.press('talk-f9');
      await settle();
      expect(changes, [true]);
    },
  );

  test('says when the desktop has no shortcut service', () async {
    portal.hasShortcuts = false;
    final result = await watcher.start(HoldKey.f9);
    expect((result as CannotWatch).reason, CannotWatchReason.noShortcutService);
  });

  test('says when no portal runs at all', () async {
    await desktop.releaseName('org.freedesktop.portal.Desktop');
    final result = await watcher.start(HoldKey.f9);
    expect((result as CannotWatch).reason, CannotWatchReason.noShortcutService);
  });

  test('says when the service can not use the button or key', () async {
    for (final trigger in <HoldTrigger>[HoldButton.back, HoldKey.controlLeft]) {
      final result = await watcher.start(trigger);
      expect(
        (result as CannotWatch).reason,
        CannotWatchReason.triggerNotSupported,
      );
    }
  });

  group('hotkeys', () {
    late HotkeyWatcher hotkeys;
    late List<String> presses;

    const mute = Hotkey(HoldKey.m, ctrl: true, shift: true);
    const leave = Hotkey(HoldKey.f10, alt: true);
    const muteName = 'do-mute-ctrl+shift+m';

    setUp(() {
      hotkeys = shortcuts.hotkeys;
      addTearDown(hotkeys.stop);
      presses = [];
      hotkeys.presses.listen(presses.add);
    });

    /// Longer than a key that was down at the start is ignored.
    Future<void> pass() => Future<void>.delayed(HotkeyPresses.startGap);

    test('asks for them and names the pressed one once', () async {
      final results = await hotkeys.start({'mute': mute, 'leave': leave});
      expect(portal.bound, {
        muteName: 'CTRL+SHIFT+m',
        'do-leave-alt+f10': 'ALT+F10',
      });
      expect(portal.descriptions, ['Name of mute', 'Name of leave']);
      expect((results['mute']! as Watching).chosenByDesktop, 'F9');
      await pass();
      // GNOME repeats it while the key is held.
      await portal.press(muteName);
      await portal.press(muteName);
      await settle();
      expect(presses, ['mute']);
      await portal.press(muteName, down: false);
      await portal.press(muteName);
      await settle();
      expect(presses, ['mute', 'mute']);
      expect(changes, isEmpty, reason: 'only the talk key opens');
    });

    test('a key held since the start does nothing', () async {
      await hotkeys.start({'mute': mute});
      await portal.press(muteName);
      await settle();
      await portal.press(muteName);
      await settle();
      expect(presses, isEmpty);
      await pass();
      await portal.press(muteName);
      await settle();
      expect(presses, isEmpty, reason: 'it is still the same press');
      await portal.press(muteName, down: false);
      await portal.press(muteName);
      await settle();
      expect(presses, ['mute']);
    });

    test('counts the time since the start from the answer', () async {
      portal.answerAfter = HotkeyPresses.startGap * 1.2;
      final started = hotkeys.start({'mute': mute});
      await Future<void>.delayed(HotkeyPresses.startGap * 1.1);
      await portal.press(muteName);
      await started;
      await portal.press(muteName);
      await settle();
      expect(presses, isEmpty);
    });

    test('a hotkey from before never opens the microphone', () async {
      await watcher.start(HoldKey.f9);
      await portal.press('do-leave-alt+f10');
      await settle();
      expect(changes, isEmpty);
    });

    test('keeps the talk key and the hotkeys in one request', () async {
      shortcuts.choose(
        talkKey: HoldKey.f9,
        held: const {},
        hotkeys: {'mute': mute},
      );
      await Future.wait([
        watcher.start(HoldKey.f9),
        hotkeys.start({'mute': mute}),
      ]);
      expect(portal.binds, 1);
      expect(portal.bound.keys, containsAll(['talk-f9', muteName]));
      await pass();
      await portal.press('talk-f9');
      await portal.press(muteName);
      await portal.press(muteName, down: false);
      await settle();
      expect(presses, ['mute']);
      expect(changes, [true], reason: 'still talking');
    });

    test('names what is chosen, also when only one of them starts', () async {
      shortcuts.choose(
        talkKey: HoldKey.f9,
        held: const {},
        hotkeys: {'mute': mute},
      );
      await hotkeys.start({'mute': mute});
      expect(portal.bound.keys, containsAll(['talk-f9', muteName]));
      await portal.press('talk-f9');
      await settle();
      expect(changes, isEmpty, reason: 'nobody watches the talk key');
      await watcher.start(HoldKey.f9);
      expect(portal.binds, 1);
      await portal.press('talk-f9');
      await settle();
      expect(changes, [true]);
    });

    test('stopping one leaves the other working', () async {
      shortcuts.choose(
        talkKey: HoldKey.f9,
        held: const {},
        hotkeys: {'mute': mute},
      );
      await watcher.start(HoldKey.f9);
      await hotkeys.start({'mute': mute});
      await pass();
      await watcher.stop();
      await portal.press(muteName);
      await settle();
      expect(presses, ['mute']);
      await watcher.start(HoldKey.f9);
      await hotkeys.stop();
      await portal.press(muteName, down: false);
      await portal.press(muteName);
      await portal.press('talk-f9');
      await settle();
      expect(presses, ['mute']);
      expect(changes, [true]);
    });

    test('refusing a new hotkey keeps the talk key working', () async {
      await watcher.start(HoldKey.f9);
      portal.nextAnswer = 1;
      final results = await hotkeys.start({'mute': mute});
      expect(results['mute'], isA<Refused>());
      await settle();
      expect(portal.bound.keys, isNot(contains(muteName)));
      await portal.press('talk-f9');
      await settle();
      expect(changes, [true]);
    });

    test('answers for each hotkey', () async {
      portal.withoutKey.add('do-leave-alt+f10');
      final results = await hotkeys.start({
        'mute': mute,
        'leave': leave,
        'share': const Hotkey(HoldButton.back),
      });
      expect(results['mute'], isA<Watching>());
      expect(results['leave'], isA<NoKeyChosen>());
      expect(
        (results['share']! as CannotWatch).reason,
        CannotWatchReason.triggerNotSupported,
      );
    });

    test("shows GNOME's names for keys as people write them", () async {
      for (final (told, shown) in [
        ('Press <Shift><Control>m', 'Shift + Ctrl + M'),
        ('Press <Alt>F10', 'Alt + F10'),
        ('Press Page_Up', 'Page Up'),
        ('Ctrl+Shift+M', 'Ctrl+Shift+M'),
      ]) {
        portal.trigger = told;
        final results = await hotkeys.start({'mute': mute});
        expect((results['mute']! as Watching).chosenByDesktop, shown);
        await hotkeys.stop();
      }
    });

    test('without any it asks for nothing', () async {
      expect(await hotkeys.start({}), isEmpty);
      expect(portal.binds, 0);
    });

    test('typing on the lock screen sets off nothing', () async {
      await hotkeys.start({'mute': mute});
      await pass();
      await lock(locked: true);
      await portal.press(muteName);
      await settle();
      await lock(locked: false);
      await settle();
      await portal.press(muteName);
      await settle();
      expect(presses, isEmpty, reason: 'it may be down since before');
      await pass();
      await portal.press(muteName, down: false);
      await portal.press(muteName);
      await settle();
      expect(presses, ['mute']);
    });

    test('both hear that the desktop ended the session', () async {
      shortcuts.choose(
        talkKey: HoldKey.f9,
        held: const {},
        hotkeys: {'mute': mute},
      );
      await watcher.start(HoldKey.f9);
      await hotkeys.start({'mute': mute});
      final lost = Future.wait([watcher.lost.first, hotkeys.lost.first]);
      await desktop.releaseName('org.freedesktop.portal.Desktop');
      await lost.timeout(const Duration(seconds: 5));
    });
  });

  group('other keys to hold', () {
    const mute = Hotkey(HoldKey.m, ctrl: true);
    late HeldKeysWatcher held;
    late List<(String, HeldSign)> signs;

    void watch({bool trustsReleases = true, Duration? silenceLimit}) {
      shortcuts = PortalShortcuts(
        appId: 'test.app',
        nameOf: (action) => 'Name of $action',
        connect: () => DBusClient(address),
        trustsReleases: trustsReleases,
        silenceLimit: silenceLimit,
      );
      watcher = shortcuts.talk;
      watcher.changes.listen(changes.add);
      held = shortcuts.held;
      signs = [];
      held.changes.listen(signs.add);
      final PortalShortcuts(:hotkeys) = shortcuts;
      addTearDown(() async {
        await held.stop();
        await hotkeys.stop();
      });
    }

    test('have names of their own, with and without Shift', () async {
      watch();
      final results = await held.start({
        'one': HoldKey.f9,
        'two': HoldButton.back,
      });
      expect(results['one'], isA<Watching>());
      expect(
        (results['two']! as CannotWatch).reason,
        CannotWatchReason.triggerNotSupported,
      );
      expect(portal.bound, {
        'hold-one-f9': 'F9',
        'hold-one-f9-shift': 'SHIFT+F9',
        'hold-one-f9-ctrl': 'CTRL+F9',
        'hold-one-f9-alt': 'ALT+F9',
        'hold-one-f9-ctrl-shift': 'CTRL+SHIFT+F9',
      });
      expect(portal.descriptions.first, 'Name of one');
      expect(portal.descriptions[1], 'Name of one while Shift is held');
    });

    test('are told apart, also from the talk key and hotkeys', () async {
      watch();
      const keys = {'one': HoldKey.f9, 'two': HoldKey.f10};
      shortcuts.choose(
        talkKey: HoldKey.f8,
        held: keys,
        hotkeys: {'mute': mute},
      );
      await Future.wait([
        watcher.start(HoldKey.f8),
        held.start(keys),
        shortcuts.hotkeys.start({'mute': mute}),
      ]);
      expect(portal.binds, 1);
      await portal.press('talk-f8');
      await portal.press('hold-one-f9');
      await portal.press('hold-one-f9');
      await portal.press('hold-two-f10-shift');
      await portal.press('hold-two-f10', down: false);
      await settle();
      expect(signs, [
        ('one', HeldSign.down),
        ('two', HeldSign.down),
        ('two', HeldSign.up),
      ]);
      expect(changes, [true], reason: 'still talking');
      await portal.press('talk-f8', down: false);
      await settle();
      expect(changes, [true, false]);
      expect(signs, hasLength(3), reason: 'the first is still held');
    });

    test('a release that can be wrong is no release', () async {
      watch(trustsReleases: false);
      await held.start({'one': HoldKey.f9});
      await portal.press('hold-one-f9');
      await portal.press('hold-one-f9', down: false);
      await settle();
      expect(signs, [('one', HeldSign.down), ('one', HeldSign.unsure)]);
    });

    test('a long silence and a locked screen leave it unsure', () async {
      watch(silenceLimit: const Duration(milliseconds: 100));
      await held.start({'one': HoldKey.f9});
      await portal.press('hold-one-f9');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(signs, [('one', HeldSign.down), ('one', HeldSign.unsure)]);
      await portal.press('hold-one-f9', down: false);
      await settle();
      expect(signs.last, ('one', HeldSign.up));

      await portal.press('hold-one-f9');
      await settle();
      await lock(locked: true);
      await portal.press('hold-one-f9');
      await settle();
      expect(signs.last, ('one', HeldSign.unsure));
    });

    test('stopping leaves it unsure, and so does a lost desktop', () async {
      watch();
      final lost = <void>[];
      held.lost.listen(lost.add);
      await held.start({'one': HoldKey.f9});
      await portal.press('hold-one-f9');
      await settle();
      await held.stop();
      expect(signs, [('one', HeldSign.down), ('one', HeldSign.unsure)]);
      await held.start({'one': HoldKey.f9});
      await portal.press('hold-one-f9');
      await settle();
      await desktop.releaseName('org.freedesktop.portal.Desktop');
      await settle();
      expect(signs.last, ('one', HeldSign.unsure));
      expect(lost, hasLength(1));
      await desktop.requestName('org.freedesktop.portal.Desktop');
    });

    test('refusing them leaves the talk key working', () async {
      watch();
      await watcher.start(HoldKey.f8);
      portal.nextAnswer = 1;
      final results = await held.start({'one': HoldKey.f9});
      expect(results['one'], isA<Refused>());
      await settle();
      expect(portal.bound.keys, everyElement(startsWith('talk-')));
      await portal.press('talk-f8');
      await settle();
      expect(changes, [true]);
    });
  });
}
