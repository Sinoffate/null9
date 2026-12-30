import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../state/session.dart';

/// One of the sixty. It says [on] and [off] in the book of grudges, and does nothing to a call
/// or a message.
class GrimSwitch {
  const GrimSwitch(this.name, this.on, [this._off]);

  final String name;
  final String on;
  final String? _off;

  String get off =>
      _off ??
      '$name ${const ['sleeps again', 'is denied', 'returns to the dark'][name.length % 3]}.';
}

const grimSwitches = [
  GrimSwitch(
    'Crows',
    'The crows are awake.',
    'The crows went home. They will remember.',
  ),
  GrimSwitch('Fog', 'The fog rolls in.', 'The fog has other plans.'),
  GrimSwitch('Gravity', 'Gravity is restored.', 'Gravity has lapsed. Hold on.'),
  GrimSwitch('Red moon', 'The moon is red.', 'The moon is a normal moon.'),
  GrimSwitch('Doom', 'Doom: rising.', 'Doom: contained.'),
  GrimSwitch('Big skulls', 'The skulls swell.', 'The skulls shrink.'),
  GrimSwitch(
    'Bat text',
    'The scripture is now for bats.',
    'The scripture is now for people.',
  ),
  GrimSwitch('Heresy', 'The scripture is in the old hand.', 'Heresy forgiven.'),
  GrimSwitch('Eyes', 'It sees you.', 'It looks away.'),
  GrimSwitch('Embers', 'The embers rise.', 'The embers rest.'),
  GrimSwitch('Cogs', 'The cogs scream.', 'The cogs merely grumble.'),
  GrimSwitch('Sabotage', 'You did this. On purpose.', 'You did this again.'),
  GrimSwitch(
    'Blessing',
    'Blessed. Nothing else will break.',
    'The blessing has worn off.',
  ),
  GrimSwitch('Soup', 'The soup is black.', 'The soup is gone. Nobody ate it.'),
  GrimSwitch('Dirge', 'A dirge in D minor. The only key.'),
  GrimSwitch('Woe', 'Woe.'),
  GrimSwitch('More woe', 'Woe, but wider.'),
  GrimSwitch('Gloom', 'Gloom at full pressure.'),
  GrimSwitch('Bones', 'The bones are load bearing.'),
  GrimSwitch('Ash', 'Ash falls. Mind your keyboard.'),
  GrimSwitch('Tithe', 'One skull has been tithed.'),
  GrimSwitch('Oil', 'The hinges are blessed.'),
  GrimSwitch('Rust', 'The rust is older than the ping.'),
  GrimSwitch('Bell', 'It tolls. Nobody asked.'),
  GrimSwitch('Wrath', 'Wrath is warming up.'),
  GrimSwitch('Mercy', 'Mercy is out of stock.'),
  GrimSwitch('Toast', 'Burnt toast. As foretold.'),
  GrimSwitch('Lid', 'The lid is on. It knocks.'),
  GrimSwitch('Moth', 'There is a moth. It judges.'),
  GrimSwitch('Plague', 'Only a small plague.'),
  GrimSwitch('Tuesday', 'It is Tuesday. It was always Tuesday.'),
  GrimSwitch('Scythe', 'Sharpened.'),
  GrimSwitch('Candle', 'There are never enough candles.'),
  GrimSwitch('Relic', 'Behold: a USB 2 cable.'),
  GrimSwitch('Curse', 'You are cursed. Mildly.'),
  GrimSwitch('Uncurse', 'That made it worse.'),
  GrimSwitch('Hymn', 'The choir begs you to stop.'),
  GrimSwitch('Incense', 'Smells of old router.'),
  GrimSwitch('Pit', 'The pit says hello.'),
  GrimSwitch('Spikes', 'More spikes.'),
  GrimSwitch('Spikes 2', 'Even more spikes.'),
  GrimSwitch('Duck', 'The duck hears your confession.'),
  GrimSwitch('Chains', 'Rattled.'),
  GrimSwitch('Siege', 'The siege begins after lunch.'),
  GrimSwitch('Fate', 'Fate is sealed. Bring a knife.'),
  GrimSwitch('Void', 'The void has nothing to add.'),
  GrimSwitch('Grave', 'Somebody dug this for you.'),
  GrimSwitch('Gravy', 'Black gravy. Do not ask.'),
  GrimSwitch('Oath IX', 'You swore something. Too late to read it.'),
  GrimSwitch('Zeal', 'Too much zeal.'),
  GrimSwitch('Rats', 'The rats have formed a guild.'),
  GrimSwitch('Omen', 'A bad one.'),
  GrimSwitch('Sorrow', 'Now in stereo.'),
  GrimSwitch('Hex', 'Hexed in base sixteen.'),
  GrimSwitch('Lament', 'Forty lost socks, all named.'),
  GrimSwitch('Crypt', 'Dry, quiet, two bedrooms.'),
  GrimSwitch('Anvil', 'Heavy.'),
  GrimSwitch('Hunger', 'It hungers. Feed it a sandwich.'),
  GrimSwitch('Hat', 'A very tall hat.'),
  GrimSwitch('???', 'Nobody who knew is still alive.'),
];

/// The parts that break. Only toys do: never the choir, the messages, the omens, the plain
/// buttons or a warning.
enum GrimModule {
  organ(
    'Organ choked',
    'Teach the organ its tune',
    'Watch the pipes, then press them in the same order.',
  ),
  rite(
    'Wheel seized',
    'Reconnect the blood pipes',
    'Press a pipe to turn it. Get the blood from one side to the other.',
  ),
  sending(
    'Cannon full of rats',
    'Rats in the cannon',
    'Bonk six rats. Do not bonk the duck.',
  ),
  gauges(
    'Pressure rising',
    'Bleed the pressure',
    'Turn the valve while the needle is over the green stripes. Three times.',
  ),
  switches(
    'Fuse box burnt',
    'Rewire the fuse box',
    'Pick a cord, then the socket with the same sign.',
  );

  const GrimModule(this.trouble, this.repair, this.how);

  final String trouble;
  final String repair;
  final String how;
}

/// How the toys of the Grim Engine stand. None of it is saved, sent anywhere or able to change
/// the call, so it knows nothing about one.
class GrimState extends ChangeNotifier {
  GrimState();

  static final _kept = Expando<GrimState>();

  /// It lasts while a normal page is open in place of the engine, and until the app closes or
  /// the person signs out.
  static GrimState of(Session session) => _kept[session] ??= GrimState();

  final _on = {'Gravity', 'Embers'};
  bool isOn(String name) => _on.contains(name);

  int _said = 0;

  /// What the engine is owed. It only ever grows.
  int get skulls => 9041 + _said;

  /// The newest first.
  List<String> get lines => _lines;
  List<String> _lines = const [
    'The engine is awake. It would rather not be.',
    'Nine candles were lit by somebody unpaid.',
    'The duck has taken its seat.',
  ];

  void say(String line) {
    _said++;
    _lines = [line, ..._lines.take(2)];
    notifyListeners();
  }

  void flick(GrimSwitch one) {
    final isOn = _on.add(one.name);
    if (!isOn) _on.remove(one.name);
    say(isOn ? one.on : one.off);
    if (one.name == 'Sabotage') _breakOne();
  }

  static const firstTrouble = Duration(minutes: 3);
  static const nextTrouble = Duration(minutes: 5);
  static const _mostByItself = 3;

  final _random = Random();

  /// The parts that are on screen, by what shows them. A small window has fewer.
  final shown = <Object, GrimModule>{};
  Set<GrimModule> get broken => _broken;
  final _broken = <GrimModule>{};
  final _patches = <GrimModule, int>{};

  /// How often a part was mended.
  int patchesOn(GrimModule module) => _patches[module] ?? 0;

  Duration _untilTrouble = firstTrouble;

  /// Only while the person has the engine in front of them.
  void passTime(Duration time) {
    _untilTrouble -= time;
    if (_untilTrouble > Duration.zero) return;
    _untilTrouble = nextTrouble;
    wearDown();
  }

  List<GrimModule> get _whole =>
      shown.values.toSet().difference(_broken).toList();

  void wearDown() {
    if (isOn('Blessing') || _broken.length >= _mostByItself) return;
    if (_whole.isNotEmpty) _breakOne();
  }

  void _breakOne() {
    final whole = _whole;
    if (whole.isEmpty) return say('There is nothing left to break.');
    final module = whole[_random.nextInt(whole.length)];
    _broken.add(module);
    say('${module.trouble}. Something has broken.');
  }

  void mend(GrimModule module) {
    if (!_broken.remove(module)) return;
    _patches[module] = patchesOn(module) + 1;
    say('Mended with tape and spite.');
  }

  final _snuffed = <int>{};
  int get snuffed => _snuffed.length;
  bool isLit(int candle) => !_snuffed.contains(candle);

  /// How much of the light is gone. Never more than half, or nobody could read.
  double get darkness => min(0.5, snuffed * 0.03);

  void snuffOrLight(int candle) {
    final isOut = _snuffed.add(candle);
    if (!isOut) _snuffed.remove(candle);
    say(isOut ? 'A candle dies. The dark leans closer.' : 'A candle returns.');
  }

  /// The voice channel that the wheel points at. Null before anyone turned it.
  String? get destination => _destination;
  String? _destination;
  bool _isSigned = false, _isSealed = false;

  /// A writ is good for one channel only, because the wheel can turn by itself when a channel
  /// goes away.
  bool isSignedFor(String channelId) => _isSigned && channelId == _destination;
  bool isSealedFor(String channelId) => _isSealed && channelId == _destination;
  bool isReadyFor(String channelId) =>
      isSignedFor(channelId) && isSealedFor(channelId);

  bool get isSigned => _isSigned;
  bool get isSealed => _isSealed;

  void _pointAt(String channelId) {
    if (channelId == _destination) return;
    _destination = channelId;
    _isSigned = _isSealed = false;
  }

  void turnWheelTo(String channelId) {
    _pointAt(channelId);
    say('The wheel groans.');
  }

  void signFor(String channelId) {
    _pointAt(channelId);
    _isSigned = true;
    say('Signed in blood. It was ketchup.');
  }

  void sealFor(String channelId) {
    _pointAt(channelId);
    _isSealed = true;
    say('Sealed, with mild regret.');
  }

  /// Whether the femur moved. What that does is up to who pulls.
  bool pullFor(String channelId) {
    if (!isReadyFor(channelId)) {
      say(
        isSignedFor(channelId)
            ? 'The writ has no seal. The femur is offended.'
            : 'The femur will not move without Writ IX.',
      );
      return false;
    }
    _isSigned = _isSealed = false;
    notifyListeners();
    return true;
  }

  /// The organ key that was pressed last.
  int? get organKey => _organKey;
  int? _organKey;
  static const organKeys = [
    'C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B', 'IX', //
  ];

  void playOrgan(int key) {
    _organKey = key;
    final name = organKeys[key];
    say(
      name == 'IX'
          ? 'That note is not meant for the living.'
          : 'The organ mimes $name, sadly.',
    );
  }

  /// How many of the two covers of the large button are off.
  int get coversOff => _coversOff;
  int _coversOff = 0;

  void liftCover() {
    _coversOff++;
    say(
      _coversOff == 1
          ? 'The grate is lifted. Bold.'
          : 'The chain is broken. Bolder.',
    );
  }

  void closeCovers() {
    _coversOff = 0;
    say('The unmaking is cancelled. The duck weeps with relief.');
  }

  /// The normal view follows. The engine is whole again when someone comes back.
  void unmake() => _coversOff = 0;
}
