import 'dart:math';
import 'dart:typed_data';

/// Samples a second.
const toneRate = 48000;

/// The sounds that say what just happened in the person's call.
///
/// They are worked out here, so there are no sound files with a licence of their own.
/// Closing falls in pitch and opening rises, and deafening has a note more. None is lower
/// than small laptop speakers can play well.
enum Tone {
  mute('Mute', [660, 440]),
  unmute('Unmute', [440, 660]),
  deafen('Deafen', [587, 440, 330]),
  undeafen('Undeafen', [330, 440, 587]),

  /// This person is in the call now. A note more than any other, so that nobody takes it
  /// for being heard again.
  join('You join', [392, 523, 659, 784], minVolume: 0),

  /// Someone else is. It falls and rises again, unlike the sounds about the microphone.
  arrive('Someone joins', [784, 587, 784], minVolume: 0),

  /// The same upside down.
  depart('Someone leaves', [587, 784, 587], minVolume: 0),

  /// Someone else raised a hand. Two high notes, the second one just above.
  hand('Raised hand', [880, 988], minVolume: 0),

  /// Someone knocks on the call. Two low taps on the same note.
  knock('Knock', [262, 262], minVolume: 0),

  /// Asks whether someone is still there. It knocks twice first, unlike all others.
  stillThere('Still there?', [523, 523, 659]),

  /// Someone asks whether everyone is ready. It asks twice, and stays up.
  readyCheck('Are you ready?', [587, 880, 587, 880], minVolume: 0),

  /// Everyone is. It dips first, and then goes higher than the question.
  everyoneReady('Everyone is ready', [880, 659, 880, 1319], minVolume: 0),

  /// A round of a timer is over, or all of it. It climbs a whole octave and stays there,
  /// and is the longest of all.
  timeUp('Time is up', [523, 784, 1047, 1047], minVolume: 0),

  /// The break between two rounds is over.
  breakOver('Break is over', [784, 523, 523, 784], minVolume: 0),

  /// A hotkey changed a counter. Someone in a game sees no number.
  counted('A hotkey counted', [659, 880], minVolume: 0),

  /// It did not, for example without a connection.
  notCounted('A hotkey did not count', [392, 330], minVolume: 0);

  const Tone(this.title, this._notes, {this.minVolume = 0.1});

  final String title;

  /// In hertz.
  final List<double> _notes;

  /// Muting and deafening are never silent by themselves. Someone who hears "mute" but not
  /// "unmute" would believe that they are muted. Those can only be turned off together.
  final double minVolume;

  static final _made = <(Tone, ToneStyle), Int16List>{};

  /// One channel of 16-bit samples. Made once, so that later presses don't wait for it.
  Int16List samples(ToneStyle style) =>
      _made[(this, style)] ??= _make(_notes, style).asUnmodifiableView();
}

/// Someone records the call. Three equal notes, unlike all the others. It is not a [Tone],
/// because nobody can choose another sound for it, turn it off or make it quieter.
Int16List recordingSound() =>
    _make(const [1100, 1100, 1100], ToneStyle.original);

/// Someone starts to whisper to this person.
Int16List whisperSound() => _make(const [1235, 1649], ToneStyle.original);

/// The person holds the key of a whisper, and nobody hears them.
Int16List nobodyHearsSound() => _make(const [294, 294], ToneStyle.retro);

/// Dice fall. Uneven notes, unlike the others.
Int16List diceSound() =>
    _make(const [1175, 988, 1319, 880, 1047], ToneStyle.mallet);

/// It is this person's turn at the table.
Int16List yourTurnSound() => _make(const [659, 988], ToneStyle.mallet);

Int16List _make(List<double> notes, ToneStyle style) {
  final spacing = (style.spacing * toneRate).round();
  final sound = Float64List(
    spacing * (notes.length - 1) + (style.ring * toneRate).round(),
  );
  for (final (i, note) in notes.indexed) {
    final isLast = i == notes.length - 1;
    style._strike(
      sound,
      start: spacing * i,
      pitch: note * style.pitch,
      held: isLast ? sound.length : spacing,
    );
  }
  _addRoom(sound, style.room);
  _fadeOut(sound, style.ring / 2);
  final strength = style.loudness / _loudestMoment(sound);
  return Int16List.fromList([
    for (final value in sound) (value * strength * 32767).round(),
  ]);
}

/// One of the tones that a struck note is made of.
typedef Partial = ({
  /// How many times higher than the note.
  double times,
  double strength,

  /// In seconds, until about a third is left.
  double fade,
});

/// How the built-in sounds are played. Each keeps the notes of the [Tone], so closing always
/// falls and opening always rises.
enum ToneStyle {
  /// Like an electric piano that is played gently.
  original(
    'Original',
    spacing: 0.11,
    ring: 0.5,
    attack: 0.014,
    pitch: 0.8,
    room: 0.3,
    loudness: 0.21,
    partials: [
      (times: 1, strength: 1, fade: 0.17),
      (times: 1.004, strength: 0.6, fade: 0.17),
      (times: 2, strength: 0.28, fade: 0.1),
      (times: 3, strength: 0.1, fade: 0.05),
      (times: 4, strength: 0.04, fade: 0.03),
    ],
  ),

  /// A soft mallet on wood: the high parts are gone almost at once, and the note rings on.
  mallet(
    'Mallet',
    spacing: 0.085,
    ring: 0.42,
    attack: 0.003,
    knock: 0.05,
    room: 0.22,
    loudness: 0.225,
    partials: [
      (times: 1, strength: 1, fade: 0.11),
      (times: 1.003, strength: 0.5, fade: 0.14),
      (times: 2, strength: 0.22, fade: 0.07),
      (times: 3.93, strength: 0.2, fade: 0.03),
      (times: 9.2, strength: 0.05, fade: 0.009),
    ],
  ),

  /// The parts of a metal bar, which are no whole multiples of its note.
  bells(
    'Bells',
    spacing: 0.1,
    ring: 0.6,
    attack: 0.0015,
    pitch: 2,
    room: 0.3,
    loudness: 0.12,
    partials: [
      (times: 1, strength: 1, fade: 0.2),
      (times: 1.002, strength: 0.5, fade: 0.24),
      (times: 2.76, strength: 0.3, fade: 0.08),
      (times: 5.4, strength: 0.12, fade: 0.03),
    ],
  ),

  /// An old game console, which has only the odd multiples.
  retro(
    'Retro',
    spacing: 0.06,
    ring: 0.2,
    attack: 0.001,
    room: 0.08,
    loudness: 0.17,
    partials: [
      (times: 1, strength: 1, fade: 0.06),
      (times: 3, strength: 0.33, fade: 0.06),
      (times: 5, strength: 0.2, fade: 0.05),
      (times: 7, strength: 0.14, fade: 0.04),
    ],
  );

  const ToneStyle(
    this.title, {
    required this.spacing,
    required this.ring,
    required this.attack,
    required this.room,
    required this.loudness,
    required this.partials,
    this.pitch = 1,
    this.knock = 0,
  });

  final String title;

  /// From the start of one note to the next, in seconds. Each rings on for a moment under
  /// the next.
  final double spacing;

  /// How long the last note sounds, in seconds.
  final double ring;

  /// How long a note takes to swell, in seconds, so that nothing clicks.
  final double attack;

  /// How many times higher than the notes of the [Tone].
  final double pitch;

  /// How much of the mallet itself is heard.
  final double knock;

  /// How much of the room is heard.
  final double room;

  /// Of the loudest 50 ms, where 1 is the most there can be. High notes sound louder, so
  /// this makes the styles sound alike.
  final double loudness;

  final List<Partial> partials;

  /// Adds a note to [sound]. After [held] samples it is damped, so that the end of the sound
  /// belongs to the last note and it is clear whether it rose or fell.
  void _strike(
    Float64List sound, {
    required int start,
    required double pitch,
    required int held,
  }) {
    final swell = attack * toneRate;
    double swollen(int i) => i < swell
        ? 0.5 - 0.5 * cos(pi * i / swell)
        : i > held
        ? exp((held - i) / (0.045 * toneRate))
        : 1;
    for (final partial in partials) {
      final step = 2 * pi * pitch * partial.times / toneRate;
      final left = exp(-1 / (partial.fade * toneRate));
      // Each sample of a fading sine follows from the two before it.
      final next = 2 * cos(step) * left;
      var before = -sin(step) / left;
      var now = 0.0;
      for (var i = 0; start + i < sound.length; i++) {
        sound[start + i] += now * swollen(i) * partial.strength;
        (before, now) = (now, next * now - left * left * before);
      }
    }
    if (knock == 0) return;
    // The same noise each time, so that a sound never changes.
    final noise = Random(9);
    var dull = 0.0;
    for (var i = 0; i < 0.03 * toneRate && start + i < sound.length; i++) {
      dull += (noise.nextDouble() * 2 - 1 - dull) * 0.25;
      sound[start + i] += dull * knock * 4 * swollen(i) * exp(-i / 250);
    }
  }
}

/// Adds what the walls of a small room send back.
void _addRoom(Float64List sound, double amount) {
  final dry = Float64List.fromList(sound);
  // In samples. They share no factor, so that the echoes don't pile up into a pitch.
  for (final delay in const [1433, 1601, 1867, 2053]) {
    final line = Float64List(delay);
    var dull = 0.0;
    for (var i = 0; i < sound.length; i++) {
      final echo = line[i % delay];
      // Walls swallow the high parts first.
      dull += (echo - dull) * 0.45;
      line[i % delay] = dry[i] + dull * 0.72;
      sound[i] += echo * amount / 2;
    }
  }
}

/// Ends [sound] in silence over its last [seconds].
void _fadeOut(Float64List sound, double seconds) {
  final length = (seconds * toneRate).round();
  for (var i = 0; i < length; i++) {
    sound[sound.length - 1 - i] *= 0.5 - 0.5 * cos(pi * i / length);
  }
}

/// How loud the loudest 50 ms are, as a root mean square.
double _loudestMoment(Float64List sound) {
  const length = toneRate ~/ 20;
  var sum = 0.0;
  var most = 0.0;
  for (var i = 0; i < sound.length; i++) {
    sum += sound[i] * sound[i];
    if (i >= length) sum -= sound[i - length] * sound[i - length];
    most = max(most, sum);
  }
  return sqrt(most / length);
}
