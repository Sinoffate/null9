import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/game_shelf/section_draft.dart';
import 'package:null9/game_shelf/shelf.dart';
import 'package:null9/game_shelf/shelf_api.dart';
import 'package:null9/game_shelf/shelf_words.dart';
import 'package:null9/game_shelf/text_tools.dart';
import 'package:null9/permissions/models.dart' show Role;
import 'package:material_ui/material_ui.dart';

import '../fake_secret_store.dart';

void main() {
  group('the requests', () {
    final asked = <(String, String, Object?)>[];
    Object? answer;
    late HttpShelfApi api;

    setUp(() {
      asked.clear();
      answer = null;
      api = HttpShelfApi(
        (method, path, {body, query}) async {
          asked.add((method, path, body));
          return answer;
        },
        (method, path, file) async {
          asked.add((method, path, file.length));
          return answer;
        },
        (path, most) async => Uint8List(0),
      );
    });

    const section = {
      'id': 'x1',
      'title': 'How to join',
      'text': 'By hand.',
      'fields': [
        {'kind': 'address', 'value': 'factory.example'},
      ],
      'files': <Object>[],
      'role_ids': ['lead'],
      'revision': 'r1',
      'changed_at': '2026-12-24T19:00:00Z',
      'changed_by': 'mako',
      'changed_by_name': 'Mako',
    };

    test('read what the server wrote', () async {
      answer = {
        'can_edit': false,
        'games': [
          {
            'id': 'g1',
            'name': 'Factorio',
            'picture': null,
            'role_ids': null,
            'revision': 'r',
            'sections': [
              {'id': 'x1', 'title': 'How to join'},
            ],
            'last_change': null,
          },
        ],
      };
      final shelf = await api.shelf('s1');
      expect(shelf.canEdit, isFalse);
      expect(shelf.games.single.roleIds, isNull);
      expect(shelf.games.single.sections.single.title, 'How to join');

      answer = {
        'id': 'g1',
        'server_id': 's1',
        'name': 'Factorio',
        'can_edit': true,
        'picture': 'p1',
        'role_ids': null,
        'revision': 'r',
        'last_change': null,
        'sections': [section],
      };
      final game = await api.game('g1');
      expect(game.sections.single.roleIds, ['lead']);
      expect(game.lastChange!.byName, 'Mako');
      expect('${game.sections.single.fields.single}', isNot(contains('.')));
    });

    test('say who can read a section only when that changes', () async {
      answer = section;
      const contents = SectionContents(
        title: 'How to join',
        fields: [ShelfField(ShelfFieldKind.address, 'factory.example')],
      );
      await api.changeSection('x1', revision: 'r1', contents: contents);
      await api.changeSection('x1', revision: 'r1', roleIds: (null,));
      await api.changeSection('x1', revision: 'r1', roleIds: (const [],));
      expect(asked.map((one) => one.$3), [
        {
          'revision': 'r1',
          'title': 'How to join',
          'text': '',
          'fields': [
            {'kind': 'address', 'value': 'factory.example'},
          ],
          'file_ids': <String>[],
        },
        {'revision': 'r1', 'role_ids': null},
        {'revision': 'r1', 'role_ids': <String>[]},
      ]);
      expect(asked.first.$1, 'PATCH');
      expect(asked.first.$2, '/shelf/sections/x1');
    });
  });

  group('drafts', () {
    ShelfGame game(String server) =>
        ShelfGame(id: 'g1', serverId: server, name: 'Rust', revision: 'r');
    SectionDraft draft(String text) =>
        SectionDraft(title: 'Mods', text: text, at: DateTime(2027));

    test('are only for the account that wrote them', () async {
      final store = FakeSecretStore();
      await SectionDrafts(
        store,
        'a.example ann',
      ).keep(game('s1'), null, draft('One'));
      expect(
        (await SectionDrafts(
          store,
          'a.example ann',
        ).find(game('s1'), null))!.text,
        'One',
      );
      final other = SectionDrafts(store, 'b.example ann');
      expect(await other.find(game('s1'), null), isNull);
    });

    test('go with the right to change the shelf of their server', () async {
      final store = FakeSecretStore();
      final drafts = SectionDrafts(store, 'ann');
      await drafts.keep(game('s1'), null, draft('One'));
      await drafts.keep(game('s2'), 'x1', draft('Two'));
      await drafts.drop('s1');
      expect(await drafts.find(game('s1'), null), isNull);
      expect(store.saved, isNot(contains('One')));
      expect((await drafts.find(game('s2'), 'x1'))!.text, 'Two');
    });

    test('are not written again once they are erased', () async {
      final store = FakeSecretStore();
      final drafts = SectionDrafts(store, 'ann');
      await drafts.keep(game('s1'), null, draft('One'));
      expect(await drafts.erase(), isTrue);
      expect(await drafts.keep(game('s1'), null, draft('Two')), isFalse);
      expect(store.saved, isNull);
    });

    test('do not ask for the key store when there are none', () async {
      final store = FakeSecretStore();
      final drafts = SectionDrafts(store, 'ann');
      await drafts.find(game('s1'), null);
      await drafts.drop('s1');
      expect(store.log, isEmpty);
    });

    test('say so when the key store does not take them', () async {
      final store = FakeSecretStore()..isBroken = true;
      final drafts = SectionDrafts(store, 'ann');
      expect(await drafts.keep(game('s1'), null, draft('One')), isFalse);
      // Until the app closes.
      expect((await drafts.find(game('s1'), null))!.text, 'One');
    });
  });

  group('words', () {
    test('for days', () {
      final now = DateTime(2027, 1, 2, 12);
      String day(DateTime time) => shelfDay(time, now: now);
      expect(day(DateTime(2027, 1, 2)), 'today');
      expect(day(DateTime(2027, 1, 1, 23)), 'yesterday');
      expect(day(DateTime(2026, 12, 28)), 'on Monday');
      expect(day(DateTime(2026, 12, 26)), 'on 26 December 2026');
    });

    test('for who can read something', () {
      const roles = [
        Role(id: '3', name: 'Lead', position: 3),
        Role(id: '2', name: 'Mod', position: 2),
        Role(id: '1', name: 'Builder', position: 1),
      ];
      expect(closedText(roles, null), isNull);
      expect(closedText(roles, ['1', '3']), 'Only Lead and Builder');
      expect(closedText(roles, ['1', '2', '3']), 'Only 3 roles');
      expect(closedText(roles, []), 'Only people who may edit the shelf');
      // Its role was deleted, so it opens nothing.
      expect(closedText(roles, ['9']), 'Only people who may edit the shelf');
    });
  });

  group('the buttons of the text', () {
    TextEditingValue value(String text, int start, int end) => TextEditingValue(
      text: text,
      selection: TextSelection(baseOffset: start, extentOffset: end),
    );

    test('make text bold and plain again', () {
      final bold = markText(value('a word here', 2, 6), '**');
      expect(bold.text, 'a **word** here');
      expect(bold.selection.textInside(bold.text), 'word');
      expect(markText(bold, '**').text, 'a word here');
    });

    test('make lines into a list and back', () {
      final list = listText(value('one\ntwo\nthree', 0, 5));
      expect(list.text, '- one\n- two\nthree');
      expect(listText(value(list.text, 0, 9)).text, 'one\ntwo\nthree');
    });

    test('make a link, with the cursor at its address', () {
      final link = linkText(value('see here', 4, 8));
      expect(link.text, 'see [here](https://)');
      expect(link.selection.baseOffset, link.text.length - 1);
    });
  });
}
