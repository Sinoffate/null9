import 'package:flutter_test/flutter_test.dart';
import 'package:null9/saved_lists/saved_lists.dart';
import 'package:null9/state/settings.dart';

import '../fake_settings_store.dart';

void main() {
  late FakeSettingsStore store;
  late Settings settings;
  late SavedLists lists;

  setUp(() {
    store = FakeSettingsStore();
    settings = Settings(store);
    lists = SavedLists(settings, 'maps');
  });

  test('the lines of a text are without what is empty or there already', () {
    expect(linesIn('  Old Harbor \r\n\nViaduct\nold harbor\n'), [
      'Old Harbor',
      'Viaduct',
    ]);
  });

  test('are there again after a restart, by their title', () async {
    await settings.load();
    lists
      ..save(const SavedList(id: 'b', title: 'Winter', lines: ['X']))
      ..save(const SavedList(id: 'a', title: 'autumn', lines: ['Y']));
    await pumpEventQueue();
    final again = Settings(store);
    await again.load();
    final all = SavedLists(again, 'maps').all;
    expect([for (final list in all) list.title], ['autumn', 'Winter']);
    expect(all.last.lines, ['X']);
  });

  test('can be changed and deleted', () {
    lists
      ..save(const SavedList(id: 'a', title: 'Ours', lines: ['X']))
      ..save(const SavedList(id: 'a', title: 'Ours', lines: ['Z']));
    expect(lists.all.single.lines, ['Z']);
    lists.delete('a');
    expect(lists.all, isEmpty);
  });

  test('a title that is there already means the same list', () {
    final first = lists.saveAs('Ours', ['X']);
    final second = lists.saveAs('ours', ['Z']);
    expect(second, first);
    expect(lists.all.single.lines, ['Z']);
    expect(lists.saveAs('Theirs', ['X']), isNot(first));
  });

  test('the one that was used last comes back, with a title or without', () {
    expect(lists.last, isNull);
    lists.use(null, ['X']);
    expect(lists.last!.title, SavedLists.untitled);
    expect(lists.last!.hasTitle, isFalse);
    final id = lists.saveAs('Ours', ['Y']);
    lists.use(id, ['Y', 'Z']);
    expect(lists.last!.title, 'Ours');
    expect(lists.last!.hasTitle, isTrue);
    expect(lists.last!.lines, ['Y', 'Z']);
  });

  test('of another kind are not mixed in', () {
    SavedLists(
      settings,
      'bingo',
    ).save(const SavedList(id: 'a', title: 'Films', lines: ['X']));
    expect(lists.all, isEmpty);
  });

  test('one that can not be read is left out', () {
    settings
      ..setChoice('lists.maps.a', '{')
      ..setChoice('lists.maps.b', '{"title": 3, "lines": []}')
      ..setChoice('lists.maps.c', '{"title": "x", "lines": [1]}')
      ..setChoice('lists.maps.d', true);
    expect(lists.all, isEmpty);
  });
}
