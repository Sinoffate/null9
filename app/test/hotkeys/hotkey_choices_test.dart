import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:null9/api/models.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';

void main() {
  const ctrlM = Hotkey(HoldKey.m, ctrl: true);

  test('a new app has keys only for what stays inside Null9', () {
    const choices = HotkeyChoices();
    expect(
      {
        for (final action in HotkeyAction.values)
          action.name: ?choices[action]?.label,
      },
      {
        'nextChannel': 'Alt + Down',
        'previousChannel': 'Alt + Up',
        'search': 'Ctrl + K',
      },
    );
  });

  test('reads back what was saved, also a key that was cleared', () {
    final choices = const HotkeyChoices()
        .having(HotkeyAction.mute, ctrlM)
        .having(HotkeyAction.search, null);
    final read = HotkeyChoices.fromJson(choices.toJson());
    expect(read, choices);
    expect(read[HotkeyAction.mute], ctrlM);
    expect(read[HotkeyAction.search], isNull);
    expect(read[HotkeyAction.nextChannel], isNotNull);
  });

  test('a damaged file gives no hotkey, never another one', () {
    final read = HotkeyChoices.fromJson(const {
      'mute': 'ctrl+?',
      'deafen': 7,
      'leave': 'm',
      'share': 'ctrl+shift-left',
      'search': 'k',
    });
    for (final action in HotkeyAction.values) {
      if (read[action] != null) {
        expect(
          action,
          isIn([HotkeyAction.nextChannel, HotkeyAction.previousChannel]),
        );
      }
    }
  });

  test('a file that gives two actions one key keeps neither', () {
    final read = HotkeyChoices.fromJson(const {'mute': 'f9', 'leave': 'f9'});
    expect(read[HotkeyAction.mute], isNull);
    expect(read[HotkeyAction.leave], isNull);
  });

  test('finds what a key is used for already', () {
    final choices = const HotkeyChoices().having(HotkeyAction.mute, ctrlM);
    expect(
      choices.usersOf(ctrlM, talkKey: null, besides: HotkeyAction.deafen),
      [HotkeyAction.mute],
    );
    expect(
      choices.usersOf(ctrlM, talkKey: null, besides: HotkeyAction.mute),
      isEmpty,
    );
    expect(
      choices.usersOf(
        const Hotkey(HoldKey.m, ctrl: true, shift: true),
        talkKey: null,
        besides: HotkeyAction.deafen,
      ),
      isEmpty,
    );
  });

  test('the talk key is taken with and without Ctrl, Shift and Alt', () {
    final choices = const HotkeyChoices().having(HotkeyAction.mute, ctrlM);
    expect(
      choices.usersOf(
        const Hotkey(HoldKey.f9, ctrl: true),
        talkKey: HoldKey.f9,
        besides: HotkeyAction.deafen,
      ),
      [HotkeyAction.talk],
    );
    expect(
      choices.usersOf(
        const Hotkey(HoldKey.m),
        talkKey: null,
        besides: HotkeyAction.talk,
      ),
      [HotkeyAction.mute],
    );
  });

  test('a reset leaves the talk key alone', () {
    final choices = const HotkeyChoices().without(HoldKey.arrowDown);
    expect(choices[HotkeyAction.nextChannel], isNull);
    expect(choices[HotkeyAction.previousChannel], isNotNull);
  });

  test('keeps the hotkeys of counters', () {
    const more = CounterHotkey('d', CounterStep.more);
    const less = CounterHotkey('d', CounterStep.less);
    expect(more, isNot(less));
    expect(HotkeyUse.fromId(more.id), more);
    expect(HotkeyUse.fromId(less.id), less);
    expect(HotkeyUse.fromId('counter.undo.d'), isNull);
    expect(HotkeyUse.fromId('counter.more.'), isNull);
    final choices = const HotkeyChoices()
        .having(more, const Hotkey(HoldKey.f10))
        .having(less, const Hotkey(HoldKey.f11));
    expect(HotkeyChoices.fromJson(choices.toJson()), choices);
    expect(choices.outsideCall.keys, [more.id, less.id]);
    expect(const HotkeyChoices().outsideCall, isEmpty);
  });
}
