import 'package:flutter_test/flutter_test.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/whispers/saved_whisper.dart';

import '../fake_settings_store.dart';

SavedWhisper _whisper(
  String id, {
  Set<String> people = const {},
  Set<String> channels = const {},
}) => SavedWhisper(
  id: id,
  serverId: 's1',
  name: id,
  people: people,
  channels: channels,
);

void main() {
  group('targets', () {
    ({List<String> targets, Set<String> cut}) of(
      List<SavedWhisper> whispers,
      Map<String, List<String>> callers,
    ) {
      final all = targetsOf(
        whispers,
        me: 'me',
        ownChannelId: 'own',
        callers: callers,
      );
      return (
        targets: [
          for (final one in all.targets)
            '${one.keyId} ${one.channelId} ${one.people?.join('+') ?? 'all'}',
        ],
        cut: all.cut,
      );
    }

    test('find people in the call they are in, and never this person', () {
      expect(
        of(
          [
            _whisper('w', people: {'me', 'tess', 'vee', 'gone'}),
          ],
          {
            'own': ['me', 'tess', 'mako'],
            'lounge': ['vee'],
          },
        ).targets,
        ['w own tess', 'w lounge vee'],
      );
    });

    test('with a whole channel, everyone there', () {
      expect(
        of(
          [
            _whisper('w', people: {'vee'}, channels: {'lounge'}),
          ],
          {
            'lounge': ['vee', 'dax'],
          },
        ).targets,
        ['w lounge all'],
      );
    });

    test('stop at four other channels, and say whose are left out', () {
      final callers = {
        for (var i = 0; i < 5; i++) 'c$i': ['p$i'],
        'own': ['tess'],
      };
      final all = of([
        _whisper('w', people: {for (var i = 0; i < 5; i++) 'p$i', 'tess'}),
        _whisper('near', people: {'tess'}),
      ], callers);
      expect(all.targets, hasLength(6));
      expect(all.targets, contains('near own tess'));
      expect(all.cut, {'w'});
    });

    test('stop at ten groups', () {
      final all = of(
        [
          for (var i = 0; i < 12; i++) _whisper('w$i', people: {'tess'}),
        ],
        {
          'own': ['tess'],
        },
      );
      expect(all.targets, hasLength(10));
      expect(all.cut, {'w10', 'w11'});
    });
  });

  test('come back after a restart, for each account', () async {
    final store = FakeSettingsStore();
    Settings(store)
      ..saveWhispers('ann', [
        _whisper('raid', people: {'tess'}, channels: {'room'}),
      ])
      ..saveWhispers('bob', [_whisper('other')]);
    await Future<void>.delayed(Duration.zero);
    final again = Settings(store);
    await again.load();
    final saved = again.whispersOf('ann').single;
    expect(saved.name, 'raid');
    expect(saved.people, {'tess'});
    expect(saved.channels, {'room'});
    expect(again.nameOfWhisper('other'), 'other');
    again.setChoice('whispers.ann', '{"damaged');
    expect(again.whispersOf('ann'), isEmpty);
  });
}
