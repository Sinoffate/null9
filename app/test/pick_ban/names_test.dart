import 'package:flutter_test/flutter_test.dart';
import 'package:null9/pick_ban/names.dart';
import 'package:null9/pick_ban/saved_names.dart';
import 'package:null9/state/settings.dart';

import '../fake_settings_store.dart';

void main() {
  group('the names in a text', () {
    test('are its lines, without what is empty or there already', () {
      expect(namesIn('  Old Harbor \r\n\nViaduct\nold harbor\n'), [
        'Old Harbor',
        'Viaduct',
      ]);
    });

    test('too many, or one that is too long, is a problem', () {
      expect(problemWithNames(['Viaduct', 'a' * mostLetters]), isNull);
      // A face is one letter for the server, and two for Dart.
      expect(problemWithNames(['😀' * mostLetters]), isNull);
      expect(
        problemWithNames(['Viaduct', 'a' * (mostLetters + 1)]),
        'A name can have 60 letters. This one has 61: ${'a' * 61}',
      );
      expect(
        problemWithNames([for (var i = 0; i < 203; i++) '$i']),
        'There is room for 200 names. Leave out 3.',
      );
    });
  });

  group('the lists on this device', () {
    late FakeSettingsStore store;
    late Settings settings;

    setUp(() {
      store = FakeSettingsStore();
      settings = Settings(store);
    });

    test('are there again after a restart, by their title', () async {
      await settings.load();
      settings
        ..saveNames(const SavedNames(id: 'b', title: 'Winter', names: ['X']))
        ..saveNames(const SavedNames(id: 'a', title: 'autumn', names: ['Y']));
      await pumpEventQueue();
      final again = Settings(store);
      await again.load();
      expect(
        [for (final list in again.savedNames) list.title],
        ['autumn', 'Winter'],
      );
      expect(again.savedNames.last.names, ['X']);
    });

    test('can be changed and deleted', () async {
      settings
        ..saveNames(const SavedNames(id: 'a', title: 'Ours', names: ['X']))
        ..saveNames(const SavedNames(id: 'a', title: 'Ours', names: ['Z']));
      expect(settings.savedNames.single.names, ['Z']);
      settings.deleteNames('a');
      expect(settings.savedNames, isEmpty);
    });

    test('one that can not be read is left out', () {
      settings
        ..setChoice('pick_ban.names.a', '{')
        ..setChoice('pick_ban.names.b', '{"title": 3, "names": []}')
        ..setChoice('pick_ban.names.c', '{"title": "x", "names": [1]}')
        ..setChoice('pick_ban.names.d', true);
      expect(settings.savedNames, isEmpty);
    });
  });
}
