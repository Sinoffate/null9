import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/activity/game_sharing.dart';
import 'package:null9/control/programs.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/voice_sound.dart';
import 'package:null9/channel_copy/copy_places.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/big_screen/pads.dart';
import 'package:null9/game_settings/game_switcher.dart';
import 'package:null9/headset/headset_buttons.dart';
import 'package:null9/phone_call/making_way.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/invites/invite_links.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/permissions/server_settings.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/plex/plex_account.dart';
import 'package:null9/requests/seerr_accounts.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/look_page.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/screens/parts.dart';
import 'package:null9/screenshots/screen_camera.dart';
import 'package:null9/soundboard/sound_files.dart';
import 'package:null9/sounds/tones.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/stream_windows/stream_windows.dart';
import 'package:null9/ui/window_frame.dart';
import 'package:speech/speech.dart';
import 'package:null9/updates/update_checks.dart';
import 'package:null9/voice_input/voice_input.dart';

import '../direct/fake_direct.dart';
import '../fake_voice.dart';
import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_releases.dart';
import '../fake_secret_store.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../games_in_common/fake_steam.dart';
import '../notifications/fake_notices.dart';
import '../recording/fake_recording_files.dart';
import '../notifications/fake_phone.dart';
import '../voice_input/fake_recorder.dart';
import '../voice_messages/fake_output.dart';
import 'fake_permission_api.dart';

const desktop = Size(1440, 900);
const phone = Size(390, 844);

/// What the owner of an up-to-date server may do.
const all = {
  'administrator',
  'manage_server',
  'kick_members',
  'ban_members',
  'time_out_members',
  'view_log',
  'create_invites',
  'view_channel',
  'send_messages',
  'attach_files',
  'manage_messages',
  'manage_channels',
  'manage_roles',
  'connect',
  'speak',
  'share_screen',
  'mute_members',
  'move_members',
};
const _member = {'view_channel', 'send_messages', 'connect', 'speak'};

const roles = [
  Role(id: 'lead', name: 'Lead', position: 3, permissions: {'manage_roles'}),
  Role(
    id: 'mod',
    name: 'Moderator',
    position: 2,
    permissions: {'kick_members', 'from_a_newer_server'},
  ),
  Role(id: 'builder', name: 'Builder', position: 1, isHiddenInList: false),
  Role(id: 'all', name: 'everyone', position: 0, permissions: _member),
];

/// Tess is a builder, Mako a lead. Ann owns the server unless [ownerId] says
/// otherwise.
ServerDetails serverWith({
  String ownerId = 'ann',
  Set<String> held = all,
  int seq = 100,
  String name = 'nullHybrid',
  List<Role> roles = roles,
  ScreenLimits screenLimits = const ScreenLimits(),
  VoiceSound sound = const VoiceSound(),
  int? maxViewers = 25,
  DateTime? timedOutUntil,
  bool isRecordingAllowed = true,
  Away? away,
  bool knowsAway = true,
  bool hasVoice = true,
  int? maxFileBytes,
  bool hasParts = false,
  bool hasTournaments = false,
  bool hasPins = false,
  bool hasEvents = false,
  bool hasStreamPlans = false,
  bool hasFreeTimes = false,
  bool hasGameVotes = false,
  bool hasGameNews = false,
  Map<String, int>? limits,
  CameraLimits? cameraLimits,
  String? seerrAddress,
  bool knowsSeerr = true,
  bool? hasLinkPreviews,
  bool knowsPlaceRoles = false,
  String? temporaryRoleId,
  int? slowMode,
  int slowWait = 0,
  bool hasForms = false,
  Lockdown? lockdown,
  bool knowsLockdown = false,
  bool hasCounters = false,
  bool hasSpoilers = true,
  bool hasClearing = false,
  bool hasCelebrations = false,
  bool hasShelf = false,
  bool hasPredictions = false,
}) => ServerDetails(
  hasCounters: hasCounters,
  hasClearing: hasClearing,
  hasShelf: hasShelf,
  hasPredictions: hasPredictions,
  hasForms: hasForms,
  hasCelebrations: hasCelebrations,
  cameraLimits: cameraLimits,
  seerrAddress: seerrAddress,
  knowsSeerr: knowsSeerr,
  hasLinkPreviews: hasLinkPreviews,
  hasEvents: hasEvents,
  hasStreamPlans: hasStreamPlans,
  hasFreeTimes: hasFreeTimes,
  hasGameVotes: hasGameVotes,
  knowsPlaceRoles: knowsPlaceRoles,
  temporaryRoleId: temporaryRoleId,
  hasGameNews: hasGameNews,
  hasPermissionParts: hasParts,
  limits: limits,
  hasDice: true,
  hasBoards: true,
  hasPins: hasPins,
  hasSpoilers: hasSpoilers,
  hasTournaments: hasTournaments,
  lockdown: lockdown,
  knowsLockdown: knowsLockdown || lockdown != null,
  id: 's1',
  name: name,
  screenLimits: screenLimits,
  maxViewers: maxViewers,
  maxFileBytes: maxFileBytes,
  seq: seq,
  away: away,
  knowsAway: knowsAway,
  timedOutUntil: timedOutUntil,
  isRecordingAllowed: isRecordingAllowed,
  ownerId: ownerId,
  permissions: held,
  roles: roles,
  groups: [Group(id: 'staff', name: 'Staff', permissions: held)],
  channels: [
    Channel(
      id: 'netcode',
      name: 'netcode',
      kind: ChannelKind.text,
      slowModeSeconds: slowMode,
      slowModeWait: slowWait,
      permissions: held,
    ),
    if (hasVoice)
      Channel(
        id: 'room',
        name: 'Staff room',
        kind: ChannelKind.voice,
        groupId: 'staff',
        followsGroup: true,
        sound: sound,
        permissions: held,
      ),
    Channel(
      id: 'roadmap',
      name: 'roadmap',
      kind: ChannelKind.text,
      groupId: 'staff',
      permissions: held,
    ),
  ],
);

const people = [
  Member(id: 'ann', username: 'ann', displayName: 'Ann'),
  Member(
    id: 'tess',
    username: 'tess',
    displayName: 'Tess',
    roleIds: {'builder'},
  ),
  Member(id: 'mako', username: 'mako', displayName: 'Mako', roleIds: {'lead'}),
  Member(id: 'vee', username: 'vee', displayName: 'Vee'),
];

/// Runs as on Linux. Tests count as Android otherwise.
void testDesktop(String about, WidgetTesterCallback body) => testWidgets(
  about,
  body,
  variant: TargetPlatformVariant.only(TargetPlatform.linux),
);

/// The whole app, signed in as Ann on a server with roles and a group.
class OpenApp {
  final api = FakeNull9Api()
    ..serverList = [serverWith()]
    ..memberList = people;
  final live = FakeLive();
  final calls = FakeCallService();
  final releases = FakeReleases();

  /// Null as on a phone, where a button on the screen opens the microphone. Set before the
  /// app opens.
  HoldWatcher? watcher;
  final recorder = FakeRecorder();
  late final VoiceInput voice = voiceFor(
    calls,
    watcher: watcher,
    recorder: recorder,
  );

  /// Plays voice messages.
  final voiceOutput = FakeOutput();

  /// Null as on a phone, unless a test sets it before it opens the app.
  Hotkeys? hotkeys;
  HeadsetButtons? headset;
  MakingWay? makingWay;
  Future<Duration?> Function()? idleTime;
  void Function()? askStillThere;
  void Function(Tone tone)? playTimerSound;
  void Function({required bool worked})? counted;

  /// The clock of the sleep timer. Null for the real one.
  DateTime Function()? now;

  /// How often the sound for someone else's raised hand played.
  int handSounds = 0;

  /// Hears each sound of a round.
  void Function(Tone tone)? playRoundSound;

  /// How often the sound for a knock played.
  int knockSounds = 0;

  /// Null as on a computer, unless a test sets it before it opens the app.
  FakePhone? phone;
  final notices = FakeNotices();

  /// Null as on a phone, unless a test sets it before it opens the app.
  GameSharing? games;
  final steamKey = FakeSecretStore();
  final steam = FakeSteam();

  /// Looks at the pages behind links. Null finds none.
  FindPreview? findPreview;

  /// Null as on a phone, unless a test sets them before it opens the app.
  ScreenCamera? screenCamera;
  StreamWindows? streamWindows;
  GameSwitcher? gameSwitcher;

  /// The same.
  Programs? programs;
  SoundFiles soundFiles = const SystemSoundFiles();

  /// Null unless a test sets them before it opens the app.
  PlexAccount? plex;
  SeerrAccounts? seerr;

  /// Gamepads, if a test sets them before it opens the app.
  Pads? pads;

  /// Whether the app asks if this device should start in big screen mode.
  bool asksForBigScreen = false;

  /// Private conversations. Null as in an app that has none, unless a test sets it before it
  /// opens the app.
  FakeDirect? direct;
  late AppModel app;

  /// Called once the app is there, just before it starts.
  void Function(AppModel app)? beforeStart;
  final recordingFiles = FakeRecordingFiles();

  /// Where copies of channels go. Null as on a phone, unless a test sets it.
  CopyPlaces? copyPlaces;

  /// How often the sound that announces a recording played.
  int recordingSounds = 0;

  /// Says whether it was really played.
  Future<bool> Function()? recordingSound;

  late UpdateChecks updates;

  FakePermissionApi get permissions => api.permissions;
  Session get session => app.session!;

  /// Null leaves the frame of the window to the system.
  WindowFrame? frame;

  /// The server that this person can be a guest on, at `friends.example.org`.
  final guestApi = FakeNull9Api();
  final guestLive = FakeLive();
  final guestStore = FakeSecretStore();
  final sectionDrafts = FakeSecretStore();
  InviteLinks? links;
  bool isSignedIn = true;

  /// The connections of open whiteboards.
  final boards = FakeLive();

  final store = FakeSettingsStore();
  late final settings = Settings(store);

  /// Null where typed lines can't be read out.
  SpeechMaker? speech;

  /// The server says who is online.
  void presence(
    List<String> online, {
    Map<String, Object> activities = const {},
  }) => live.push({
    'type': 'presence',
    'server_id': 's1',
    'online': online,
    'calls': <String, Object>{},
    if (activities.isNotEmpty) 'activities': activities,
  });

  Future<void> open(WidgetTester tester, {Size size = desktop}) async {
    // A ring that turns would never let the test go on.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    settings.setChoice('phone_notifications', phone != null);
    app = AppModel(
      findPreview: findPreview,
      store: FakeSessionStore()
        ..saved = isSignedIn
            ? SavedSession(
                ServerAddress.parse('voice.example.org'),
                'token',
                api.account,
              )
            : null,
      voice: voice,
      voiceOutput: voiceOutput,
      speechMaker: speech,
      hotkeys: hotkeys,
      headset: headset,
      makingWay: makingWay,
      idleTime: idleTime,
      askStillThere: askStillThere,
      counted: counted,
      sayHandUp: () => handSounds++,
      playRoundSound: (tone) => playRoundSound?.call(tone),
      playTimerSound: playTimerSound,
      sayKnock: () => knockSounds++,
      games: games,
      screenCamera: screenCamera,
      gameSwitcher: gameSwitcher,
      steamKey: steamKey,
      steam: steam,
      programs: programs,
      soundFiles: soundFiles,
      plex: plex,
      seerr: seerr,
      makeDirect: direct == null ? null : (_) => direct!,
      makeApi: (address) => '$address'.startsWith('friends') ? guestApi : api,
      connectLive: (_, _) => live.connect(),
      connectBoard: (_, _, _) => boards.connect(),
      connectGuest: (_, _) => guestLive.connect(),
      guestStore: guestStore,
      sectionDrafts: sectionDrafts,
      now: now ?? tester.binding.clock.now,
      settings: settings,
      recordingFiles: recordingFiles,
      copyPlaces: copyPlaces,
      playRecordingSound: () async {
        recordingSounds++;
        return await recordingSound?.call() ?? true;
      },
    );
    final notifications = AppNotifications(
      app: app,
      device: settings,
      system: notices,
      phone: phone,
      connectQuiet: (_, _, {required withStreams}) => FakeLive().connect(),
    );
    addTearDown(notifications.dispose);
    await tester.pumpWidget(
      Null9(
        app: app,
        settings: settings,
        notifications: notifications,
        streamWindows: streamWindows,
        updates: updates = UpdateChecks(settings, source: releases)
          ..isOn = false,
        pads: pads,
        asksForBigScreen: asksForBigScreen,
        frame: frame,
        links: links,
      ),
    );
    beforeStart?.call(app);
    await app.start();
    await tester.pumpAndSettle();
    // There is none while the server can't be reached, or nobody is signed in.
    if (live.sockets.isNotEmpty) live.ready({'s1': 100});
    await tester.pumpAndSettle();
    addTearDown(app.dispose);
  }

  /// Opens one part of the server's settings.
  Future<void> openSettings(
    WidgetTester tester,
    String part, {
    Size size = desktop,
  }) async {
    await open(tester, size: size);
    await tapOn(tester, find.text('Server settings'));
    final entry = settingsPage(part);
    if (entry.evaluate().isEmpty) {
      // Below the edge of a phone's screen.
      await tester.scrollUntilVisible(
        entry,
        100,
        scrollable: find
            .descendant(
              of: find.byType(ServerSettingsList),
              matching: find.byType(Scrollable),
            )
            .first,
      );
    }
    await tapOn(tester, entry);
    api.log.clear();
  }
}

/// The entry of a page in the list of settings. A heading can have the same name.
Finder settingsPage(String title) => find.widgetWithText(ListButton, title);

Finder field(String label) => find.descendant(
  of: find.byWidgetPredicate((w) => w is LabelledField && w.label == label),
  matching: find.byType(EditableText),
);

Finder button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.bySubtype<ButtonStyleButton>(),
);

bool isEnabled(WidgetTester tester, String label) =>
    tester.widget<ButtonStyleButton>(button(label)).enabled;

/// Scrolls the page "Look" until [finder] is there. The choice of interface stands above most
/// of it and grows with each interface.
Future<void> findOnLook(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find
        .descendant(
          of: find.byType(LookPage),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
}

Future<void> tapOn(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}
