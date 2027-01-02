import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/control/commands.dart';
import 'package:null9/control/programs.dart';
import 'package:null9/soundboard/board_sound.dart';
import 'package:null9/state/settings.dart';

import '../permissions/open_app.dart';
import '../soundboard/fake_sounds.dart';
import 'fake_program_door.dart';

Channel _room(
  String id,
  String name, {
  Set<String> held = const {'view_channel', 'connect', 'speak'},
}) => Channel(id: id, name: name, kind: ChannelKind.voice, permissions: held);

/// What programs can do, in the whole app.
void main() {
  late OpenApp it;
  late FakeProgramDoor door;
  late Programs programs;
  late String key;
  late ControlProgram box;
  final sounds = FakeSoundFiles();

  ControlProgram boxNow() =>
      programs.all.singleWhere((program) => program.id == box.id);

  setUp(() {
    it = OpenApp()
      ..settings.isTestVersion = true
      ..settings.triesLater = true
      ..soundFiles = sounds;
    door = FakeProgramDoor();
    it.api.serverList = [
      ServerDetails(
        id: 's1',
        name: 'nullHybrid',
        seq: 100,
        ownerId: 'mako',
        permissions: const {'view_channel', 'connect', 'speak'},
        channels: [
          _room('workshop', 'Workshop'),
          _room('closed', 'Closed', held: const {'view_channel'}),
          _room('one', 'Twin'),
          _room('two', 'twin'),
        ],
      ),
    ];
    saveSounds(it.settings, const [
      BoardSound(
        id: '0123456789abcdef',
        name: 'Drum roll',
        fileName: 'drum.wav',
        length: Duration(seconds: 3),
      ),
    ]);
    sounds.saved['0123456789abcdef'] = sounds.sound;
    programs = it.programs = Programs(it.settings, door: door)..isOn = true;
    (program: box, :key) = programs.add('Button box');
  });

  void allow(Permit permit) => programs.setPermit(box, permit, isGiven: true);

  /// What the program gets, and how long that took.
  Future<(String, Duration)> time(WidgetTester tester, String words) async {
    String? answer;
    unawaited(door.ask(key, words).then((text) => answer = text));
    await tester.pump();
    var waited = Duration.zero;
    const step = Duration(milliseconds: 100);
    while (answer == null && waited < const Duration(seconds: 30)) {
      await tester.pump(step);
      waited += step;
    }
    await tester.pump();
    return (answer!, waited);
  }

  Future<String> ask(WidgetTester tester, String words) async =>
      (await time(tester, words)).$1;

  CallState call() => it.calls.state.value;

  testDesktop('mutes, deafens and leaves at once, and the call panel says so', (
    tester,
  ) async {
    await it.open(tester);
    expect(await ask(tester, 'state'), 'no-call');
    expect(await ask(tester, 'mute'), 'refused');
    expect(boxNow().last?.text, 'you are in no call');
    await it.session.joinCall(it.session.server!.channels.first);
    await tester.pumpAndSettle();
    expect(await ask(tester, 'state'), 'in-call');

    expect(await time(tester, 'mute'), ('done', Duration.zero));
    expect(call().isMuted, isTrue);
    expect(find.text('Button box muted you'), findsOneWidget);
    expect(await ask(tester, 'state'), 'in-call muted');
    expect(boxNow().last?.text, 'muted you');

    // The words are over as soon as the person changes it.
    await tapOn(tester, find.text('Unmute'));
    expect(find.text('Button box muted you'), findsNothing);

    expect(await time(tester, 'deafen'), ('done', Duration.zero));
    expect(call().isDeafened, isTrue);
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('Button box deafened you'), findsNothing);

    expect(await time(tester, 'leave'), ('done', Duration.zero));
    expect(it.session.callChannel, isNull);
    expect(find.text('Button box took you out of the call'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testDesktop('names no program in streamer mode', (tester) async {
    it.settings.setChoice('streamer.use', 'always');
    await it.open(tester);
    await it.session.joinCall(it.session.server!.channels.first);
    await tester.pumpAndSettle();
    await ask(tester, 'mute');
    expect(find.text('A program muted you'), findsOneWidget);
    expect(find.textContaining('Button box'), findsNothing);
    await tester.pump(const Duration(minutes: 1));
  });

  testDesktop('unmutes only with its switch', (tester) async {
    await it.open(tester);
    await it.session.joinCall(it.session.server!.channels.first);
    await tester.pumpAndSettle();
    await ask(tester, 'mute');
    expect(await ask(tester, 'unmute'), 'refused');
    expect(call().isMuted, isTrue);
    expect(boxNow().last?.text, 'you did not allow "Unmute me"');
    allow(Permit.unmute);
    expect(await ask(tester, 'unmute'), 'done');
    expect(call().isMuted, isFalse);
    await tester.pump(const Duration(minutes: 1));
  });

  testDesktop('mutes for good while the sound is checked', (tester) async {
    await it.open(tester);
    await it.session.joinCall(it.session.server!.channels.first);
    await tester.pumpAndSettle();
    final pause = it.calls.check.pause(onUnmute: () {})!;
    expect(call().opensAfterCheck, isTrue);
    expect(await ask(tester, 'mute'), 'done');
    expect(call().opensAfterCheck, isFalse);
    await pause.end(opensAgain: true);
    expect(call().isMuted, isTrue);
    await tester.pump(const Duration(minutes: 1));
  });

  testDesktop('undeafens without opening the microphone', (tester) async {
    await it.open(tester);
    await it.session.joinCall(it.session.server!.channels.first);
    await tester.pumpAndSettle();
    await ask(tester, 'deafen');
    expect(await ask(tester, 'undeafen'), 'done');
    expect((call().isDeafened, call().isMuted), (false, true));
    await tester.pump(const Duration(minutes: 1));
  });

  testDesktop('never undoes what a moderator did', (tester) async {
    it.api.serverList = [
      ServerDetails(
        id: 's1',
        name: 'nullHybrid',
        seq: 100,
        ownerId: 'mako',
        permissions: const {'view_channel', 'connect'},
        channels: [
          const Channel(
            id: 'workshop',
            name: 'Workshop',
            kind: ChannelKind.voice,
            permissions: {'view_channel', 'connect', 'speak'},
            isMutedHere: true,
          ),
        ],
      ),
    ];
    for (final permit in Permit.values) {
      allow(permit);
    }
    await it.open(tester);
    await it.session.joinCall(it.session.server!.channels.first);
    await tester.pumpAndSettle();
    expect(it.session.callChannel!.isMutedHere, isTrue);
    expect(await ask(tester, 'unmute'), 'refused');
    expect(await ask(tester, 'sound Drum roll'), 'refused');
    expect(call().isMuted, isTrue);
  });

  testDesktop('joins muted, and with an open microphone only if allowed', (
    tester,
  ) async {
    await it.open(tester);
    expect(await ask(tester, 'join workshop'), 'done');
    expect(it.session.callChannel?.name, 'Workshop');
    expect(call().isMuted, isTrue);
    expect(boxNow().last?.text, 'joined Workshop');
    expect(await ask(tester, 'leave'), 'done');

    expect(await ask(tester, 'join-open Workshop'), 'refused');
    expect(it.session.callChannel, isNull);
    allow(Permit.joinOpen);
    expect(await ask(tester, 'join-open Workshop'), 'done');
    expect(call().isMuted, isFalse);
    // Already there, so nothing changes.
    expect(await ask(tester, 'join Workshop'), 'done');
    expect(call().isMuted, isFalse);
    await tester.pump(const Duration(minutes: 1));
  });

  testDesktop('refuses every channel in the same way', (tester) async {
    await it.open(tester);
    for (final (name, why) in [
      ('Nowhere', 'there is no Nowhere that you can join'),
      ('Closed', 'there is no Closed that you can join'),
      ('Twin', 'several channels are called Twin'),
    ]) {
      expect(await time(tester, 'join $name'), (
        'refused',
        CommandRunner.refusalTime,
      ));
      expect(boxNow().last?.text, why);
      expect(boxNow().last?.isRefusal, isTrue);
    }
    // The server says no at once, and the program still can't tell.
    it.calls.joinError = const CallException('Workshop is full.');
    expect(await time(tester, 'join Workshop'), (
      'refused',
      CommandRunner.refusalTime,
    ));
    expect(boxNow().last?.text, contains('Workshop is full'));
    await tester.pump(const Duration(minutes: 1));
  });

  testDesktop('plays and stops sounds only with their switch', (tester) async {
    await it.open(tester);
    await it.session.joinCall(it.session.server!.channels.first);
    await tester.pumpAndSettle();
    expect(await ask(tester, 'sound Drum roll'), 'refused');
    expect(it.calls.playedSound, isNull);
    allow(Permit.sounds);
    expect(
      await ask(tester, 'sound drum roll'),
      'done',
      reason: boxNow().last?.text,
    );
    expect(it.calls.playedSound, isNotNull);
    // A second time starts it again, and does not stop it as a press would.
    it.calls.playedSound = null;
    expect(await ask(tester, 'sound drum roll'), 'done');
    expect(it.calls.playedSound, isNotNull);
    expect(await ask(tester, 'sound stop'), 'done');
    expect(it.calls.soundPosition, isNull);
    expect(await ask(tester, 'sound Kazoo'), 'refused');
    await tester.pump(const Duration(minutes: 1));
  });

  testDesktop('covers a share, and answers once viewers see the card', (
    tester,
  ) async {
    await it.open(tester);
    expect(await ask(tester, 'cover'), 'refused');
    expect(boxNow().last?.text, 'you share nothing that it can cover');
    await it.session.joinCall(it.session.server!.channels.first);
    it.calls.state.value = const CallState(
      phase: CallPhase.inCall,
      shares: [
        CallShare(id: 'x', name: 'Ann', isMine: true, isEncrypted: true),
      ],
    );
    await tester.pumpAndSettle();

    String? answer;
    unawaited(door.ask(key, 'cover').then((text) => answer = text));
    await tester.pump();
    expect(it.calls.cards, isNotEmpty);
    expect(answer, isNull);
    expect(await ask(tester, 'state'), 'in-call');
    it.calls.showCovering(Covering.shown);
    await tester.pumpAndSettle();
    expect(answer, 'done');
    expect(boxNow().last?.text, 'put up your pause card');
    expect(await ask(tester, 'state'), 'in-call covered');

    // Viewers would see the screen again.
    expect(await ask(tester, 'uncover'), 'refused');
    expect(call().covering, Covering.shown);
    allow(Permit.uncover);
    expect(await ask(tester, 'uncover'), 'done');
    expect(call().covering, Covering.off);
    expect(boxNow().last?.text, 'took your pause card away');
    await tester.pump(const Duration(minutes: 1));
  });

  testDesktop('is told when viewers may still see the screen', (tester) async {
    await it.open(tester);
    await it.session.joinCall(it.session.server!.channels.first);
    it.calls.state.value = const CallState(
      phase: CallPhase.inCall,
      shares: [
        CallShare(id: 'x', name: 'Ann', isMine: true, isEncrypted: true),
      ],
    );
    await tester.pumpAndSettle();
    final (answer, waited) = await time(tester, 'cover');
    expect(answer, 'refused');
    expect(waited, lessThanOrEqualTo(const Duration(seconds: 3)));
    expect(boxNow().last?.text, 'viewers may still see your screen');
    // It goes on trying to cover.
    expect(call().covering, Covering.coming);
  });

  testDesktop('gets nothing after it is taken out, or while signed out', (
    tester,
  ) async {
    await it.open(tester);
    final (:program, key: other) = programs.add('Evening script');
    programs.remove(box);
    expect(await ask(tester, 'state'), 'refused');
    expect(await door.ask(other, 'state'), 'no-call');
    programs.bringBack(box, at: 0);
    expect(programs.all.first.id, box.id);
    expect(await ask(tester, 'state'), 'no-call');
    final newKey = programs.renewKey(box);
    expect(await ask(tester, 'state'), 'refused');
    expect(await door.ask(newKey, 'state'), 'no-call');
    programs.remove(program);
    key = newKey;
    await it.app.signOut();
    await tester.pumpAndSettle();
    expect(await ask(tester, 'state'), 'refused');
  });

  group('The list', () {
    late Settings settings;
    setUp(() {
      settings = it.settings;
    });
    Future<void> settle() => Future<void>.delayed(Duration.zero);

    test('listens only while it is on and has a program', () async {
      await settle();
      expect((door.isOpen, programs.state), (true, DoorState.open));
      programs.isOn = false;
      await settle();
      expect((door.isOpen, programs.state), (false, DoorState.closed));
      programs.isOn = true;
      await settle();
      expect(door.isOpen, isTrue);
      programs.remove(box);
      await settle();
      expect(door.isOpen, isFalse);
      programs.bringBack(box, at: 0);
      await settle();
      expect(door.isOpen, isTrue);
      settings.triesLater = false;
      await settle();
      expect(door.isOpen, isFalse);
      // Quickly on and off again ends as the person left it.
      settings.triesLater = true;
      settings.triesLater = false;
      await settle();
      expect(door.isOpen, isFalse);
    });

    test('is off at first', () {
      final fresh = Programs(Settings(it.store), door: door);
      expect(fresh.isOn, isFalse);
      expect(fresh.all, isEmpty);
      fresh.dispose();
    });

    test('is kept, without the keys', () async {
      allow(Permit.sounds);
      programs.setPermit(box, Permit.join, isGiven: false);
      final saved = settings.choice<String>('programs')!;
      expect(saved, isNot(contains(key)));
      expect(saved, isNot(contains(key.replaceAll('-', ''))));
      final again = Programs(settings, door: FakeProgramDoor());
      expect(again.all.single.name, 'Button box');
      expect(again.all.single.permits, {
        Permit.close,
        Permit.sounds,
        Permit.cover,
      });
      again.dispose();
    });

    test('gives nothing for a file that was changed by hand', () {
      for (final broken in [
        'x',
        '{}',
        '[1, {"id": "a"}]',
        jsonEncode([
          {
            'id': 'a',
            'name': 'A',
            'key_hash': 'b',
            'permits': ['everything', 3],
          },
        ]),
      ]) {
        settings.setChoice('programs', broken);
        final read = Programs(settings, door: FakeProgramDoor());
        expect([for (final one in read.all) ...one.permits], isEmpty);
        read.dispose();
      }
    });

    test('makes a new key each time, with 140 random bits', () {
      final keys = {for (var i = 0; i < 100; i++) programs.renewKey(box)};
      expect(keys, hasLength(100));
      expect(keys.first, matches(RegExp(r'^([a-z2-9]{4}-){6}[a-z2-9]{4}$')));
    });

    test('stops a program that sends too much, also after a restart', () async {
      await settle();
      for (var i = 0; i < 60; i++) {
        await door.ask(key, 'state');
      }
      expect(boxNow().stoppedAt, isNotNull);
      final again = Programs(settings, door: FakeProgramDoor());
      expect(again.all.single.stoppedAt, isNotNull);
      again.dispose();
      programs.forgive(box);
      expect(boxNow().stoppedAt, isNull);
      // Nobody is signed in here.
      expect(await door.ask(key, 'state'), 'refused');
      expect(boxNow().last?.text, 'you are not signed in');
    });

    testWidgets('tries again when the door is taken or breaks', (tester) async {
      programs.isOn = false;
      await tester.pump();
      door.isFree = false;
      programs.isOn = true;
      await tester.pump();
      expect(programs.state, DoorState.failed);
      door.isFree = true;
      await tester.pump(const Duration(seconds: 30));
      expect(programs.state, DoorState.open);
      door.breakDown();
      await tester.pump();
      expect(programs.state, DoorState.failed);
      await tester.pump(const Duration(seconds: 30));
      expect(programs.state, DoorState.open);
      programs.dispose();
      await tester.pump();
    });
  });
}
