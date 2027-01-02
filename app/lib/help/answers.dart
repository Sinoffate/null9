import '../finding/finder.dart';
import '../finding/setting.dart';
import '../permissions/navigation.dart';
import '../screens/settings_view.dart';

/// Where a button of an answer leads.
sealed class HelpWay {
  const HelpWay();
}

/// To a setting of Null9.
class ToSetting extends HelpWay {
  const ToSetting(this.page, this.setting);

  /// The page with [setting]. A getter, because the page itself can't be a constant.
  final SettingsPage Function() page;

  /// Its name in the search.
  final String setting;
}

/// To a part of the settings of the open server, for who may open it.
class ToServerPart extends HelpWay {
  const ToServerPart(this.place);

  final ServerPlace place;
}

/// To a long guide, in the browser.
class ToGuide extends HelpWay {
  const ToGuide(this.path);

  /// In the folder `docs`, with the heading after a #.
  final String path;

  Uri get address =>
      Uri.parse('https://github.com/Sinoffate/null9/blob/main/docs/$path');
}

/// To something that stands elsewhere in the app.
enum HelpPlace { addServer, share, streams, search }

class ToPlace extends HelpWay {
  const ToPlace(this.place);

  final HelpPlace place;
}

class HelpButton {
  const HelpButton(this.text, this.way);

  final String text;
  final HelpWay way;
}

/// What the app knows about an answer. Its words stand in `help/`, under the same title.
class HelpAnswer extends Findable {
  const HelpAnswer(
    super.name, {
    super.words,
    this.on = On.everything,
    this.from = From.now,
    this.buttons = const [],
    this.closeTo = const [],
    this.needs = const {},
    this.isForHost = false,
    this.isFirst = false,
  });

  final On on;
  final From from;

  /// The first one that is there is the yellow one.
  final List<HelpButton> buttons;

  /// The titles of up to three others.
  final List<String> closeTo;

  /// The permissions of which one is enough for what it is about. Empty if anyone may.
  final Set<String> needs;

  /// Whether it is about the machine that the server runs on.
  final bool isForHost;

  /// Whether it is one of the first that someone sees before they are signed in.
  final bool isFirst;
}

class HelpGroup {
  const HelpGroup(this.title, this.file, this.answers);

  final String title;

  /// In `help/`.
  final String file;
  final List<HelpAnswer> answers;

  /// Those that fit this device and what the person sees of Null9.
  List<HelpAnswer> here({bool triesNext = false, bool triesLater = false}) => [
    for (final answer in answers)
      if (answer.on.isHere &&
          switch (answer.from) {
            From.now => true,
            From.next => triesNext,
            From.later => triesLater,
          })
        answer,
  ];
}

SettingsPage _sound() => soundPage;
SettingsPage _look() => lookPage;
SettingsPage _account() => accountPage;
SettingsPage _hotkeys() => hotkeysPage;
SettingsPage _verified() => verifiedPage;
SettingsPage _streams() => streamsPage;
SettingsPage _streamer() => streamerPage;
SettingsPage _files() => filesPage;
SettingsPage _notifications() => notificationsPage;
SettingsPage _updates() => updatesPage;

const _test = HelpButton(
  'Test my microphone',
  ToSetting(_sound, 'Test my microphone'),
);
const _noise = HelpButton(
  'Background noise',
  ToSetting(_sound, 'Background noise'),
);
const _speaker = HelpButton('Choose a speaker', ToSetting(_sound, 'Speaker'));
const _talkKey = HelpButton('Hotkeys', ToSetting(_hotkeys, 'Push to talk'));

/// The answer with this title.
HelpAnswer helpAnswer(String title) =>
    [for (final group in helpGroups) ...group.answers]
        .firstWhere((one) => one.name == title);

/// The one that holds [answer].
HelpGroup groupOf(HelpAnswer answer) =>
    helpGroups.firstWhere((group) => group.answers.contains(answer));

/// Every answer, in the order in which its group shows it. Their words are in `help/`.
///
/// Tests fail if one of the two is missing, if a button leads nowhere, or if an answer names a
/// button that is not in the app.
const helpGroups = [
  HelpGroup('Starting', 'starting.md', [
    HelpAnswer(
      "My invite isn't accepted",
      words: 'code link expired invalid join not working used up',
      buttons: [HelpButton('Add a server', ToPlace(HelpPlace.addServer))],
      closeTo: ["The server doesn't answer", 'Join a second server'],
      isFirst: true,
    ),
    HelpAnswer(
      "The server doesn't answer",
      words: "offline down connection can't reach connect internet timeout",
      closeTo: [
        "My invite isn't accepted",
        'Nobody outside my home can connect',
      ],
      isFirst: true,
    ),
    HelpAnswer(
      'I forgot my password',
      words: 'reset lost login sign in email change new',
      closeTo: [
        'I lost my authenticator app or security key',
        'Someone forgot their password',
      ],
      isFirst: true,
    ),
    HelpAnswer(
      'I lost my authenticator app or security key',
      words: '2fa two factor totp code recovery codes yubikey smart card phone',
      buttons: [
        HelpButton(
          'Two-factor sign-in',
          ToSetting(_account, 'Two-factor sign-in (2FA)'),
        ),
      ],
      closeTo: ['I forgot my password'],
    ),
    HelpAnswer(
      'Windows says Null9 is dangerous',
      words: 'smartscreen virus antivirus defender protected unknown publisher',
      on: On.windows,
      buttons: [
        HelpButton(
          'Check my download',
          ToGuide('installing.md#check-your-first-download'),
        ),
      ],
      closeTo: ['My talk key does nothing in a game'],
      isFirst: true,
    ),
    HelpAnswer(
      "Android doesn't install an update",
      words: 'apk unknown apps blocked version upgrade',
      on: On.phones,
      buttons: [
        HelpButton(
          'Check for updates',
          ToSetting(_updates, 'Check for updates'),
        ),
      ],
      isFirst: true,
    ),
    HelpAnswer(
      'Null9 asks for my password at each start',
      words: 'keyring wallet signed out forgets login remember secret store',
      on: On.linux,
      closeTo: ['I forgot my password'],
      isFirst: true,
    ),
    HelpAnswer(
      'Use my account on another device',
      words: 'phone computer second sync move laptop',
      closeTo: ['Join a second server', 'My phone shows no notifications'],
    ),
    HelpAnswer(
      'Join a second server',
      words: 'another more add switch several invite',
      buttons: [HelpButton('Add a server', ToPlace(HelpPlace.addServer))],
      closeTo: ["My invite isn't accepted", 'Set up a server of our own'],
    ),
    HelpAnswer(
      'The text is too small',
      words: 'font bigger larger zoom read eyes accessibility size',
      buttons: [HelpButton('Text size', ToSetting(_look, 'Text size'))],
    ),
  ]),
  HelpGroup('Talking', 'talking.md', [
    HelpAnswer(
      'Nobody hears me',
      words:
          "can't hear microphone mic muted silent not working no sound speak "
          'others',
      buttons: [_test, _talkKey],
      closeTo: [
        'My voice cuts out',
        'Windows blocks my microphone',
        'Android blocks my microphone',
      ],
    ),
    HelpAnswer(
      'I hear nobody',
      words:
          "can't hear no sound speaker headphones silent deafened audio others "
          'anyone',
      buttons: [_speaker],
      closeTo: [
        'My headphones are not in the list',
        'Someone is too quiet or too loud',
      ],
    ),
    HelpAnswer(
      'Others hear themselves',
      words: 'echo feedback loop speakers double',
      buttons: [_noise],
      closeTo: ['My voice cuts out', 'Nobody hears the sound of my share'],
    ),
    HelpAnswer(
      'My voice cuts out',
      words: 'choppy robot lag breaks up bad quality stutter crackle words',
      buttons: [
        HelpButton(
          'Open my microphone',
          ToSetting(_sound, 'Open my microphone'),
        ),
        _noise,
      ],
      closeTo: ['Nobody hears me', 'Others hear themselves'],
    ),
    HelpAnswer(
      'My talk key does nothing in a game',
      words: 'push to talk ptt hotkey keybind administrator wayland fullscreen',
      on: On.computers,
      buttons: [_talkKey],
      closeTo: ['Nobody hears me', 'Talk in a second app at the same time'],
    ),
    HelpAnswer(
      'Someone is too quiet or too loud',
      words: 'volume person louder quieter loudness',
      buttons: [
        HelpButton('Even out voices', ToSetting(_sound, 'Even out voices')),
      ],
      closeTo: ['I hear nobody', 'Others hear themselves'],
    ),
    HelpAnswer(
      'What "Encrypted" means',
      words: 'encryption security privacy listen spy host secure safe verify',
      buttons: [HelpButton('Verified people', ToSetting(_verified, ''))],
    ),
    HelpAnswer(
      'My headphones are not in the list',
      words: 'headset bluetooth device speaker missing earbuds usb',
      buttons: [_speaker],
      closeTo: ['I hear nobody', 'Nobody hears me'],
    ),
    HelpAnswer(
      'Talk in a second app at the same time',
      words: 'discord teamspeak two programs both microphone together',
      on: On.computers,
      buttons: [HelpButton('Hotkeys', ToSetting(_hotkeys, 'Mute or unmute'))],
      closeTo: ['Nobody hears me', 'My talk key does nothing in a game'],
    ),
    HelpAnswer(
      'Windows blocks my microphone',
      words: 'permission privacy allow access mic denied nobody hears',
      on: On.windows,
      buttons: [_test],
      closeTo: ['Nobody hears me'],
    ),
    HelpAnswer(
      'Android blocks my microphone',
      words: 'permission privacy allow access mic denied nobody hears',
      on: On.phones,
      buttons: [_test],
      closeTo: ['Nobody hears me'],
    ),
  ]),
  HelpGroup('Sharing and streaming', 'sharing.md', [
    HelpAnswer(
      'Share my screen',
      words: 'show window present screenshare game stream start',
      on: On.computers,
      buttons: [HelpButton('Share a screen', ToPlace(HelpPlace.share))],
      closeTo: [
        'Show my screen without talking',
        'My share is black',
        'Nobody hears the sound of my share',
      ],
    ),
    HelpAnswer(
      'My share is black',
      words: 'screen dark nothing empty game fullscreen picture netflix',
      on: On.computers,
      closeTo: ['Share my screen', 'My share stutters or looks blurry'],
    ),
    HelpAnswer(
      'Nobody hears the sound of my share',
      words: 'audio game music video silent stream no',
      on: On.computers,
      buttons: [HelpButton('Share a screen', ToPlace(HelpPlace.share))],
      closeTo: ['Share my screen', 'Others hear themselves'],
    ),
    HelpAnswer(
      'My share stutters or looks blurry',
      words: 'lag fps frames quality slow pixelated laggy bitrate stream',
      on: On.computers,
      closeTo: ['A stream I watch stutters', 'My share is black'],
    ),
    HelpAnswer(
      'A stream I watch stutters',
      words: 'lag fps frames quality slow laggy freezes flicker watching',
      buttons: [
        HelpButton(
          'Decode on the graphics card',
          ToSetting(_streams, 'Decode streams on the graphics card'),
        ),
      ],
      closeTo: ['My share stutters or looks blurry'],
    ),
    HelpAnswer(
      'Show my screen without talking',
      words: 'stream start broadcast live go screen viewers',
      on: On.computers,
      buttons: [HelpButton('Streams', ToPlace(HelpPlace.streams))],
      closeTo: ['Share my screen', 'Stream from OBS'],
    ),
    HelpAnswer(
      'Watch without joining the call',
      words: 'stream viewer share silent screen see',
      buttons: [HelpButton('Streams', ToPlace(HelpPlace.streams))],
      closeTo: [
        'A stream I watch stutters',
        'Put a stream on my second monitor',
      ],
    ),
    HelpAnswer(
      'Stream from OBS',
      words: 'whip open broadcaster scene token software',
      on: On.computers,
      buttons: [HelpButton('Share a screen', ToPlace(HelpPlace.share))],
      closeTo: [
        'Show my screen without talking',
        'Hide private things while I stream',
      ],
    ),
    HelpAnswer(
      'Hide private things while I stream',
      words: 'streamer mode address invite notifications twitch youtube leak',
      buttons: [
        HelpButton(
          'Streamer mode',
          ToSetting(_streamer, 'When streamer mode is on'),
        ),
      ],
      closeTo: ['Stream from OBS', 'I get too many notifications'],
    ),
    HelpAnswer(
      'Put a stream on my second monitor',
      words: 'window pop out screen full fullscreen detach',
      on: On.computers,
      closeTo: ['Watch without joining the call', 'A stream I watch stutters'],
    ),
  ]),
  HelpGroup('Writing', 'writing.md', [
    HelpAnswer(
      'Make text bold, or write code',
      words: 'markdown format formatting italic list quote block link',
      closeTo: ['Change or delete a message'],
    ),
    HelpAnswer(
      'Change or delete a message',
      words: 'edit remove undo typo erase mistake',
      closeTo: ['Answer one message'],
    ),
    HelpAnswer(
      'Answer one message',
      words: 'reply thread respond quote',
      closeTo: ["Get someone's attention", 'Find an old message'],
    ),
    HelpAnswer(
      "Get someone's attention",
      words: 'mention ping at poke notify name call',
      closeTo: ['Answer one message', 'I get no notifications'],
    ),
    HelpAnswer(
      'Send a picture or a file',
      words: 'upload image photo attach attachment video document',
      buttons: [
        HelpButton(
          'Details in photos',
          ToSetting(_files, 'Take details out of photos you send'),
        ),
      ],
    ),
    HelpAnswer(
      'Find an old message',
      words: 'search history look for earlier where',
      buttons: [HelpButton('Search', ToPlace(HelpPlace.search))],
    ),
    HelpAnswer(
      'I get too many notifications',
      words: 'mute silence quiet disturb annoying spam popups turn off channel',
      buttons: [
        HelpButton(
          'Do not disturb',
          ToSetting(_notifications, 'Do not disturb'),
        ),
      ],
      closeTo: ['I get no notifications'],
    ),
    HelpAnswer(
      'I get no notifications',
      words: 'missing silent mention popup not shown alerts',
      buttons: [
        HelpButton(
          'Notifications',
          ToSetting(_notifications, 'Do not disturb'),
        ),
      ],
      closeTo: [
        'My phone shows no notifications',
        'I get too many notifications',
      ],
    ),
    HelpAnswer(
      'My phone shows no notifications',
      words: 'android push background battery closed missing',
      on: On.phones,
      buttons: [
        HelpButton(
          'Notifications on this phone',
          ToSetting(_notifications, 'Notifications on this phone'),
        ),
      ],
      closeTo: ['I get no notifications'],
    ),
    HelpAnswer(
      'Add our own emoji',
      words: 'emote custom picture smiley upload',
      needs: {'manage_emoji'},
      buttons: [HelpButton('Emoji and GIFs', ToServerPart(EmojiPlace()))],
    ),
  ]),
  HelpGroup('Running a server', 'server.md', [
    HelpAnswer(
      'Invite people',
      words: 'friends code link join add members',
      needs: {'create_invites'},
      buttons: [HelpButton('Invites', ToServerPart(InvitesPlace()))],
      closeTo: ["My invite isn't accepted", 'Give someone a role'],
    ),
    HelpAnswer(
      'Make a channel that only some can see',
      words: 'private hidden secret locked permissions new group',
      needs: {'make_channels', 'manage_channels'},
      buttons: [
        HelpButton('Channel permissions', ToServerPart(ChannelsPlace())),
      ],
      closeTo: ['Give someone a role'],
    ),
    HelpAnswer(
      'Give someone a role',
      words: 'permission admin moderator rank rights assign',
      needs: {'give_roles', 'manage_roles'},
      buttons: [HelpButton('People', ToServerPart(PeoplePlace()))],
      closeTo: ['Make a channel that only some can see', 'Someone misbehaves'],
    ),
    HelpAnswer(
      'Someone misbehaves',
      words: 'ban kick timeout mute moderate report abuse remove spam',
      needs: {'time_out_members', 'kick_members', 'ban_members'},
      buttons: [
        HelpButton('People', ToServerPart(PeoplePlace())),
        HelpButton('Log', ToServerPart(LogPlace())),
      ],
      closeTo: ['Give someone a role'],
    ),
    HelpAnswer(
      'Set up a server of our own',
      words: 'host self hosting docker install machine linux create start',
      buttons: [HelpButton('Read the whole guide', ToGuide('first-server.md'))],
      closeTo: ['Nobody outside my home can connect', 'Update the server'],
    ),
    HelpAnswer(
      'Nobody outside my home can connect',
      words: 'ports router forward firewall domain reach host ip address',
      isForHost: true,
      buttons: [
        HelpButton(
          'The list of ports',
          ToGuide('self-hosting.md#what-you-need'),
        ),
      ],
      closeTo: ["The server doesn't answer", 'Set up a server of our own'],
    ),
    HelpAnswer(
      'Someone forgot their password',
      words: 'reset set new account member login command host',
      isForHost: true,
      buttons: [
        HelpButton(
          'Show the command',
          ToGuide('self-hosting.md#look-after-it'),
        ),
      ],
      closeTo: ['I forgot my password'],
    ),
    HelpAnswer(
      'Update the server',
      words: 'upgrade version new docker host old needs',
      isForHost: true,
      buttons: [
        HelpButton('Updates', ToServerPart(UpdatesPlace())),
        HelpButton('Read the whole guide', ToGuide('self-hosting.md#update')),
      ],
      closeTo: ['Set up a server of our own'],
    ),
  ]),
];
