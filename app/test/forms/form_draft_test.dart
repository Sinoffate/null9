import 'package:flutter_test/flutter_test.dart';
import 'package:null9/forms/channel_form.dart';
import 'package:null9/forms/form_draft.dart';
import 'package:null9/state/settings.dart';

import '../fake_settings_store.dart';

const _form = ChannelForm(
  id: 'bug',
  version: 1,
  name: 'Bug report',
  fields: [
    AskedField(id: 'what', kind: FieldKind.line, name: 'What is wrong?'),
    AskedField(
      id: 'system',
      kind: FieldKind.choice,
      name: 'System',
      choices: ['Windows', 'Linux'],
    ),
    AskedField(id: 'always', kind: FieldKind.yesNo, name: 'Every time?'),
  ],
);

void main() {
  test('a changed form keeps what still fits, and the rest to copy', () {
    final draft = FormDraft();
    expect(draft.moveTo(_form), isEmpty);
    draft
      ..write('what', 'No sound')
      ..write('system', 'Linux')
      ..write('always', true);
    final nonce = draft.nonce;
    final fresh = draft.moveTo(
      const ChannelForm(
        id: 'bug',
        version: 2,
        name: 'Bug report',
        fields: [
          AskedField(id: 'steps', kind: FieldKind.lines, name: 'Steps'),
          AskedField(
            id: 'system',
            kind: FieldKind.choice,
            name: 'System',
            choices: ['Windows', 'Android'],
          ),
          AskedField(id: 'what', kind: FieldKind.lines, name: 'What?'),
        ],
      ),
    );
    expect(fresh, ['Steps']);
    expect(draft.values, {'what': 'No sound'});
    expect(draft.lost, [
      (name: 'System', text: 'Linux'),
      (name: 'Every time?', text: 'Yes'),
    ]);
    expect(draft.nonce, isNot(nonce));
  });

  test('a removed form leaves all of it to copy', () {
    final draft = FormDraft()..moveTo(_form);
    draft
      ..write('what', 'No sound')
      ..moveTo(null);
    expect(draft.values, isEmpty);
    expect(draft.lost, [(name: 'What is wrong?', text: 'No sound')]);
  });

  test('a draft is there after a restart, for its account alone', () async {
    final store = FakeSettingsStore();
    final settings = Settings(store);
    final draft = FormDraft()..moveTo(_form);
    draft
      ..write('what', 'No sound')
      ..write('always', false);
    settings
      ..saveFormDraft('ann', 'bug', draft)
      ..saveFormDraft('ben', 'bug', draft);
    await pumpEventQueue();

    final later = Settings(store);
    await later.load();
    final found = later.formDraft('ann', 'bug')!;
    expect(found.values, {'what': 'No sound', 'always': false});
    expect(found.nonce, draft.nonce);
    expect(found.version, 1);
    expect(later.formDraft('ann', 'other'), isNull);

    later.forgetFormDrafts('ann');
    expect(later.formDraft('ann', 'bug'), isNull);
    expect(later.formDraft('ben', 'bug'), isNotNull);
    // Emptying it is the same as never beginning.
    found
      ..write('what', ' ')
      ..write('always', null);
    later.saveFormDraft('ben', 'bug', found);
    expect(later.formDraft('ben', 'bug'), isNull);
  });
}
