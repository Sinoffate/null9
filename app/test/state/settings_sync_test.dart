import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/short_commands/short_commands.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/state/settings_sync.dart';
import 'package:null9/state/shared_settings.dart';
import 'package:null9/theme/look.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';

const _server = '0190f3c2-7b1e-7a10-8c55-3f2d9a7b6c01';
const _other = '0190f3c2-7b1e-7a10-8c55-3f2d9a7b6c02';

/// One device that is signed in.
class _Device {
  _Device(
    this.time,
    this.api, {
    FakeSettingsStore? store,
    String address = 'voice.example.org',
    void Function(Settings settings)? before,
  }) : store = store ?? FakeSettingsStore() {
    settings = Settings(this.store)..load();
    time.flushMicrotasks();
    before?.call(settings);
    app = AppModel(
      store: FakeSessionStore()
        ..saved = SavedSession(
          ServerAddress.parse(address),
          'token',
          FakeNull9Api.ann,
        ),
      voice: voiceFor(FakeCallService()),
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
      settings: settings,
    )..start();
    time.flushMicrotasks();
    connect();
  }

  final FakeAsync time;
  final FakeNull9Api api;
  final FakeSettingsStore store;
  final live = FakeLive();
  late final Settings settings;
  late final AppModel app;

  void connect() {
    live.ready({'s1': 100});
    time.flushMicrotasks();
  }

  /// Long enough for changes to go out.
  void wait() => time.elapse(SettingsSync.pause);

  void hear() {
    live.push({'type': 'settings_changed'});
    time.flushMicrotasks();
  }

  void close() {
    app.dispose();
    time.flushMicrotasks();
  }
}

void main() {
  final ember = Look.readyMade[2];
  final mine = ember.copyWith(name: 'Mine', corners: Corners.square);

  late FakeNull9Api api;
  setUp(() => api = FakeNull9Api());

  /// The same account from another device.
  FakeNull9Api sharing() => _SameServer(api);

  void run(void Function(FakeAsync time) body) => fakeAsync((time) {
    body(time);
    time.flushMicrotasks();
  });

  test(
    'a change reaches the other device',
    () => run((time) {
      final desk = _Device(time, api);
      final phone = _Device(time, sharing());
      expect(api.sharedChanges, isEmpty, reason: 'nothing was chosen yet');

      desk.settings
        ..look = ember
        ..saveTheme(mine)
        ..interface = 'dive'
        ..showsRoleColours = false;
      time.elapse(const Duration(seconds: 1));
      desk.settings.showsChannelLooks = false;
      expect(api.sharedChanges, isEmpty);
      desk.wait();
      expect(api.sharedChanges, hasLength(1));
      phone.hear();
      expect(phone.settings.look, ember);
      expect(phone.settings.themes, [mine]);
      expect(phone.settings.interface, 'dive');
      expect(phone.settings.showsRoleColours, isFalse);
      expect(phone.settings.showsChannelLooks, isFalse);

      // And back to normal again.
      phone.settings
        ..look = Look.standard
        ..deleteTheme(mine)
        ..interface = null;
      phone.wait();
      desk.hear();
      expect(desk.settings.look, Look.standard);
      expect(desk.settings.themes, isEmpty);
      expect(desk.settings.interface, isNull);
      expect(desk.settings.showsRoleColours, isFalse);

      // Neither sends back what it got.
      final sent = api.sharedChanges.length;
      desk.wait();
      phone.wait();
      expect(api.sharedChanges, hasLength(sent));
      desk.close();
      phone.close();
    }),
  );

  test(
    'what stays on a device is neither sent nor taken',
    () => run((time) {
      final desk = _Device(time, api);
      desk.settings
        ..sharesTyping = false
        ..sharesIdle = true
        ..setChoice('voice', '{}')
        ..setChoice('hotkeys', '{}')
        ..setChoice('volume.ben', 0.5)
        ..setChoice('whispers.ann', '[]')
        ..setChoice('games.shared', true);
      desk.wait();
      expect(api.sharedChanges, isEmpty);

      api.shared = {
        'typing.shared': true,
        'games.details': true,
        'photos.clean': false,
        'share.sound': true,
        'settings.shared': false,
        'recording.folder': '/tmp',
        'hotkeys': '{"mute": 1}',
        'look.interface': 5,
        'look.role_colors': 'no',
        'pictures.motion': 'x' * 101,
        'share.aim': 'detail',
      };
      desk.hear();
      expect(desk.settings.sharesTyping, isFalse);
      for (final name in api.shared.keys.where(
        (name) => !{'typing.shared', 'hotkeys', 'share.aim'}.contains(name),
      )) {
        expect(desk.settings.choice<Object>(name), isNull, reason: name);
      }
      expect(desk.settings.choice<String>('hotkeys'), '{}');
      expect(desk.settings.choice<String>('share.aim'), 'detail');
      desk.wait();
      expect(api.sharedChanges, isEmpty);
      desk.close();
    }),
  );

  test(
    'changes made offline go out later, also after a restart',
    () => run((time) {
      api.shared = {'look.interface': 'dive', 'look.role_colors': false};
      final desk = _Device(time, api);
      api.sharedFailure = ApiException.offline;
      desk.live.drop();
      desk.settings.interface = 'radio';
      desk.wait();
      desk.close();

      // Another device changes something meanwhile.
      api.sharedFailure = null;
      api.shared['look.role_colors'] = null;
      api.shared['look.channel_looks'] = false;
      final again = _Device(time, sharing(), store: desk.store);
      expect(again.settings.interface, 'radio');
      expect(again.settings.showsRoleColours, isTrue);
      expect(again.settings.showsChannelLooks, isFalse);
      expect(api.sharedChanges, [
        {'look.interface': 'radio'},
      ]);
      again.close();
    }),
  );

  test(
    'a new device takes over what the account has',
    () => run((time) {
      final own = mine.copyWith(accent: Look.standard.accent);
      final gone = mine.copyWith(name: 'Deleted elsewhere');
      final first = _Device(time, api);
      first.settings
        ..saveTheme(mine)
        ..saveTheme(gone)
        ..look = ember;
      first.wait();
      first.settings.deleteTheme(gone);
      first.wait();

      final second = _Device(
        time,
        sharing(),
        before: (settings) => settings
          ..look = mine.copyWith(name: 'Never saved')
          ..saveTheme(own)
          ..saveTheme(gone)
          ..showsRoleColours = false,
      );
      expect(second.settings.look, ember);
      // Nothing that someone made is lost.
      expect(second.settings.themes.map((theme) => theme.name).toSet(), {
        'Mine',
        'Mine (2)',
        'Deleted elsewhere',
        'Never saved',
      });
      expect(second.settings.themes, contains(mine));
      second.wait();
      first.hear();
      expect(first.settings.themes.toSet(), second.settings.themes.toSet());
      expect(first.settings.showsRoleColours, isFalse);
      first.close();
      second.close();
    }),
  );

  test(
    'each account has its own',
    () => run((time) {
      final desk = _Device(time, api);
      desk.settings
        ..look = ember
        ..saveTheme(mine);
      desk.wait();
      desk.close();

      // Nothing is there yet, so it starts with what the person sees now.
      final fresh = FakeNull9Api();
      final there = _Device(
        time,
        fresh,
        store: desk.store,
        address: 'other.example.org',
      );
      there.wait();
      expect(there.settings.look, ember);
      expect(fresh.shared, api.shared);
      there.close();

      // Someone else's account that has settings: those of the first stay out of it.
      final busy = FakeNull9Api()..shared = {'look.interface': 'dive'};
      final third = _Device(
        time,
        busy,
        store: desk.store,
        address: 'third.example.org',
      );
      third.wait();
      expect(third.settings.interface, 'dive');
      expect(third.settings.look, Look.standard);
      expect(third.settings.themes, isEmpty);
      expect(busy.sharedChanges, isEmpty);
      third.close();

      final back = _Device(time, sharing(), store: desk.store);
      expect(back.settings.look, ember);
      expect(back.settings.themes, [mine]);
      expect(back.settings.interface, isNull);
      back.close();
      expect(desk.store.saved, isNot(contains('example.org')));
    }),
  );

  test(
    'a device can stay out of it',
    () => run((time) {
      api.shared = {'look.interface': 'dive'};
      final desk = _Device(
        time,
        api,
        before: (settings) => settings.sharesSettings = false,
      );
      expect(desk.settings.interface, isNull);
      desk.settings.interface = 'radio';
      desk.wait();
      expect(api.sharedChanges, isEmpty);

      // What the others have counts once it joins them.
      desk.settings.sharesSettings = true;
      time.flushMicrotasks();
      expect(desk.settings.interface, 'dive');
      desk.settings.sharesSettings = false;
      desk.settings.interface = 'radio';
      desk.wait();
      expect(api.shared['look.interface'], 'dive');
      desk.close();
    }),
  );

  test(
    'a server hears only of closed groups of its own',
    () => run((time) {
      api.serverList = [
        ServerDetails(
          maxFileBytes: 1,
          id: _server,
          name: 'One',
          seq: 100,
          permissions: const {},
          channels: const [],
        ),
      ];
      final desk = _Device(time, api);
      desk.settings
        ..setChoice('closed_group.$_server.voice', true)
        ..setChoice('closed_group.$_other.voice', true);
      desk.wait();
      expect(api.shared, {'closed_group.$_server.voice': true});

      api.shared['closed_group.$_server.text'] = true;
      api.shared['closed_group.$_other.text'] = true;
      desk.hear();
      bool? isClosed(String name) =>
          desk.settings.choice<bool>('closed_group.$name');
      expect(isClosed('$_server.text'), isTrue);
      expect(isClosed('$_other.text'), isNull);
      desk.wait();
      expect(api.sharedChanges, hasLength(1));
      desk.close();
    }),
  );

  test(
    'leaves a theme from a newer version as it is',
    () => run((time) {
      final name = const <String, Object?>{
        'theme': {'null9_theme': 9},
      };
      api.shared = {'look': name, 'theme.0': name, 'look.interface': 'later'};
      final desk = _Device(time, api);
      desk.wait();
      expect(desk.settings.look, Look.standard);
      expect(desk.settings.interface, 'later');
      expect(api.sharedChanges, isEmpty);
      desk.settings.look = ember;
      desk.wait();
      expect(api.sharedChanges.single.keys, ['look']);
      desk.close();
    }),
  );

  test(
    'goes on after a problem, and not with an older server',
    () => run((time) {
      api.sharedFailure = const ApiException(ApiProblem.notFound, 'Not here.');
      final desk = _Device(time, api);
      desk.settings.interface = 'dive';
      time.elapse(const Duration(minutes: 5));
      expect(api.sharedChanges, isEmpty);

      api.sharedFailure = const ApiException(ApiProblem.tooFast, 'Slow down.');
      desk.hear();
      api.sharedFailure = null;
      time.elapse(const Duration(seconds: 31));
      expect(api.shared, {'look.interface': 'dive'});
      desk.close();
    }),
  );

  group('short commands', () {
    const rules = ShortCommand('rules', 'Be kind.');
    Map<String, String> of(_Device device) => {
      for (final one in ShortCommands(device.settings).all) one.word: one.text,
    };
    void save(_Device device, String word, String text) =>
        ShortCommands(device.settings).save(ShortCommand(word, text));

    test(
      'are on every device, and two can add one at the same time',
      () => run((time) {
        final desk = _Device(time, api);
        final phone = _Device(time, sharing());
        save(desk, 'rules', 'Be kind.');
        save(phone, 'größe', 'Ten lines\nof it');
        desk.wait();
        phone.hear();
        phone.wait();
        desk.hear();
        expect(of(desk), {'rules': 'Be kind.', 'größe': 'Ten lines\nof it'});
        expect(of(phone), of(desk));

        ShortCommands(phone.settings)
            .save(const ShortCommand('house', 'Be kind.'), insteadOf: rules);
        phone.wait();
        desk.hear();
        expect(of(desk), {'house': 'Be kind.', 'größe': 'Ten lines\nof it'});
        desk.close();
        phone.close();
      }),
    );

    test(
      'of a new device are kept beside those of the account',
      () => run((time) {
        final first = _Device(time, api);
        save(first, 'rules', 'Be kind.');
        save(first, 'faq', 'Read it.');
        save(first, 'old', 'Deleted elsewhere');
        first.wait();
        ShortCommands(first.settings)
            .delete(const ShortCommand('old', 'Deleted elsewhere'));
        first.wait();

        final second = _Device(
          time,
          sharing(),
          before: (settings) => ShortCommands(settings)
            ..save(const ShortCommand('rules', 'Be quiet.'))
            ..save(const ShortCommand('faq', 'Read it.'))
            ..save(const ShortCommand('old', 'Still here')),
        );
        expect(of(second), {
          'rules': 'Be kind.',
          'rules-2': 'Be quiet.',
          'faq': 'Read it.',
          'old': 'Still here',
        });
        second.wait();
        first.hear();
        expect(of(first), of(second));
        first.close();
        second.close();
      }),
    );

    test(
      'from before they were shared stay on their device',
      () => run((time) {
        const old = ShortCommand('rules', 'Be kind.', isHereOnly: true);
        final desk = _Device(
          time,
          api,
          before: (settings) => ShortCommands(settings).save(old),
        );
        desk.settings.interface = 'dive';
        desk.wait();
        expect(api.shared, {'look.interface': 'dive'});
        // Nor does a server get to change or delete them.
        final name = desk.settings.choicesWith('short_command.').single;
        for (final value in ['rules Be rude.', null]) {
          api.shared[name] = value;
          desk.hear();
          expect(of(desk), {'rules': 'Be kind.'});
        }

        ShortCommands(desk.settings).save(rules, insteadOf: old);
        desk.wait();
        expect(api.shared.values, contains('rules Be kind.'));
        desk.close();
      }),
    );

    test(
      'stay with their account',
      () => run((time) {
        final desk = _Device(time, api);
        save(desk, 'rules', 'Be kind.');
        desk.wait();
        desk.close();
        final busy = FakeNull9Api()..shared = {'look.interface': 'dive'};
        final there = _Device(
          time,
          busy,
          store: desk.store,
          address: 'other.example.org',
        );
        there.wait();
        expect(of(there), isEmpty);
        expect(busy.sharedChanges, isEmpty);
        there.close();
      }),
    );

    test(
      'are 50 at most, and the others come once there is room',
      () => run((time) {
        final desk = _Device(time, api);
        final phone = _Device(time, sharing());
        for (var n = 0; n < ShortCommands.most; n++) {
          save(desk, 'd$n', 'x');
        }
        save(phone, 'rules', 'Be kind.');
        desk.wait();
        phone.wait();
        desk.hear();
        expect(of(desk), hasLength(50));
        expect(of(desk), isNot(contains('rules')));
        // That does not take it from the other device.
        desk.wait();
        expect(api.shared, hasLength(51));

        ShortCommands(desk.settings).delete(const ShortCommand('d0', 'x'));
        desk.wait();
        desk.hear();
        expect(of(desk), containsPair('rules', 'Be kind.'));
        expect(of(desk), hasLength(50));
        desk.close();
        phone.close();
      }),
    );

    test(
      'that a server made up are not taken',
      () => run((time) {
        final desk = _Device(time, api);
        save(desk, 'rules', 'Be kind.');
        desk.wait();
        final [name] = api.shared.keys.toList();
        for (final bad in <Object>[
          'faq Be rude.',
          'rules',
          'rules ${'x' * 8001}',
          5,
        ]) {
          api.shared = {name: bad, 'own_command.0': 'other text'};
          desk.hear();
          expect(of(desk), {'rules': 'Be kind.'}, reason: '$bad');
        }
        desk.close();
      }),
    );

    test(
      'go out in parts that the server takes, however long they are',
      () => run((time) {
        final desk = _Device(time, api);
        for (var n = 0; n < ShortCommands.most; n++) {
          save(desk, 'w$n', '🎲' * 8000);
        }
        desk.wait();
        expect(api.shared, hasLength(50));
        for (final part in api.sharedChanges) {
          expect(
            utf8.encode(SharedSettings.textOf(part)).length,
            lessThan(64 * 1024),
          );
        }
        desk.close();
      }),
    );
  });

  test(
    'many themes go out in parts',
    () => run((time) {
      final desk = _Device(time, api);
      for (var n = 0; n < 200; n++) {
        desk.settings.saveTheme(mine.copyWith(name: 'Theme $n'));
      }
      desk.wait();
      expect(api.shared, hasLength(200));
      expect(api.sharedChanges.length, greaterThan(1));
      for (final part in api.sharedChanges) {
        expect(SharedSettings.textOf(part).length, lessThan(48 * 1024));
      }
      desk.close();
    }),
  );
}

/// Another device's way to the same settings.
class _SameServer extends FakeNull9Api {
  _SameServer(this._first);

  final FakeNull9Api _first;

  @override
  Future<Map<String, Object?>> sharedSettings() => _first.sharedSettings();

  @override
  Future<void> changeSharedSettings(Map<String, Object?> settings) =>
      _first.changeSharedSettings(settings);
}
