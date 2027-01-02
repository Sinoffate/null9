import 'package:flutter_test/flutter_test.dart';
import 'package:null9/watch_together/youtube_follower.dart';

const _film = 'dQw4w9WgXcQ';

/// Does what YouTube's player would.
class _Player {
  _Player({this.startsAlone = true}) {
    follower = YoutubeFollower(where: () => want, say: _do, time: () => time);
  }

  final bool startsAlone;
  late final YoutubeFollower follower;
  DateTime time = DateTime.utc(2027);
  final log = <String>[];

  bool isWanted = true;
  bool isWantedToPlay = true;
  int revision = 1;
  Duration wantedAt = Duration.zero;
  DateTime movedAt = DateTime.utc(2027);

  PlayerState state = PlayerState.notStarted;
  double at = 0;
  double length = 600;

  /// Stands still while it says that it plays, as during an advertisement.
  bool isStuck = false;

  Wanted? get want => isWanted
      ? (
          youtubeId: _film,
          isPlaying: isWantedToPlay,
          position:
              wantedAt +
              (isWantedToPlay ? time.difference(movedAt) : Duration.zero),
          revision: revision,
        )
      : null;

  void _do(String command) {
    log.add(command);
    final parts = command.split(' ');
    switch (parts.first) {
      case 'load':
        at = double.parse(parts[2]);
        if (startsAlone) state = PlayerState.playing;
      case 'cue':
        at = double.parse(parts[2]);
        state = PlayerState.waiting;
      case 'seek':
        if (!isStuck) at = double.parse(parts[1]);
      case 'play':
        if (startsAlone) state = PlayerState.playing;
      case 'pause':
        state = PlayerState.paused;
    }
  }

  void everyone({required bool play, required int at}) {
    isWantedToPlay = play;
    wantedAt = Duration(seconds: at);
    movedAt = time;
    revision++;
    follower.check();
  }

  /// Lets time go by, with a report twice a second. [off] is added to how far it plays.
  void pass(int seconds, {double off = 0}) {
    for (var i = 0; i < seconds * 2; i++) {
      time = time.add(const Duration(milliseconds: 500));
      if (state == PlayerState.playing && !isStuck) at += 0.5;
      follower.onMessage(
        'at ${state.number} ${at.toStringAsFixed(2)} '
        '${length.toStringAsFixed(2)}',
      );
    }
  }

  void start() {
    follower
      ..isSeen = true
      ..onMessage('ready');
  }
}

void main() {
  test('takes only what the page says', () {
    expect(PlayerNews.read('ready'), isA<PlayerReady>());
    expect(PlayerNews.read('blocked'), isA<PlayerBlocked>());
    expect((PlayerNews.read('error 150')! as PlayerProblem).code, 150);
    expect((PlayerNews.read('offline')! as PlayerProblem).code, null);
    final at = PlayerNews.read('at 1 95.25 600.00')! as PlayerAt;
    expect(at.state, PlayerState.playing);
    expect(at.position, const Duration(milliseconds: 95250));
    expect(at.length, const Duration(minutes: 10));
    for (final wrong in [
      null,
      5,
      '',
      'Ready',
      'error x',
      'at 4 1.00 2.00',
      'at 1 NaN 2.00',
      'at 1 -1.00 2.00',
      'at 1 1e9 2.00',
      'at 1 1.00 2.00 3.00',
      'ready\n',
      'at 1 ${'9' * 90}.00 1.00',
    ]) {
      expect(PlayerNews.read(wrong), null, reason: '$wrong');
    }
  });

  test('starts where the others are, and leaves a good player alone', () {
    final player = _Player()..wantedAt = const Duration(seconds: 95);
    player.start();
    expect(player.log, ['load $_film 95.00']);
    player.pass(30);
    expect(player.log, hasLength(1));
  });

  test('waits without a sound while everyone is paused', () {
    final player = _Player()
      ..isWantedToPlay = false
      ..wantedAt = const Duration(seconds: 95);
    player.start();
    player.pass(5);
    expect(player.log, ['cue $_film 95.00']);
    // Jumping would start it.
    player.everyone(play: false, at: 105);
    player.pass(5);
    expect(player.log.skip(1), ['cue $_film 105.00']);
    player.everyone(play: true, at: 105);
    player.pass(5);
    expect(player.log.skip(2), ['play']);
  });

  test('follows a pause, a jump and a start', () {
    final player = _Player()..start();
    player.pass(10);
    player.everyone(play: false, at: 9);
    player.pass(5);
    expect(player.log.skip(1), ['pause', 'seek 9.00']);
    player.everyone(play: false, at: 50);
    player.pass(5);
    expect(player.log.skip(3), ['seek 50.00']);
    player.everyone(play: true, at: 50);
    player.pass(5);
    expect(player.log.skip(4), ['play']);
    player.everyone(play: true, at: 200);
    player.pass(5);
    expect(player.log.skip(5), ['seek 200.00']);
  });

  test('catches up, but less often while that does not help', () {
    final player = _Player()..start();
    player.pass(5);
    player.isStuck = true;
    player.pass(60);
    final jumps = player.log.where((one) => one.startsWith('seek')).length;
    expect(jumps, inInclusiveRange(3, 6));
    player.isStuck = false;
    player.pass(40);
    expect(player.at, closeTo(105, 1));
  });

  test('a pause in the picture is only for this person', () {
    final player = _Player()..start();
    player.pass(5);
    player.state = PlayerState.paused;
    player.pass(20);
    expect(player.follower.isPausedHere, true);
    expect(player.log, hasLength(1));
    player.follower.goOn();
    player.pass(2);
    expect(player.follower.isPausedHere, false);
    expect(player.log.skip(1), ['play', startsWith('seek 2')]);

    // Play in the picture does the same.
    player.state = PlayerState.paused;
    player.pass(20);
    expect(player.follower.isPausedHere, true);
    player.state = PlayerState.playing;
    player.pass(2);
    expect(player.follower.isPausedHere, false);
    expect(player.at, closeTo(49, 1));
  });

  test('play in the picture does not start what everyone paused', () {
    final player = _Player()..isWantedToPlay = false;
    player.start();
    player.pass(5);
    player.state = PlayerState.playing;
    player.pass(1);
    expect(player.log.last, 'pause');
    expect(player.state, PlayerState.paused);
  });

  test('never plays unseen, and comes back in step', () {
    final player = _Player();
    player.follower.onMessage('ready');
    player.pass(5);
    expect(player.log, isEmpty);
    player.follower.isSeen = true;
    player.pass(5);
    expect(player.log, ['load $_film 5.00']);
    player.follower.isSeen = false;
    player.pass(10);
    expect(player.log.skip(1), ['pause']);
    player.follower.isSeen = true;
    player.pass(3);
    expect(player.log.skip(2), ['play', startsWith('seek 2')]);
    expect(player.follower.isPausedHere, false);
  });

  test('says when it needs a press in the picture', () {
    final player = _Player(startsAlone: false)..start();
    player.pass(5);
    expect(player.follower.needsPress, false);
    player.pass(3);
    expect(player.follower.needsPress, true);
    player.state = PlayerState.playing;
    player.pass(1);
    expect(player.follower.needsPress, false);
    expect((_Player()..start()).follower..onMessage('blocked'), isNotNull);
  });

  test('stops at the end, and goes back with the others', () {
    final player = _Player()
      ..length = 20
      ..start();
    player.pass(19);
    player.state = PlayerState.ended;
    player.pass(30);
    expect(player.log, hasLength(1));
    player.everyone(play: true, at: 5);
    player.pass(3);
    expect(player.log.skip(1), ['load $_film 5.00']);
  });

  test('a problem ends it until the page is new', () {
    final player = _Player()..start();
    player.follower.onMessage('error 150');
    expect(
      player.follower.problem!.words,
      "YouTube doesn't let this video play here.",
    );
    player.pass(5);
    expect(player.log, hasLength(1));
    player.follower
      ..restart()
      ..onMessage('ready');
    expect(player.follower.problem, null);
    expect(player.log, hasLength(2));
  });
}
