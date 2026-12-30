import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/recording_agreement.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/recording/recording_parts.dart';
import 'package:null9/screens/encryption_sign.dart';
import 'package:null9/screens/who_is_here.dart';

import '../fake_call_service.dart';
import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';
import 'fake_edge.dart';

/// Only the parts that the normal view lends out.
final plain = AppInterface(
  id: 'test_plain',
  name: 'Plain',
  about: 'For tests.',
  picture: (_) => const SizedBox(),
  build: (_, host) => Row(
    children: [
      Expanded(child: host.channelPart(host.textChannel!)),
      SizedBox(
        width: 300,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: SingleChildScrollView(child: host.callBar()),
        ),
      ),
    ],
  ),
);

late OpenApp it;

Future<void> joinStaffRoom(WidgetTester tester) async {
  await it.session.joinCall(it.session.channelHere('room')!);
  it.live.push({
    'type': 'presence',
    'server_id': 's1',
    'online': ['ann', 'tess', 'mako'],
    'calls': {
      'room': {
        for (final id in ['ann', 'tess', 'mako']) id: <String, Object>{},
      },
    },
  });
  await tester.pumpAndSettle();
}

final normalView = button('Normal view');

/// By what a screen reader says, because an interface can draw them as it likes.
final callButtons = [
  RegExp('^(Mute|Unmute)'),
  RegExp('^(Deafen|Undeafen)'),
  RegExp('^Leave'),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // A font that arrives while a test ends would count as an animation left running.
  setUpAll(
    () => Future.wait([for (final font in SceneFont.values) font.load()]),
  );
  setUp(() => it = OpenApp()..watcher = FakeWatcher());

  test('Each has an id of its own', () {
    final ids = {for (final one in interfaces) one.id};
    expect(ids, hasLength(interfaces.length));
  });

  for (final one in [plain, ...interfaces]) {
    group(one.name, () {
      setUp(() {
        if (one.isEdgeBar) FakeEdge();
        if (one.isBigScreen) {
          it.settings
            ..isTestVersion = true
            ..triesLater = true;
        }
        if (interfaces.contains(one)) return;
        interfaces.add(one);
        addTearDown(() => interfaces.remove(one));
      });

      testDesktop('opens, and leads back to the normal view', (tester) async {
        it.settings.interface = one.id;
        it.api.post('netcode', 'hello there', by: 'mako');
        await it.open(tester);
        expect(tester.takeException(), isNull);
        await tapOn(tester, normalView);
        expect(it.settings.interface, isNull);
        expect(normalView, findsNothing);
      });

      testDesktop('never touches the call when it is chosen or left', (
        tester,
      ) async {
        await it.open(tester);
        await joinStaffRoom(tester);
        await it.calls.setMuted(true);
        final before = it.calls.state.value;
        for (final id in [one.id, null, one.id]) {
          it.settings.interface = id;
          await tester.pumpAndSettle();
          expect(it.calls.state.value, same(before));
          expect(it.calls.leaveCount, 0);
        }
      });

      for (final size in [
        one.isEdgeBar ? const Size(1024, 640) : one.leastSize,
        const Size(1440, 900),
        const Size(3440, 1440),
      ]) {
        testDesktop('has the call and its encryption in reach at $size', (
          tester,
        ) async {
          final semantics = tester.ensureSemantics();
          it.settings.interface = one.id;
          await it.open(tester, size: size);
          await joinStaffRoom(tester);
          expect(tester.takeException(), isNull);
          expect(normalView.hitTestable(), findsOne);
          for (final label in callButtons) {
            expect(
              find.bySemanticsLabel(label).hitTestable(),
              findsWidgets,
              reason: '$label',
            );
          }
          // The same signs as in the normal view, so that they can't say anything else.
          expect(find.byType(EncryptionSign).hitTestable(), findsWidgets);
          // This one takes no room until something is wrong.
          expect(find.byType(WhoSign), findsWidgets);
          semantics.dispose();
        });
      }

      testDesktop(
        'has a warning about someone in reach in the smallest window',
        (tester) async {
          it.settings.interface = one.id;
          await it.open(tester, size: one.leastSize);
          await it.session.knownDevices.verify(
            userId: 'tess',
            deviceKey: 'an older key',
            name: 'Tess',
            username: 'tess',
          );
          await joinStaffRoom(tester);
          it.calls.state.value = const CallState(
            phase: CallPhase.inCall,
            code: '1',
            notPrivate: null,
            people: [
              FakeCallService.me,
              CallPerson(
                id: 'tess:1',
                name: 'Tess',
                isMe: false,
                isMuted: false,
                isEncrypted: true,
                deviceKey: 'a new key',
              ),
            ],
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(normalView.hitTestable(), findsOne);
          expect(find.text('Encrypted').hitTestable(), findsWidgets);
          await tapOn(tester, find.text('Check who is here').hitTestable());
          expect(find.byType(Dialog), findsOne);
        },
      );

      testDesktop('shows who records for as long as they do', (tester) async {
        it.settings.interface = one.id;
        await it.open(tester);
        await joinStaffRoom(tester);
        it.calls.state.value = const CallState(
          phase: CallPhase.inCall,
          people: [
            CallPerson(
              id: 'tess:1',
              name: 'Tess',
              isMe: false,
              isMuted: false,
              isEncrypted: true,
            ),
          ],
          notPrivate: null,
        );
        it.calls.showRecordings(const [
          RecordingSign(id: 't1', personId: 'tess:1'),
        ]);
        await tester.pumpAndSettle();
        // The notice can be closed, and then something else has to say it.
        await tapOn(tester, find.byTooltip('Close this message'));
        final signs = find.byWidgetPredicate(
          (one) => one is RecordingMark || one is RecordingPanel,
        );
        expect(signs.hitTestable(), findsWidgets);
      });

      testDesktop('shows a warning about the call', (tester) async {
        it.settings.interface = one.id;
        await it.open(tester);
        it.session.callNotice = 'The call broke down.';
        it.session.selectChannel('roadmap');
        await tester.pumpAndSettle();
        final warning = find.textContaining('The call broke down.');
        expect(warning.hitTestable(), findsOne);
      });

      for (final size in [one.leastSize, const Size(1440, 900)]) {
        testDesktop('shows every warning about a full call at $size', (
          tester,
        ) async {
          it.settings.interface = one.id;
          await it.open(tester, size: size);
          await joinStaffRoom(tester);
          it.calls.state.value = CallState(
            phase: CallPhase.inCall,
            isMicrophoneOpen: true,
            notPrivate: null,
            overdue: const {'mako:1'},
            recordings: const [RecordingSign(id: 't1', personId: 'tess:1')],
            people: [
              for (final (id, name) in [
                ('ann', 'Ann'),
                ('tess', 'Tess'),
                ('mako', 'Mako'),
                for (var n = 0; n < 22; n++) ('other$n', 'Other $n'),
              ])
                CallPerson(
                  id: '$id:1',
                  name: name,
                  isMe: id == 'ann',
                  isMuted: false,
                  isTalking: id != 'ann',
                  isEncrypted: id != 'mako',
                ),
            ],
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          for (final words in [
            "Problem with Mako's sound",
            'Tess is recording this call',
          ]) {
            expect(find.text(words).hitTestable(), findsWidgets, reason: words);
          }
        });
      }

      testDesktop('fits with large text', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        it.settings.interface = one.id;
        await it.open(tester);
        await joinStaffRoom(tester);
        expect(tester.takeException(), isNull);
      });
    });
  }
}
