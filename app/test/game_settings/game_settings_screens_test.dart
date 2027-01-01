import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/activity/installed_games.dart';
import 'package:null9/game_settings/game_choices.dart';
import 'package:null9/game_settings/game_settings_section.dart';
import 'package:null9/game_settings/game_switcher.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/screens/caller_menu.dart';
import 'package:null9/state/call_volumes.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/voice_input/game_voice.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../activity/fake_games.dart';
import '../hotkeys/fake_held_keys_watcher.dart';
import '../hotkeys/fake_hotkey_watcher.dart';
import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

const _steamGame = Game.inFolder('Hollow Hills', '/steam/steamapps/common/HH');
const _epicGame = Game.inFolder('Satisfactory', '/epic/Satisfactory');

void main() {
  late OpenApp it;
  late FakeGames computer;
  late GameSwitcher games;
  late Set<String> gone;
  late int searches;

  GameSwitcher switcher({bool switchesKeys = true}) => GameSwitcher(
    it.settings,
    voice: it.voice,
    hotkeys: it.hotkeys,
    switchesKeys: switchesKeys,
    findPrograms: () async => {...computer.programs},
    findGames: () async {
      searches++;
      return [_steamGame, _epicGame];
    },
    isThere: (path) async => !gone.contains(path),
  );

  setUp(() {
    it = OpenApp();
    computer = FakeGames();
    gone = {};
    searches = 0;
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    final watcher = it.watcher = FakeWatcher();
    it
      ..games = computer.sharing(it.settings)
      ..hotkeys = Hotkeys(
        voice: it.voice,
        watchers: KeyWatchers(
          talk: watcher,
          held: FakeHeldKeysWatcher(),
          hotkeys: FakeHotkeyWatcher(),
        ),
        save: (_) {},
      );
    games = it.gameSwitcher = switcher();
  });

  Future<void> openPage(WidgetTester tester, [String page = 'Games']) async {
    await it.open(tester);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, find.text(page));
  }

  Future<void> choose(WidgetTester tester, String now, String next) async {
    await tapOn(tester, find.text(now).first);
    await tapOn(tester, find.text(next).last);
  }

  testDesktop('stays hidden until the person tries what comes later', (
    tester,
  ) async {
    it.settings.triesLater = false;
    await openPage(tester, 'Activity');
    expect(find.text('Games'), findsNothing);
    expect(find.text('Settings for each game'), findsNothing);
  });

  testDesktop('is off at first, and apart from what others see', (
    tester,
  ) async {
    await openPage(tester);
    expect(find.text('Activity'), findsNothing);
    expect(find.text('What others see'), findsOne);
    expect(find.text('Add a game'), findsNothing);
    await tapOn(tester, find.text('Switch my settings when a game starts'));
    expect((games.isOn, it.games!.isOn), (true, false));
    expect(find.text('No game has settings yet'), findsOne);
    expect(searches, 0);
  });

  testDesktop('gives a game settings of its own', (tester) async {
    games.isOn = true;
    await openPage(tester);
    await tapOn(tester, find.text('Add a game'));
    expect(searches, 1);
    expect(find.text('Steam'), findsOne);
    expect(find.text('Epic Games'), findsOne);
    await tester.enterText(find.byType(TextField), 'hoLLow');
    await tester.pumpAndSettle();
    expect(find.text('Satisfactory'), findsNothing);
    await tapOn(tester, find.text('Hollow Hills'));

    await choose(tester, 'As always', 'While I hold a key');
    await tapOn(tester, find.text('Change'));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.pumpAndSettle();
    expect(find.text('V'), findsOne);
    await tapOn(tester, find.bySemanticsLabel('People, as always'));
    expect(find.text('100%'), findsOne);
    await tester.tap(find.byType(Slider));
    await tester.pumpAndSettle();
    expect(find.text('50%'), findsOne);
    await tapOn(tester, find.text('Save'));
    expect(games.games, [
      const GameChoices(
        _steamGame,
        voice: GameVoice(mode: VoiceMode.pushToTalk, talkKey: HoldKey.v),
        everyone: 0.5,
      ),
    ]);
    expect(find.text('Talk key V. People 50%'), findsOne);

    await tapOn(tester, find.text('Add a game'));
    expect(find.text('In your list'), findsOne);
    await tapOn(tester, find.text('Hollow Hills').last);
    expect(find.text('50%'), findsOne);
    await tapOn(tester, find.byTooltip('People as always'));
    expect(find.text('50%'), findsNothing);
    await tapOn(tester, find.text('Cancel'));
    expect(games.games.single.everyone, 0.5);

    await tapOn(tester, find.byTooltip('Remove the settings for Hollow Hills'));
    expect(games.games, isEmpty);
  });

  testDesktop('takes another program', (tester) async {
    games.isOn = true;
    await it.open(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: GameSettingsSection(
            games: games,
            pickProgram: () async => '/old/emulator',
          ),
        ),
      ),
    );
    await tapOn(tester, find.text('Add a game'));
    await tapOn(tester, find.text('Another program…'));
    await tester.enterText(find.byType(TextField).last, 'Old Game');
    await tapOn(tester, find.text('Add'));
    await tapOn(tester, find.text('Save'));
    expect(games.games, [
      const GameChoices(Game.program('Old Game', '/old/emulator')),
    ]);
  });

  testDesktop('takes a mouse button, and Escape keeps the key', (tester) async {
    games
      ..isOn = true
      ..keep(
        const GameChoices(_steamGame, voice: GameVoice(talkKey: HoldKey.v)),
      );
    await openPage(tester);
    await tapOn(tester, find.text('Change'));
    await tapOn(tester, find.text('Change').last);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('V'), findsOne);
    await tapOn(tester, find.text('Change').last);
    await tester.tapAt(const Offset(700, 300), buttons: kBackMouseButton);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Save'));
    expect(games.games.single.voice.talkKey, HoldButton.back);
  });

  testDesktop('says beforehand when it will mute the person', (tester) async {
    games
      ..isOn = true
      ..keep(const GameChoices(_steamGame));
    await openPage(tester);
    await tapOn(tester, find.text('Change'));
    expect(find.textContaining('You will be muted'), findsNothing);
    // They talk by voice normally, so only going back can open the microphone.
    await choose(tester, 'As always', 'While I hold a key');
    expect(
      find.textContaining('You will be muted when this game ends'),
      findsOne,
    );
    await choose(tester, 'While I hold a key', 'When I speak');
    expect(find.textContaining('You will be muted'), findsNothing);
    expect(find.text('Talk key'), findsNothing);
    await it.voice.change(const VoiceSettings(mode: VoiceMode.pushToTalk));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('You will be muted when this game starts'),
      findsOne,
    );
  });

  testDesktop('warns of a key that is a hotkey', (tester) async {
    await it.hotkeys!.change(
      const HotkeyChoices().having(HotkeyAction.mute, const Hotkey(HoldKey.f9)),
    );
    games
      ..isOn = true
      ..keep(
        const GameChoices(_steamGame, voice: GameVoice(talkKey: HoldKey.f9)),
      );
    await openPage(tester);
    expect(
      find.text(
        'F9 is the hotkey for "Mute or unmute", so your usual talk key counts',
      ),
      findsOne,
    );
    await tapOn(tester, find.text('Change'));
    expect(
      find.textContaining('F9 mutes you already', findRichText: true),
      findsOne,
    );
  });

  testDesktop('switches only volumes where the desktop asks about keys', (
    tester,
  ) async {
    const kept = GameChoices(
      _steamGame,
      voice: GameVoice(mode: VoiceMode.pushToTalk, talkKey: HoldKey.v),
      people: {'mako': 0.5},
    );
    games = it.gameSwitcher = switcher(switchesKeys: false);
    games
      ..isOn = true
      ..keep(kept);
    await openPage(tester);
    await tapOn(tester, find.text('Change'));
    expect(
      find.textContaining('This desktop asks each time a key changes'),
      findsOne,
    );
    expect(find.text('Talk key'), findsNothing);
    await tapOn(tester, find.text('Save'));
    expect(games.games, [kept]);
  });

  testDesktop('says which games run, and which are gone', (tester) async {
    const other = GameChoices(_epicGame, soundboards: 0, everyone: 0.6);
    const old = GameChoices(Game.program('Old Game', '/old/game'));
    games
      ..isOn = true
      ..keep(const GameChoices(_steamGame))
      ..keep(other)
      ..keep(old);
    gone.add('/old/game');
    computer.programs = {5: '${_steamGame.folder}/hh'};
    await openPage(tester);
    expect(find.text('Runs now'), findsOne);
    expect(find.text('Everything as always'), findsOne);
    expect(find.text('People 60%, soundboards off'), findsOne);
    expect(find.text('Not found on this computer'), findsOne);
    computer.programs = {...computer.programs, 6: '${_epicGame.folder}/game'};
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.text('Runs now'), findsOne);
    expect(find.text('Runs too, but Satisfactory started later'), findsOne);

    await tapOn(tester, find.text('Voice and sound'));
    expect(
      find.text(
        'Satisfactory runs with settings of its own. What you change here '
        'counts now, and after the game too.',
      ),
      findsOne,
    );
    await tapOn(tester, find.text('See them'));
    expect(find.text('Settings for each game'), findsOne);
  });

  testDesktop('fits a narrow window with large text', (tester) async {
    await it.hotkeys!.change(
      const HotkeyChoices().having(HotkeyAction.mute, const Hotkey(HoldKey.f9)),
    );
    games
      ..isOn = true
      ..keep(
        const GameChoices(
          _steamGame,
          voice: GameVoice(mode: VoiceMode.pushToTalk, talkKey: HoldKey.f9),
          everyone: 0.5,
        ),
      );
    computer.programs = {5: '${_steamGame.folder}/hh'};
    await it.open(tester, size: const Size(390, 700));
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          minScaleFactor: 1.6,
          maxScaleFactor: 1.6,
          child: child!,
        ),
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: SingleChildScrollView(child: GameSettingsSection(games: games)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Runs now'), findsOne);
    await tapOn(tester, find.byTooltip('Change the settings for Hollow Hills'));
    expect(find.text('50%'), findsOne);
    await tapOn(tester, find.text('Change'));
    expect(find.textContaining('Press a key'), findsOne);
    await tapOn(tester, find.text('Cancel'));
    await tapOn(tester, find.text('Add a game'));
    expect(find.text('Epic Games'), findsOne);
  });

  testDesktop('the menu of a person says that a game turns them down', (
    tester,
  ) async {
    final volumes = CallVolumes(it.calls, it.settings);
    addTearDown(volumes.dispose);
    final down = find.text('The game that runs turns everyone down to 50%.');
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: PersonVolume(volumes: volumes, userId: 'mako', name: 'Mako'),
        ),
      ),
    );
    expect(down, findsNothing);
    it.settings.choicesForNow = CallVolumes.forNow(everyone: 0.5);
    await tester.pumpAndSettle();
    expect(down, findsOne);
    expect(find.text('100%'), findsOne);
  });

  testDesktop('the call says why the person is muted', (tester) async {
    await it.voice.change(const VoiceSettings(mode: VoiceMode.pushToTalk));
    games
      ..isOn = true
      ..keep(
        const GameChoices(
          _steamGame,
          voice: GameVoice(mode: VoiceMode.voiceActivation),
        ),
      );
    await it.open(tester);
    await tapOn(tester, find.text('Staff room'));
    if (find.text('Join').evaluate().isNotEmpty) {
      await tapOn(tester, find.text('Join'));
    }
    computer.programs = {5: '${_steamGame.folder}/hh'};
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.text('Muted, because Hollow Hills started'), findsOne);
    expect(find.text('You are muted'), findsNothing);
    await it.calls.setMuted(false);
    await tester.pumpAndSettle();
    expect(find.text('Muted, because Hollow Hills started'), findsNothing);
  });
}
