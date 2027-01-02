import '../hotkeys/hotkey_choices.dart';
import '../screens/settings_view.dart';
import 'setting.dart';

/// A page of Null9's settings as the search knows it.
class AppPage {
  const AppPage(
    this.page,
    this.settings, {
    this.words = '',
    this.on = On.everything,
    this.from = From.now,
    this.needsServer = false,
  });

  final SettingsPage page;
  final List<Setting> settings;

  /// Other words for the page itself.
  final String words;
  final On on;
  final From from;

  /// Whether it is missing on a server that is too old.
  final bool needsServer;
}

/// Everything in Null9's settings, for the search. Whoever adds a setting adds it here, with
/// what people call it who don't know our name for it. Of settings that fit a search equally
/// well, the first one here stands first.
final appPages = [
  AppPage(accountPage, words: 'user login', const [
    Setting(
      'Your profile',
      words: 'name avatar picture photo username bio nickname',
    ),
    Setting('Display name', words: 'nickname rename username'),
    Setting('About you', words: 'bio description profile'),
    Setting('Your join sound', words: 'entrance intro music'),
    Setting(
      'Two-factor sign-in (2FA)',
      words:
          'two factor totp authenticator security yubikey passkey code '
          'password protect smart card recovery codes',
    ),
    Setting(
      'About this server',
      words: 'contact host owner rules age who runs address',
    ),
    Setting(
      'Reports you sent',
      words: 'abuse complaint moderator',
      from: From.next,
    ),
    Setting(
      'Show others when you are typing',
      words: 'typing indicator privacy is writing',
    ),
    Setting(
      'Use the same settings on all your devices',
      words: 'sync synchronize share cloud phone computer look themes',
    ),
    Setting('Delete account', words: 'remove close leave forever gdpr data'),
  ]),
  AppPage(
    statusPage,
    words: 'online offline invisible presence',
    from: From.next,
    needsServer: true,
    const [
      Setting(
        'Show when you are away',
        words: 'idle afk inactive presence privacy',
        from: From.next,
      ),
    ],
  ),
  AppPage(
    directPage,
    words: 'dm private messages pm whisper chat',
    from: From.next,
    needsServer: true,
    const [
      Setting(
        'Who may write to you',
        words: 'strangers requests privacy spam dm friends',
      ),
      Setting(
        'Connect directly',
        words: 'peer to peer p2p ip address privacy',
        under: 'Who may write to you',
      ),
      Setting('Blocked', words: 'block unblock ignore people'),
      Setting('Your devices', words: 'trust sign out sessions phones'),
      Setting(
        'Keep a locked backup',
        words: 'restore history recovery code lost',
      ),
    ],
  ),
  AppPage(
    verifiedPage,
    words: 'verify trust encryption codes compare security fingerprint',
    const [],
  ),
  AppPage(
    shortCommandsPage,
    words: 'slash macros snippets templates quick replies text',
    from: From.later,
    const [Setting('New short command', words: 'add slash macro snippet')],
  ),
  AppPage(soundPage, words: 'audio mic call volume', const [
    Setting('Microphone', words: 'mic input device headset recording'),
    Setting(
      'Speaker',
      words: 'output device headphones headset volume playback',
    ),
    Setting(
      'Streams and the soundboard',
      words: 'speaker output second device echo',
      under: 'Speaker',
      on: On.computers,
      from: From.later,
    ),
    Setting(
      "Null9's own sounds",
      words: 'speaker output second device',
      under: 'Speaker',
      on: On.computers,
      from: From.later,
    ),
    Setting(
      'Background noise',
      words:
          'noise suppression cancellation cancelling echo krisp rnnoise '
          'keyboard fan filter dog',
    ),
    Setting(
      'Test my microphone',
      words: 'mic check try echo hear myself loopback nobody hears',
    ),
    Setting(
      'Find out why it sounds bad',
      words:
          'quality robot choppy lag cuts out connection ping packet loss '
          'crackling check',
      from: From.later,
    ),
    Setting(
      'Open my microphone',
      words:
          'push to talk ptt voice activity activation sensitivity '
          'threshold key gate vad input mode',
    ),
    Setting(
      'Press once to talk, again to stop',
      words: 'toggle push to talk ptt hold',
      under: 'Open my microphone',
      on: On.phones,
    ),
    Setting(
      'How loud you must be to open the microphone',
      words: 'sensitivity threshold level voice activation gate quiet',
      at: 'During a call, Null9 checks ',
      under: 'Open my microphone',
    ),
    Setting(
      'Tell me about trouble with my microphone',
      words: 'too quiet loud distorted clipping warning hint',
    ),
    Setting(
      'Even out voices',
      words: 'volume normalize loudness level quiet loud compressor',
    ),
    Setting(
      'Sounds of the app',
      words: 'sound pack set theme share change files notification',
      from: From.later,
    ),
    Setting(
      'Play a sound when I mute or deafen',
      words: 'beep click notification sounds',
    ),
    Setting(
      'Sound when you mute',
      words: 'volume',
      at: 'Mute',
      under: 'Play a sound when I mute or deafen',
    ),
    Setting(
      'Sound when you unmute',
      words: 'volume',
      at: 'Unmute',
      under: 'Play a sound when I mute or deafen',
    ),
    Setting(
      'Sound when you deafen',
      words: 'volume',
      at: 'Deafen',
      under: 'Play a sound when I mute or deafen',
    ),
    Setting(
      'Sound when you undeafen',
      words: 'volume',
      at: 'Undeafen',
      under: 'Play a sound when I mute or deafen',
    ),
    Setting('Sound when you join', words: 'volume', at: 'You join'),
    Setting('Sound when someone joins', words: 'volume', at: 'Someone joins'),
    Setting('Sound when someone leaves', words: 'volume', at: 'Someone leaves'),
    Setting(
      'Sound when someone raises a hand',
      words: 'volume raised',
      at: 'Raised hand',
      from: From.later,
    ),
    Setting(
      'Sound when you are asked if you are still there',
      words: 'volume away afk idle',
      at: 'Still there?',
      under: 'Play a sound when I mute or deafen',
    ),
    Setting(
      'Join sounds that people chose',
      words: 'volume entrance intro music turn off',
    ),
    Setting(
      'Make way for a phone call',
      words: 'ring telephone mute interrupt',
      on: On.phones,
      from: From.later,
    ),
    Setting(
      'Unmute me afterwards',
      words: 'phone call ring',
      under: 'Make way for a phone call',
      on: On.phones,
      from: From.later,
    ),
    Setting(
      'Button on your headset',
      words: 'bluetooth earbuds media key mute',
      from: From.later,
    ),
    Setting('Camera', words: 'webcam video test', from: From.next),
    Setting(
      'Best picture to send',
      words: 'camera webcam quality resolution 1080p 720p',
      from: From.next,
    ),
    Setting(
      'Load cameras on mobile data',
      words: 'webcam cellular traffic video',
      on: On.phones,
      from: From.next,
    ),
    Setting(
      'Follow priority speakers',
      words: 'quieter ducking attenuation commander',
    ),
    Setting(
      'Quieter while a priority speaker talks',
      words: 'ducking attenuation volume',
    ),
    Setting('Soundboards', words: 'volume mute sounds others play'),
  ]),
  AppPage(
    soundboardPage,
    words: 'sounds effects clips jingles memes',
    on: On.computers,
    const [Setting('Add a sound', words: 'soundboard upload mp3 wav ogg')],
  ),
  AppPage(
    whispersPage,
    words: 'whisper secret private talk key',
    on: On.computers,
    const [
      Setting('Add a whisper', words: 'key people list'),
      Setting('Let people whisper to you', words: 'block refuse privacy allow'),
      Setting(
        'How loud whispers to you are',
        words: 'volume quieter louder mute',
      ),
      Setting(
        'Play a sound when someone starts to whisper',
        words: 'beep hear notification',
      ),
    ],
  ),
  AppPage(
    activityPage,
    words: 'games rich presence playing steam discord',
    on: On.computers,
    const [
      Setting(
        'Show others which game you play',
        words: 'activity status rich presence playing steam privacy',
      ),
      Setting(
        'Show what the game says too',
        words: 'rich presence discord party map details',
        under: 'Show others which game you play',
      ),
      Setting(
        'Pick the games to show',
        words: 'all games hide',
        under: 'Show others which game you play',
      ),
      Setting(
        'Add a game',
        words: 'program exe missing emulator',
        under: 'Show others which game you play',
      ),
    ],
  ),
  AppPage(streamsPage, words: 'watch video live screen', on: On.windows, const [
    Setting(
      'Decode streams on the graphics card',
      words:
          'gpu hardware acceleration processor cpu nvidia amd flicker '
          'colors performance slow',
    ),
  ]),
  AppPage(streamerPage, words: 'obs privacy hide twitch youtube', const [
    Setting(
      'When streamer mode is on',
      words: 'obs always never automatic',
      at: 'While I stream or share my screen',
    ),
    Setting(
      'Hide private details',
      words: 'address username invites personal information obs',
    ),
    Setting(
      'Hold back notifications',
      words: 'silence popups quiet obs streaming',
    ),
    Setting(
      'Still tell me about people going live',
      words: 'alerts follow notifications',
      from: From.later,
    ),
  ]),
  AppPage(
    controlPage,
    words: 'stream deck api scripts button box macro remote',
    on: On.computers,
    from: From.later,
    const [
      Setting(
        'Programs on this computer',
        words: 'stream deck scripts api automation command line plugin',
      ),
      Setting(
        'Add a program',
        words: 'stream deck key token',
        under: 'Programs on this computer',
      ),
    ],
  ),
  AppPage(lookPage, words: 'appearance theme design style ui skin', const [
    Setting(
      'Easier reading',
      words: 'dyslexia accessibility',
      from: From.later,
    ),
    Setting(
      'Space between letters, words and lines',
      words: 'dyslexia accessibility spacing reading',
      from: From.later,
    ),
    Setting(
      'Font',
      words: 'dyslexia opendyslexic typeface letters reading',
      from: From.later,
    ),
    Setting(
      'Where easier reading counts',
      words: 'dyslexia whole app messages only',
      at: 'Where',
      from: From.later,
    ),
    Setting(
      'Interface',
      words:
          'command line radio campfire game newspaper normal view skin '
          'starship arcade edge bar layout',
    ),
    Setting(
      'Theme',
      words: 'dark mode light mode night day colors contrast black white',
    ),
    Setting('Colors', words: 'colours accent custom palette background text'),
    Setting(
      'Backdrop',
      words: 'background wallpaper picture image scene behind messages',
    ),
    Setting(
      'Behind the messages',
      words: 'backdrop wallpaper picture image scene stars',
    ),
    Setting(
      'Use your own picture',
      words: 'background wallpaper image backdrop',
    ),
    Setting(
      'Side of the channel list',
      words: 'left right layout sidebar',
      at: 'Channel list',
    ),
    Setting('Spacing', words: 'compact cozy roomy density layout'),
    Setting('Corners', words: 'round square raised layout'),
    Setting(
      'Text size',
      words: 'font bigger larger smaller zoom scale accessibility',
    ),
    Setting(
      'Moving profile pictures',
      words: 'animation animated gif avatar stop motion accessibility',
    ),
    Setting('Show role colors', words: 'names colours people'),
    Setting('Show emoji and colors of channels', words: 'icons colours list'),
    Setting('Save theme', words: 'own custom'),
    Setting('Share as a file', words: 'export theme save', on: On.computers),
    Setting('Import a file', words: 'theme load open'),
    Setting('Paste a theme', words: 'import text'),
    Setting(
      'Arrange the app',
      words: 'one hand thumb left right buttons of a call reach',
      on: On.phones,
      from: From.later,
    ),
  ]),
  AppPage(notificationsPage, words: 'alerts popups ping badge toast', const [
    Setting(
      'Notifications on this phone',
      words: 'push background battery android turn on off',
      on: On.phones,
    ),
    Setting(
      'Show names and text on the lock screen',
      words: 'privacy preview locked hide',
      under: 'Notifications on this phone',
      on: On.phones,
    ),
    Setting(
      'Do not disturb',
      words: 'dnd silence mute quiet pause turn off busy',
    ),
    Setting('Hide message text', words: 'privacy preview content'),
    Setting(
      'Show numbers on your home screen, not names',
      words: 'widget privacy',
      on: On.phones,
      from: From.later,
    ),
    Setting('Let people poke you', words: 'nudge attention popup block'),
    Setting(
      'Remind me of events',
      words: 'reminder calendar game night',
      from: From.later,
    ),
    Setting(
      'Mute all text channels',
      words: 'server silence everyone mentions messages',
      at: 'Mute all text channels in ',
    ),
    Setting(
      'Read messages to me',
      words: 'tts text to speech voice aloud speak screen reader',
      from: From.later,
    ),
    Setting(
      'Volume of the voice that reads',
      words: 'tts aloud loud',
      at: 'Volume',
      under: 'Read messages to me',
      from: From.later,
    ),
    Setting(
      'Speed of the voice that reads',
      words: 'tts aloud fast slow',
      at: 'Speed',
      under: 'Read messages to me',
      from: From.later,
    ),
    Setting(
      'Voice that reads to you',
      words: 'tts aloud language',
      at: 'Voice',
      under: 'Read messages to me',
      from: From.later,
    ),
    Setting(
      'Read private messages too',
      words: 'tts aloud dm',
      under: 'Read messages to me',
      from: From.later,
    ),
    Setting(
      'Channels to read',
      words: 'tts aloud pick',
      under: 'Read messages to me',
      from: From.later,
    ),
  ]),
  AppPage(
    hotkeysPage,
    words: 'keyboard shortcuts keybinds keys bindings',
    on: On.computers,
    [
      for (final action in HotkeyAction.values)
        Setting(
          action.title,
          words: 'hotkey keybind shortcut key ${_hotkeyWords[action] ?? ''}',
          on: On.computers,
          from: switch (action) {
            HotkeyAction.camera => From.next,
            HotkeyAction.hand || HotkeyAction.rest => From.later,
            _ => action.isLater ? From.later : From.now,
          },
        ),
      const Setting('Reset hotkeys', words: 'default keybinds shortcuts'),
    ],
  ),
  AppPage(
    filesPage,
    words: 'pictures images photos downloads uploads attachments',
    const [
      Setting(
        'Load pictures by themselves',
        words: 'images automatic preview data traffic download',
      ),
      Setting(
        'Read the words in pictures that I send',
        words: 'ocr text recognition search screenshots',
        on: On.computers,
        from: From.later,
      ),
      Setting(
        'Take details out of photos you send',
        words: 'exif metadata location gps privacy camera',
      ),
    ],
  ),
  // One of these three is there. The phone's is first, because its reason is the right one
  // where none is.
  AppPage(startPage, words: _startWords, const [_start]),
  AppPage(startAndWindowPage, words: _startWords, const [_start, ..._window]),
  AppPage(windowPage, words: 'tray title bar', _window),
  AppPage(
    updatesPage,
    words: 'version upgrade changelog about what is new',
    const [
      Setting('Check for updates', words: 'version new upgrade download'),
      Setting('Check when Null9 starts', words: 'automatic updates version'),
      Setting(
        'Get test versions',
        words: 'beta early nightly stable channel',
        on: On.computers,
      ),
      Setting(
        'Try what is coming in 0.5.0',
        words: 'beta experimental labs early features new',
      ),
      Setting(
        'Try what comes after 0.5.0',
        words: 'beta experimental labs early features new later',
      ),
      Setting('Open the feature list', words: 'roadmap ideas planned coming'),
      Setting(
        'Open the debug log',
        words: 'error crash problem bug report diagnose',
      ),
      Setting('Patch notes', words: 'changelog release new changes history'),
      Setting(
        'Licences of the parts in Null9',
        words: 'license open source credits',
      ),
    ],
  ),
];

const _startWords = 'launch autostart open boot';

const _start = Setting(
  'When Null9 starts, open',
  words: 'start channel join automatically launch first server usual',
  from: From.later,
);

const _window = [
  Setting(
    'Minimize to tray',
    words: 'taskbar hide icon clock background',
    on: On.computers,
  ),
  Setting(
    'Close to tray',
    words: 'quit exit x button keep running background icon clock',
    on: On.computers,
  ),
  Setting(
    "Use the system's title bar",
    words: 'window frame border decoration native',
    on: On.computers,
  ),
];

const _hotkeyWords = {
  HotkeyAction.talk: 'ptt microphone hold',
  HotkeyAction.mute: 'microphone toggle',
  HotkeyAction.deafen: 'headphones silence toggle',
  HotkeyAction.leave: 'hang up disconnect',
  HotkeyAction.camera: 'webcam video',
  HotkeyAction.rest: 'brb away break',
  HotkeyAction.search: 'find',
};
