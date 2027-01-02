import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:global_keys/global_keys.dart';
import 'package:speech/speech.dart';

import 'activity/game_door.dart';
import 'activity/game_sharing.dart';
import 'api/http_null9_api.dart';
import 'api/live_updates.dart';
import 'big_screen/big_start.dart';
import 'big_screen/pads.dart';
import 'call/microphone_access.dart';
import 'interfaces/app_interface.dart';
import 'call/card_decoding.dart';
import 'call/livekit_call_service.dart';
import 'call/network_changes.dart';
import 'call/placed_tracks.dart';
import 'call/share_part.dart';
import 'files/file_settings.dart';
import 'invites/invite_links.dart';
import 'own_login/way_back.dart';
import 'notifications/app_notifications.dart';
import 'notifications/desktop_notices.dart';
import 'notifications/phone.dart';
import 'call/message_recorder.dart';
import 'call/microphone_test.dart';
import 'game_settings/game_switcher.dart';
import 'counters/kept_counters.dart';
import 'control/program_door.dart';
import 'control/programs.dart';
import 'debug_log/call_log.dart';
import 'debug_log/card_pictures.dart';
import 'debug_log/debug_log.dart';
import 'debug_log/log_entry.dart';
import 'direct/direct_storage.dart';
import 'headset/headset_buttons.dart';
import 'headset/headset_system.dart';
import 'hotkeys/hotkey_choices.dart';
import 'hotkeys/hotkeys.dart';
import 'interfaces/interface_frame.dart';
import 'interfaces/page_look.dart';
import 'interfaces/scene_fonts.dart';
import 'message_body/message_body.dart' show openInBrowser;
import 'phone_call/making_way.dart';
import 'phone_call/phone_system.dart';
import 'picture_words/outgoing_words.dart';
import 'picture_words/picture_words.dart';
import 'plex/plex_account.dart';
import 'read_aloud/read_aloud.dart';
import 'requests/seerr_accounts.dart';
import 'screens/null9.dart';
import 'screens/title_bar.dart';
import 'seasons/power_saving.dart';
import 'soundboard/board_sound.dart';
import 'sounds/call_sounds.dart';
import 'sounds/join_sounds.dart';
import 'sounds/own_sounds.dart';
import 'sounds/phone_tones.dart';
import 'sounds/sound_player.dart';
import 'sounds/tone_player.dart';
import 'sounds/tones.dart';
import 'start/start_channel.dart';
import 'start/start_choice.dart';
import 'state/app_model.dart';
import 'state/known_devices.dart';
import 'link_previews/link_fetcher.dart';
import 'state/saved_hotkeys.dart';
import 'state/system_secret.dart';
import 'state/session_store.dart';
import 'state/settings.dart';
import 'stream_windows/stream_windows.dart';
import 'stream_windows/window_system.dart';
import 'theme/reading.dart';
import 'updates/installed_by.dart';
import 'updates/make_updater.dart';
import 'screenshots/screen_camera.dart';
import 'state/voice_choices.dart';
import 'ui/tray.dart';
import 'ui/tv.dart';
import 'ui/window_frame.dart';
import 'voice_widgets/voice_widgets.dart';
import 'voice_widgets/widget_system.dart';
import 'updates/update_checks.dart';
import 'voice_input/voice_input.dart';
import 'whispers/saved_whisper.dart';

/// [arguments] can hold the link of an invite, on a desktop.
Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  watchInterfaces();
  LicenseRegistry.addLicense(() async* {
    for (final (name, file) in [
      (Reading.font, 'OFL-OpenDyslexic'),
      ('Atkinson Hyperlegible Next', 'OFL-AtkinsonHyperlegibleNext'),
      ('Atkinson Hyperlegible Mono', 'OFL-AtkinsonHyperlegibleMono'),
    ]) {
      yield LicenseEntryWithLineBreaks([
        name,
      ], await rootBundle.loadString('fonts/$file.txt'));
    }
  });
  if (defaultTargetPlatform == TargetPlatform.windows) {
    LicenseRegistry.addLicense(() async* {
      yield LicenseEntryWithLineBreaks([
        'WebView2',
      ], await rootBundle.loadString('youtube/WebView2-LICENSE.txt'));
    });
  }
  SceneFont.registerLicences();
  final settings = Settings(FileSettingsStore());
  // First, so that the app does not start in another look.
  await settings.load();
  final version = (await loadPatchNotes()).first.version;
  settings.isTestVersion = version.isTest;
  unawaited(debugLog.follow(settings));
  logFaultsTo(debugLog);
  debugLog.add(
    AppStarted(
      version: version,
      system:
          LogSystem.values.asNameMap()[Platform.operatingSystem] ??
          LogSystem.other,
      systemVersion: Platform.operatingSystemVersion,
    ),
  );
  settings.isTv = await isTv();
  final asksForBigScreen = startBigScreen(
    settings,
    isGamingMode: isSteamGamingMode(),
  );
  CardDecoding.here?.follow(settings);
  await PlacedTracks.follow(settings);
  CardPictures.here?.follow(debugLog);
  Tray.here?.follow(settings);
  final frame = WindowFrame.forThisSystem();
  await frame?.follow(
    settings,
    borderOf: () => frameColour(appPalette(settings)),
  );
  final keys = KeySystem.current.createWatchers(
    appId: 'io.github.sinoffate.null9',
    nameOf: (id) => switch (HotkeyUse.fromId(id)) {
      final WhisperHotkey whisper => switch (settings.nameOfWhisper(
        whisper.whisperId,
      )) {
        final name? => 'Whisper to $name',
        null => whisper.title,
      },
      final SoundHotkey sound =>
        loadSounds(settings)
                .where((one) => one.id == sound.soundId)
                .firstOrNull
                ?.name ??
            sound.title,
      final CounterHotkey counter => switch (settings.nameOfCounter(
        counter.counterId,
      )) {
        final name? => CounterHotkey(
          counter.counterId,
          counter.step,
          name: name,
        ).title,
        null => counter.title,
      },
      final use => use?.title ?? id,
    },
  );
  bool onlyListens() => chosenInterface(settings)?.isBigScreen ?? false;
  // Everything that opens a microphone asks this one.
  final tvMicrophone = settings.isTv
      ? TvMicrophoneAccess(onlyListens: onlyListens)
      : null;
  final calls = LiveKitCallService(
    sharePart: SharePart.installed(),
    microphoneAccess: tvMicrophone,
  );
  if (settings.isTv) {
    var didOnlyListen = onlyListens();
    settings.addListener(() {
      if (onlyListens() == didOnlyListen) return;
      didOnlyListen = !didOnlyListen;
      // Someone may talk in a call now.
      calls.lookAtMicrophone();
    });
  }
  CallLog(calls, debugLog);
  final voice = VoiceInput(
    calls: calls,
    watcher: keys?.talk,
    test: LoopbackMicrophoneTest(access: tvMicrophone),
    recorder: MicrophoneRecorder(calls, access: tvMicrophone),
    save: (choices) async => saveVoiceChoices(settings, choices),
    settings: loadVoiceChoices(settings),
  );
  final phone = defaultTargetPlatform == TargetPlatform.android
      ? AndroidPhone()
      : null;
  final links = InviteLinks(settings, arguments: arguments);
  late final AppNotifications notifications;
  late final AppModel app;
  final tones = TonePlayer.forThisSystem();
  final sounds = CallSounds(
    voice: voice,
    player: tones,
    headsetPlayer:
        tones ?? TonePlayer(SoundPlayer.forJoinSounds(), const OwnSounds()),
    playOnPhone: phone == null ? null : playOnPhone,
    joinSounds: JoinSounds(
      player: SoundPlayer.forJoinSounds(),
      soundOf: (userId) => app.session?.joinSoundOf(userId),
    ),
  );
  if (tones case final player?) {
    // Now, and not when a choice changes, because that can still be undone.
    unawaited(
      player.own.keepOnly([
        for (final choice in voice.settings.tones.values) ?choice.file,
      ]),
    );
  }
  final soundPlayer = SoundPlayer.forThisSystem();
  final pads = Pads.forThisSystem();
  final hotkeys = keys == null
      ? null
      : Hotkeys(
          voice: voice,
          watchers: keys,
          save: (choices) => saveHotkeys(settings, choices),
          choices: loadHotkeys(settings),
        );
  final messages = DirectStorage(SystemSecret.messageKeys(settings));
  final plex = PlexAccount(
    settings: settings,
    store: SystemSecret.plex(settings),
    openPage: openInBrowser,
  );
  app = AppModel(
    store: SystemSessionStore(),
    deviceKey: SystemSecret.deviceKey(settings),
    steamKey: SystemSecret.steamKey(settings),
    knownDevices: KnownDevices(SystemSecret.knownDevices(settings)),
    findPreview: (link) => const LinkFetcher().find(
      link,
      // Whoever does not load pictures does not want them for others either.
      withPicture: FileSettings.loadsPicturesIn(settings),
    ),
    voice: voice,
    makeApi: HttpNull9Api.new,
    connectLive: connectLive,
    connectGuest: connectGuest,
    guestStore: SystemSecret.guest(settings),
    sectionDrafts: SystemSecret.sectionDrafts(settings),
    loginBrowser: systemBrowser(links),
    settings: settings,
    makeDirect: messages.open,
    eraseDirect: messages.erase,
    soundPlayer: soundPlayer,
    speechMaker: SpeechMaker.forThisSystem(),
    // Nobody can turn this one off, or make it quieter.
    playRecordingSound: () => soundPlayer == null
        ? playToEndOnPhone(recordingSound())
        : soundPlayer
              .start(
                recordingSound(),
                name: 'Recording',
                speakerId: voice.speakerForSounds,
              )
              .done,
    idleTime: phone == null
        ? Pads.withThem(KeySystem.current.idleTime, pads)
        : () => notifications.screenOffTime(),
    networks: NetworkChanges.ofThisSystem(),
    askStillThere: sounds.askStillThere,
    counted: sounds.counted,
    makingWay: switch (PhoneSystem.forThisSystem()) {
      null => null,
      final system => MakingWay(
        calls: calls,
        system: system,
        settings: settings,
        signOpen: sounds.signOpen,
      ),
    },
    headset: switch (HeadsetSystem.forThisSystem()) {
      null => null,
      final system => HeadsetButtons(
        calls: calls,
        system: system,
        settings: settings,
        withSign: sounds.withHeadsetSign,
      ),
    },
    sayHandUp: sounds.sayHandUp,
    playTimerSound: sounds.timer,
    sayKnock: sounds.sayKnock,
    hotkeys: hotkeys,
    games: defaultTargetPlatform == TargetPlatform.android
        ? null
        : GameSharing(settings, door: GameDoor.forThisSystem()),
    screenCamera: ScreenCamera.forThisSystem(),
    gameSwitcher: defaultTargetPlatform == TargetPlatform.android
        ? null
        : GameSwitcher(
            settings,
            voice: voice,
            hotkeys: hotkeys,
            switchesKeys: KeySystem.current != KeySystem.wayland,
          ),
    powerSaving: defaultTargetPlatform == TargetPlatform.android
        ? phonePowerSaving()
        : null,
    programs: defaultTargetPlatform == TargetPlatform.android
        ? null
        : Programs(settings, door: ProgramDoor.forThisSystem()),
    plex: plex,
    seerr: SeerrAccounts(plex: plex, store: SystemSecret.seerr(settings)),
  );
  if (phone != null) {
    watchPhoneStarts(app.starter);
  } else if (settings.isStartedByPerson(arguments, version: '$version')) {
    app.starter.personStarted();
  }
  final packageManager = await findPackageManager();
  final updates = UpdateChecks(settings, packageManager: packageManager);
  notifications = AppNotifications(
    app: app,
    device: settings,
    system: phone ?? desktopNotices(),
    phone: phone,
    readAloud: ReadAloud(
      app: app,
      maker: SpeechMaker.forThisSystem(),
      player: SoundPlayer.forJoinSounds(),
    ),
  );
  final voiceWidgets = switch (notifications.phone) {
    final phone? => VoiceWidgets(
      app: app,
      settings: settings,
      phone: phone,
      system: AndroidWidgets(),
    ),
    null => null,
  };
  runApp(
    Null9(
      app: app,
      settings: settings,
      updates: updates,
      notifications: notifications,
      links: links,
      streamWindows: StreamWindows(DesktopWindows.forThisSystem()),
      pads: pads,
      asksForBigScreen: asksForBigScreen,
      voiceWidgets: voiceWidgets,
      frame: frame,
      words: switch (PictureWords.installed()) {
        final program? => WordsReader(PictureWords(program: program).read),
        null => null,
      },
    ),
  );
  unawaited(updates.start());
  if (packageManager == null) {
    unawaited(
      makeUpdater(
        voice.calls,
        settings,
      ).then((updater) => updates.updater = updater),
    );
  }
  await app.start();
}
