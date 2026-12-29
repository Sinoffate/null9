import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/recording_agreement.dart';
import 'package:null9/recording/record_dialog.dart';
import 'package:null9/recording/recording_parts.dart';
import 'package:null9/recording/recordings.dart';

import '../permissions/open_app.dart';

const _mako = RecordingSign(id: 'm1', personId: 'mako:1');
const _tess = RecordingSign(id: 't1', personId: 'tess:1');

CallPerson _person(String id, String name, {bool isMe = false}) => CallPerson(
  id: '$id:1',
  name: name,
  isMe: isMe,
  isMuted: false,
  isEncrypted: true,
);

void main() {
  late OpenApp it;
  setUp(() => it = OpenApp());

  void tell({Set<String> recording = const {}}) => it.live.push({
    'type': 'presence',
    'server_id': 's1',
    'online': const <String>[],
    'calls': {
      'room': {
        for (final id in ['ann', 'tess', 'mako'])
          id: {'recording': recording.contains(id)},
      },
    },
  });

  Future<void> join(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    tell();
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Staff room'));
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
      people: [
        _person('ann', 'Ann', isMe: true),
        _person('tess', 'Tess'),
        _person('mako', 'Mako'),
      ],
      notPrivate: null,
    );
    await tester.pumpAndSettle();
  }

  Future<void> show(WidgetTester tester, List<RecordingSign> signs) async {
    it.calls.showRecordings(signs);
    await tester.pump();
    await tester.pump();
  }

  Future<void> start(WidgetTester tester) async {
    await tapOn(tester, find.text('More'));
    await tapOn(tester, find.text('Record this call'));
    await tester.tap(button('Start recording'));
    // The clock in the call panel never settles.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Finder said(String text) => find.textContaining(text, findRichText: true);

  group('someone who records', () {
    testDesktop('is told that the sign is here after the sound', (
      tester,
    ) async {
      final sound = Completer<bool>();
      it.recordingSound = () => sound.future;
      await join(tester);
      await show(tester, [_mako]);
      expect(find.text('Mako is recording this call'), findsOneWidget);
      expect((it.recordingSounds, it.calls.confirmed.length), (1, 0));
      sound.complete(true);
      await tester.pump();
      expect(it.calls.confirmed, ['m1']);
      // The same sign again is no news.
      await show(tester, [_mako]);
      expect(it.recordingSounds, 1);
      await show(tester, [_mako, _tess]);
      expect(it.recordingSounds, 2);
      expect(it.calls.confirmed, ['m1', 't1']);
      expect(
        find.text('Mako and Tess are recording this call'),
        findsOneWidget,
      );
    });

    void to(AppLifecycleState state) => TestWidgetsFlutterBinding.instance
        .handleAppLifecycleStateChanged(state);

    for (final (name, sound) in <(String, Future<bool> Function())>[
      ('no speaker', () async => false),
      ('a sound system that fails', () async => throw StateError('no sound')),
    ]) {
      testDesktop('with $name, is told once the sign was seen', (tester) async {
        it.recordingSound = sound;
        await join(tester);
        // Minimised, or a locked phone.
        to(AppLifecycleState.inactive);
        to(AppLifecycleState.hidden);
        await show(tester, [_mako, _tess]);
        await tester.pump(const Duration(seconds: 1));
        expect((it.recordingSounds, it.calls.confirmed.length), (1, 0));
        // It is over before the person looks.
        await show(tester, [_mako]);
        to(AppLifecycleState.inactive);
        await tester.pump();
        expect(it.calls.confirmed, isEmpty);
        to(AppLifecycleState.resumed);
        await tester.pump();
        await tester.pump();
        expect(it.calls.confirmed, ['m1']);
        // Only once, and at once while the person looks.
        to(AppLifecycleState.inactive);
        to(AppLifecycleState.resumed);
        await show(tester, [_mako, _tess]);
        await tester.pump();
        expect(it.calls.confirmed, ['m1', 't1']);
      });
    }

    testDesktop('with no speaker, is told after a dialog is closed', (
      tester,
    ) async {
      it.recordingSound = () async => false;
      await join(tester);
      await tapOn(tester, find.text('More'));
      await tapOn(tester, find.text('Record this call'));
      await show(tester, [_mako]);
      await tester.pump(const Duration(seconds: 1));
      expect(it.calls.confirmed, isEmpty);
      await tapOn(tester, button('Cancel'));
      expect(it.calls.confirmed, ['m1']);
    });

    testDesktop('is told while minimised, if the sound was heard', (
      tester,
    ) async {
      await join(tester);
      to(AppLifecycleState.inactive);
      to(AppLifecycleState.hidden);
      await show(tester, [_mako]);
      expect(it.calls.confirmed, ['m1']);
      to(AppLifecycleState.inactive);
      to(AppLifecycleState.resumed);
    });

    testDesktop('is told nothing when it is over before the sound is', (
      tester,
    ) async {
      final sound = Completer<bool>();
      it.recordingSound = () => sound.future;
      await join(tester);
      await show(tester, [_mako]);
      await show(tester, []);
      sound.complete(true);
      await tester.pump();
      expect(it.calls.confirmed, isEmpty);
      expect(find.textContaining('recording this call'), findsNothing);
    });

    testDesktop('is heard about while deafened, and with sounds off', (
      tester,
    ) async {
      await it.voice.change(it.voice.settings.withSounds(false));
      await join(tester);
      await it.calls.setDeafened(true);
      await show(tester, [_mako]);
      expect(it.recordingSounds, 1);
    });

    testDesktop('is named until the end, whatever this person closes', (
      tester,
    ) async {
      final spoken = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
        SystemChannels.accessibility,
        (message) async =>
            spoken.add(((message! as Map)['data'] as Map)['message']),
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler(SystemChannels.accessibility, null),
      );
      await join(tester);
      await show(tester, [_mako]);
      expect(said('Mako started recording this call.'), findsOneWidget);
      // On the channel, and beside the name in both lists.
      expect(find.text('Recording'), findsNWidgets(3));
      expect(
        find.bySemanticsLabel(RegExp('Mako, in Staff room, recording')),
        findsOneWidget,
      );
      await tapOn(tester, find.byTooltip('Close this message'));
      expect(said('Mako started recording'), findsNothing);
      expect(find.text('Mako is recording this call'), findsOneWidget);
      await show(tester, [_mako, _tess]);
      expect(said('Tess started recording this call.'), findsOneWidget);
      await show(tester, [_tess]);
      expect(spoken, contains('Mako stopped recording'));
      expect(find.text('Tess is recording this call'), findsOneWidget);
    });

    testDesktop('can be answered by muting or leaving', (tester) async {
      await join(tester);
      await show(tester, [_mako]);
      final note = find.ancestor(
        of: said('Mako started recording'),
        matching: find.byType(RecordingNotes),
      );
      Finder inNote(String label) =>
          find.descendant(of: note, matching: find.text(label));
      await tapOn(tester, inNote('Mute'));
      expect(it.calls.state.value.isMuted, isTrue);
      expect(said('Nobody can hear you now. Once you unmute'), findsOneWidget);
      await tapOn(
        tester,
        find.descendant(
          of: find.byType(RecordingNotes),
          matching: find.text('Leave'),
        ),
      );
      expect(it.calls.leaveCount, 1);
      expect(find.textContaining('recording this call'), findsNothing);
    });

    testDesktop('shows to those outside the call, before they join', (
      tester,
    ) async {
      await it.open(tester);
      tell(recording: {'mako'});
      await tester.pumpAndSettle();
      expect(find.text('Recording'), findsNWidgets(2));
      expect(
        find.bySemanticsLabel(RegExp('Staff room, voice .*being recorded')),
        findsOneWidget,
      );
      await tester.tap(find.text('Staff room'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Open without joining'));
      expect(
        said('Mako is recording this call. You join muted.'),
        findsOneWidget,
      );
      // Nobody has heard anything that they could confirm.
      expect((it.recordingSounds, it.calls.confirmed.length), (0, 0));
    });

    testWidgets('fits on a phone with very large text', (tester) async {
      await tester.runAsync(() async {
        final bytes = File('fonts/AtkinsonHyperlegibleNext.ttf')
            .readAsBytesSync();
        final font = FontLoader('Atkinson Hyperlegible Next')
          ..addFont(Future.value(ByteData.sublistView(bytes)));
        await font.load();
      });
      it.calls.canRecord = false;
      for (final scale in [1.0, 2.0]) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        it = OpenApp()..calls.canRecord = false;
        await join(tester, size: phone);
        await show(tester, [_mako, _tess]);
        expect(tester.takeException(), isNull);
        expect(
          find.text('Mako and Tess are recording this call'),
          findsOneWidget,
        );
      }
    });
  });

  group('recording', () {
    testDesktop('asks first, and says where the file goes', (tester) async {
      it.recordingFiles.free = 90 * 1000 * 1000 * 1000;
      await join(tester);
      await tapOn(tester, find.text('More'));
      await tapOn(tester, find.text('Record this call'));
      expect(said('Everyone in Staff room sees a sign'), findsOneWidget);
      expect(said('Music, Null9'), findsOneWidget);
      expect(find.text('About 60 MB for each hour. Room for months'), findsOne);
      await tapOn(tester, button('Cancel'));
      expect(it.calls.state.value.ownRecording, isNull);

      it.recordingFiles.picked = '/data/calls';
      await tapOn(tester, find.text('More'));
      await tapOn(tester, find.text('Record this call'));
      await tapOn(tester, button('Change folder'));
      expect(said('in /data/calls'), findsOneWidget);
      await tester.tap(button('Start recording'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(it.calls.state.value.ownRecording!.path, '/data/calls/new.flac');
      expect(it.settings.choice<String>('recording.folder'), '/data/calls');
    });

    testDesktop('says how long it goes on, and where it was saved', (
      tester,
    ) async {
      await join(tester);
      await start(tester);
      expect(find.text('Telling the others first'), findsOneWidget);
      // Whoever records hears it too, but has nobody to tell.
      expect((it.recordingSounds, it.calls.confirmed.length), (1, 0));
      expect(said('started recording'), findsNothing);
      it.calls
        ..recordingLength = const Duration(minutes: 12, seconds: 4)
        ..goOnRecording();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('12 min 04 s'), findsOneWidget);
      await tapOn(tester, find.text('More'));
      expect(find.text('Record this call'), findsNothing);
      await tester.tapAt(Offset.zero);
      await tester.pump();
      await tapOn(tester, button('Stop'));
      expect(find.text('You are recording'), findsNothing);
      expect(
        said(
          'Your recording is saved. "new.flac" is in Music, Null9. '
          'It is not encrypted.',
        ),
        findsOneWidget,
      );
      await tapOn(tester, button('OK'));
      expect(said('Your recording is saved'), findsNothing);
    });

    testDesktop('names those who are left out once they are for long', (
      tester,
    ) async {
      await join(tester);
      await start(tester);
      it.calls.goOnRecording(missing: {'tess:1', 'mako:1'});
      await tester.pump();
      expect(said('Not recorded yet'), findsNWidgets(4));
      expect(said('not confirmed'), findsNothing);
      it.calls.goOnRecording(missing: {'tess:1'});
      await tester.pump(Recordings.patience);
      expect(said('Tess is not recorded yet.'), findsOneWidget);
      expect(said('Not recorded yet'), findsNWidgets(2));
      await tester.tap(button('OK'));
      await tester.pump();
      expect(said('Tess is not recorded yet.'), findsNothing);
      it.calls.goOnRecording();
      await tester.pump();
      expect(said('Not recorded yet'), findsNothing);
    });

    testDesktop('says why it stopped by itself', (tester) async {
      await join(tester);
      await start(tester);
      it.calls
        ..goOnRecording()
        ..endRecording(problem: 'The disk is full.');
      await tester.pumpAndSettle();
      expect(said('Your recording stopped. The disk is full.'), findsOne);
      expect(said('It does not start again by itself.'), findsOneWidget);
    });

    testDesktop('says why it can\'t start', (tester) async {
      await join(tester);
      it.recordingFiles.isBroken = true;
      await start(tester);
      expect(find.textContaining('That folder can\'t be used'), findsOneWidget);
      expect(it.calls.state.value.ownRecording, isNull);
      await tester.pumpAndSettle();
      it.recordingFiles.isBroken = false;
      it.calls.recordingError = const CallException('No server.');
      ScaffoldMessenger.of(tester.element(find.text('More'))).clearSnackBars();
      await tester.pumpAndSettle();
      await start(tester);
      expect(find.text('No server.'), findsOneWidget);
    });

    testDesktop('is not offered where the owner asks people not to', (
      tester,
    ) async {
      it.api.serverList = [serverWith(isRecordingAllowed: false)];
      await join(tester);
      await tapOn(tester, find.text('More'));
      expect(find.text('Record this call'), findsNothing);
      expect(
        find.textContaining('This server asks people not to record'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<MenuItemButton>(
              find.ancestor(
                of: find.textContaining('This server asks'),
                matching: find.byType(MenuItemButton),
              ),
            )
            .enabled,
        isFalse,
      );
    });

    testDesktop('is not offered on a device that can\'t', (tester) async {
      it.calls.canRecord = false;
      await join(tester);
      await tapOn(tester, find.text('More'));
      expect(find.textContaining('ecord'), findsNothing);
    });
  });

  test('says in words how much fits', () {
    const hour = 60 * 1000 * 1000;
    expect(roomInWords(hour - 1), 'Room for less than an hour');
    expect(roomInWords(hour), 'Room for an hour');
    expect(roomInWords(47 * hour), 'Room for 47 hours');
    expect(roomInWords(49 * hour), 'Room for 2 days');
    expect(roomInWords(2000 * hour), 'Room for months');
  });
}
