import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:null9/api/models.dart';
import 'package:null9/control/programs.dart';
import 'package:null9/headset/headset_buttons.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/permissions/names.dart';
import 'package:null9/phone_call/making_way.dart';
import 'package:null9/picture_words/outgoing_words.dart';
import 'package:null9/read_aloud/read_aloud.dart';

import '../activity/fake_games.dart';
import '../control/fake_program_door.dart';
import '../direct/fake_direct.dart';
import '../headset/fake_headset.dart';
import '../hotkeys/fake_held_keys_watcher.dart';
import '../hotkeys/fake_hotkey_watcher.dart';
import '../notifications/fake_phone.dart' as notifying;
import '../permissions/open_app.dart';
import '../phone_call/fake_phone.dart' as calling;
import '../read_aloud/fake_speech.dart';
import '../sounds/fake_sound_player.dart';
import '../voice_input/fake_watcher.dart';

/// Every permission that a server can know.
final everything = {
  for (final row in permissionGroups(hasParts: true))
    for (final part in row.parts) part.name,
};

/// So high that the longest page has room for all of it.
const tall = Size(1440, 30000);

/// Opens the app with every part that this system can have, each of them turned on.
Future<OpenApp> openWholeApp(WidgetTester tester, {Size size = desktop}) async {
  final it = OpenApp()..direct = FakeDirect();
  final settings = it.settings
    ..isTestVersion = true
    ..triesNext = true
    ..triesLater = true;
  it.api
    ..notifications = const NotificationSettings(
      acceptsPokes: true,
      eventReminders: true,
      mutes: (servers: {}, channels: {}),
    )
    ..serverList = [
      serverWith(
        held: everything,
        hasParts: true,
        knowsPlaceRoles: true,
        hasEvents: true,
        cameraLimits: const CameraLimits(maxCameras: 8),
        away: const Away(channelId: 'room', minutes: 15),
      ),
    ];
  it.headset = HeadsetButtons(
    calls: it.calls,
    system: FakeHeadset(),
    settings: settings,
    withSign: (work) async => work?.call(),
  );
  it.readAloud = (app) =>
      ReadAloud(app: app, maker: FakeSpeech(), player: FakeSoundPlayer())
        ..choices.isOn = true;
  if (defaultTargetPlatform == TargetPlatform.android) {
    it.phone = notifying.FakePhone();
    // Null9 leaves the connection to the phone while it is not in front.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    it.makingWay = MakingWay(
      calls: it.calls,
      system: calling.FakePhone(),
      settings: settings,
      signOpen: () async {},
    );
  } else {
    final talk = FakeWatcher();
    it
      ..watcher = talk
      ..words = WordsReader((_) async => '')
      ..hotkeys = Hotkeys(
        voice: it.voice,
        watchers: KeyWatchers(
          talk: talk,
          held: FakeHeldKeysWatcher(),
          hotkeys: FakeHotkeyWatcher(),
        ),
        save: (_) {},
      )
      ..games = ((FakeGames()..programs = {5: '/games/hills/hills'}).sharing(
        settings,
      )..isOn = true)
      ..programs = (Programs(settings, door: FakeProgramDoor())..isOn = true);
  }
  await it.open(tester, size: size);
  return it;
}
