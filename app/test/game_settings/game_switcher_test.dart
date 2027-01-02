import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:null9/activity/game_sharing.dart';
import 'package:null9/activity/installed_games.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/game_settings/game_choices.dart';
import 'package:null9/game_settings/game_switcher.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/state/call_volumes.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/voice_input/game_voice.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../fake_call_service.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../hotkeys/fake_held_keys_watcher.dart';
import '../hotkeys/fake_hotkey_watcher.dart';
import '../voice_input/fake_watcher.dart';

const _hills = Game.inFolder('Hollow Hills', '/games/hills');
const _trains = Game.program('Tiny Trains', '/games/trains/train');

const _hillsChoices = GameChoices(
  _hills,
  voice: GameVoice(
    mode: VoiceMode.pushToTalk,
    talkKey: HoldKey.v,
    joinSounds: 0.1,
  ),
  soundboards: 0.2,
  everyone: 0.8,
  people: {'ben': 0.5},
);
const _trainsChoices = GameChoices(_trains, soundboards: 0);
const _changed = 'the settings for Hollow Hills changed';
final _access = CallAccess.parse(
  server: 'ws://127.0.0.1:7880',
  token: 'a.b.c',
  testKey: 'a key for this test',
);

void main() {
  late FakeSettingsStore store;
  late Settings settings;
  late VoiceInput voice;
  late Hotkeys hotkeys;
  late GameSwitcher games;
  late Map<int, String> programs;
  late int looks;
  late bool lookFails;

  GameSwitcher switcher({bool switchesKeys = true}) => GameSwitcher(
    settings,
    voice: voice,
    hotkeys: hotkeys,
    switchesKeys: switchesKeys,
    findPrograms: () async {
      looks++;
      if (lookFails) throw StateError('no');
      return {...programs};
    },
  );

  setUp(() {
    store = FakeSettingsStore();
    settings = Settings(store)
      ..isTestVersion = true
      ..triesLater = true;
    final watcher = FakeWatcher();
    voice = voiceFor(FakeCallService(), watcher: watcher);
    hotkeys = Hotkeys(
      voice: voice,
      watchers: KeyWatchers(
        talk: watcher,
        held: FakeHeldKeysWatcher(),
        hotkeys: FakeHotkeyWatcher(),
      ),
      save: (_) {},
    );
    programs = {};
    looks = 0;
    lookFails = false;
    games = switcher();
  });

  Future<void> pass(WidgetTester tester, int seconds) =>
      tester.pump(Duration(seconds: seconds));

  testWidgets('looks at nothing until it is on and a game has settings', (
    tester,
  ) async {
    programs = {5: '/games/hills/hills'};
    games.open();
    await pass(tester, 60);
    games.isOn = true;
    await pass(tester, 60);
    expect(looks, 0);
    games.keep(_hillsChoices);
    await pass(tester, 1);
    expect((looks, games.playing), (1, _hills));

    // Turning it off counts at once, and so does taking the last game away.
    games.isOn = false;
    expect(games.playing, isNull);
    expect(settings.soundboardVolume, 1);
    await pass(tester, 60);
    expect(looks, 1);
    games.isOn = true;
    await pass(tester, 1);
    expect(looks, 2);
    games.remove(_hills);
    expect(games.playing, isNull);
    await pass(tester, 60);
    expect(looks, 2);
    games.dispose();
  });

  testWidgets('switches when the game starts, and back when it ends', (
    tester,
  ) async {
    games
      ..isOn = true
      ..keep(_hillsChoices)
      ..open();
    await pass(tester, 1);
    expect(voice.settings.mode, VoiceMode.voiceActivation);
    programs = {5: '/games/hills/bin/hills', 6: '/usr/bin/other'};
    await pass(tester, 10);
    expect(voice.settings.mode, VoiceMode.pushToTalk);
    expect(voice.settings.talkKey, HoldKey.v);
    expect(voice.settings.joinSounds, 0.1);
    expect(settings.soundboardVolume, 0.2);
    expect(settings.choice<num>('volume.ben'), 0.5);
    programs = {};
    await pass(tester, 10);
    expect(voice.settings.mode, VoiceMode.voiceActivation);
    expect(voice.settings.joinSounds, 0.5);
    expect(settings.soundboardVolume, 1);
    expect(settings.choice<num>('volume.ben'), isNull);
    games.dispose();
  });

  testWidgets('uses the game that started last', (tester) async {
    games
      ..isOn = true
      ..keep(_trainsChoices)
      ..keep(_hillsChoices)
      ..open();
    programs = {5: '/games/hills/hills'};
    await pass(tester, 1);
    programs = {...programs, 6: '/games/trains/train'};
    await pass(tester, 10);
    expect(games.playing, _trains);
    expect(settings.soundboardVolume, 0);
    expect(voice.settings.mode, VoiceMode.voiceActivation);
    programs = {5: '/games/hills/hills'};
    await pass(tester, 10);
    expect(games.playing, _hills);
    games.dispose();
  });

  testWidgets('knows which other games run too', (tester) async {
    var changes = 0;
    games
      ..isOn = true
      ..keep(_trainsChoices)
      ..keep(_hillsChoices)
      ..addListener(() => changes++);
    programs = {5: '/games/hills/hills'};
    games.open();
    await pass(tester, 1);
    expect((games.isRunning(_hills), games.isRunning(_trains)), (true, false));
    programs = {...programs, 6: '/games/trains/train'};
    await pass(tester, 10);
    expect((games.playing, games.isRunning(_hills)), (_trains, true));
    changes = 0;
    programs = {6: '/games/trains/train'};
    await pass(tester, 10);
    expect((games.playing, games.isRunning(_hills)), (_trains, false));
    expect(changes, 1);
    games.dispose();
  });

  for (final (name, change, why) in <(String, void Function(), String)>[
    ('ended', () => programs = {}, 'Hollow Hills ended'),
    ('was turned off', () => games.isOn = false, _changed),
    ('has no settings now', () => games.remove(_hills), _changed),
  ]) {
    testWidgets('says why the person is muted when a game $name', (
      tester,
    ) async {
      programs = {5: '/games/hills/hills'};
      games
        ..isOn = true
        ..keep(_hillsChoices)
        ..open();
      await pass(tester, 1);
      change();
      await pass(tester, 10);
      await voice.join(_access);
      expect(voice.mutedBecause, why);
      games.dispose();
      voice.dispose();
    });
  }

  testWidgets('says that a game which started mutes the person', (
    tester,
  ) async {
    await voice.change(const VoiceSettings(mode: VoiceMode.pushToTalk));
    programs = {5: '/games/trains/train'};
    games
      ..isOn = true
      ..keep(
        const GameChoices(
          _trains,
          voice: GameVoice(mode: VoiceMode.voiceActivation),
        ),
      )
      ..open();
    await pass(tester, 1);
    await voice.join(_access);
    expect(voice.mutedBecause, 'Tiny Trains started');
    games.dispose();
    voice.dispose();
  });

  testWidgets('one volume for everyone counts during the game', (tester) async {
    programs = {5: '/games/trains/train'};
    games
      ..isOn = true
      ..keep(const GameChoices(_trains, everyone: 0.7))
      ..open();
    await pass(tester, 1);
    expect(settings.everyoneVolume, 0.7);
    games.isOn = false;
    expect(settings.everyoneVolume, 1);
    games.dispose();
  });

  testWidgets('a look that fails changes nothing', (tester) async {
    programs = {5: '/games/hills/hills'};
    games
      ..isOn = true
      ..keep(_hillsChoices)
      ..open();
    await pass(tester, 1);
    lookFails = true;
    await pass(tester, 10);
    expect(games.playing, _hills);
    lookFails = false;
    programs = {};
    await pass(tester, 10);
    expect(games.playing, isNull);
    games.dispose();
  });

  testWidgets('what the person changes during the game lasts until it ends', (
    tester,
  ) async {
    programs = {5: '/games/hills/hills'};
    games
      ..isOn = true
      ..keep(_hillsChoices)
      ..open();
    await pass(tester, 1);
    settings.soundboardVolume = 0.9;
    await voice.change(voice.settings.withTalkKey(HoldKey.b));
    await pass(tester, 30);
    expect(settings.soundboardVolume, 0.9);
    expect(voice.settings.talkKey, HoldKey.b);

    // Other settings for the game count at once.
    games.keep(const GameChoices(_hills, soundboards: 0.3));
    expect(settings.soundboardVolume, 0.3);
    await tester.pump();
    expect(voice.settings.mode, VoiceMode.voiceActivation);
    games.dispose();
  });

  testWidgets('where the desktop asks about keys, only volumes switch', (
    tester,
  ) async {
    games = switcher(switchesKeys: false);
    programs = {5: '/games/hills/hills'};
    games
      ..isOn = true
      ..keep(_hillsChoices)
      ..open();
    await pass(tester, 1);
    expect(voice.settings.mode, VoiceMode.voiceActivation);
    expect(voice.settings.talkKey, isNull);
    expect(voice.settings.joinSounds, 0.1);
    expect(settings.soundboardVolume, 0.2);
    games.dispose();
  });

  testWidgets('a talk key that is a hotkey already is left out', (
    tester,
  ) async {
    await hotkeys.change(
      const HotkeyChoices().having(
        HotkeyAction.mute,
        const Hotkey(HoldKey.v, ctrl: true),
      ),
    );
    programs = {5: '/games/hills/hills'};
    games
      ..isOn = true
      ..keep(_hillsChoices)
      ..open();
    await pass(tester, 1);
    expect(voice.settings.mode, VoiceMode.pushToTalk);
    expect(voice.settings.talkKey, isNull);
    expect(voice.notice, contains('Mute or unmute'));
    expect(voice.notice, contains('no key'));
    games.dispose();
  });

  testWidgets('a hotkey chosen during the game frees its key', (tester) async {
    await voice.change(const VoiceSettings(talkKey: HoldKey.f9));
    programs = {5: '/games/hills/hills'};
    games
      ..isOn = true
      ..keep(_hillsChoices)
      ..open();
    await pass(tester, 1);
    await hotkeys.change(
      const HotkeyChoices().having(HotkeyAction.mute, const Hotkey(HoldKey.f9)),
    );
    expect(voice.settings.talkKey, HoldKey.v);
    games.dispose();
    await tester.pump();
    expect(voice.settings.talkKey, isNull);
  });

  testWidgets('signing out goes back and stops looking', (tester) async {
    programs = {5: '/games/hills/hills'};
    games
      ..isOn = true
      ..keep(_hillsChoices)
      ..open();
    await pass(tester, 1);
    games.close();
    await pass(tester, 60);
    expect((looks, games.playing), (1, null));
    expect(settings.soundboardVolume, 1);
  });

  testWidgets('has nothing to do with showing which game someone plays', (
    tester,
  ) async {
    final sharing = GameSharing(settings);
    games.isOn = true;
    expect(sharing.isOn, isFalse);
    games.isOn = false;
    sharing.isOn = true;
    expect(games.isOn, isFalse);
    sharing.isOn = false;
  });

  test('waits for what comes after 0.5.0', () {
    settings.triesLater = false;
    games.isOn = true;
    expect(games.isOn, isFalse);
    settings.triesLater = true;
    expect(games.isOn, isTrue);
  });

  test('keeps the settings of each game on this device', () async {
    games
      ..keep(_hillsChoices)
      ..keep(_trainsChoices);
    await pumpEventQueue();
    settings = Settings(store);
    await settings.load();
    expect(switcher().games, [_hillsChoices, _trainsChoices]);

    // One place for each game.
    games.keep(const GameChoices(_hills, soundboards: 1));
    expect(games.games.map((one) => one.game), [_trains, _hills]);
  });

  test('forgets how loud people are, and nothing else', () {
    games
      ..keep(_hillsChoices)
      ..forgetPeople();
    expect(games.games.single.people, isEmpty);
    expect(games.games.single.voice, _hillsChoices.voice);
  });

  test('reads a damaged file as far as it can', () {
    settings.setChoice('games.choices', 'no');
    expect(games.games, isEmpty);
    settings.setChoice(
      'games.choices',
      '[7, {"name": "No place"}, {"name": "Hills", "folder": "/hills", '
          '"everyone": 3, "mode": "shout", "talkKey": 4, "joinSounds": 9, "soundboards": -1, '
          '"people": {"ben": 99, "cat": "loud"}}]',
    );
    expect(games.games, [
      const GameChoices(
        Game.inFolder('Hills', '/hills'),
        voice: GameVoice(joinSounds: 1),
        soundboards: 0,
        everyone: 1,
        people: {'ben': CallVolumes.loudest},
      ),
    ]);
  });
}
