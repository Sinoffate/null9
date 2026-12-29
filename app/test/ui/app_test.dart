import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/ui/app.dart';

import '../fake_call_service.dart';

Finder _field(String label) => find.widgetWithText(TextField, label);
Finder _button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.bySubtype<ButtonStyleButton>(),
);

Future<void> _open(WidgetTester tester, FakeCallService calls) async {
  await tester.pumpWidget(Null9App(calls: calls));
}

Future<void> _join(WidgetTester tester) async {
  await tester.enterText(_field('Server address'), 'wss://calls.example.org');
  await tester.enterText(_field('Call token'), 'a.b.c');
  await tester.enterText(_field('Test key'), 'correct horse battery');
  await tester.tap(_button('Join call'));
  await tester.pumpAndSettle();
}

void main() {
  late FakeCallService calls;
  setUp(() => calls = FakeCallService());

  testWidgets('joins a call and shows who is in it', (tester) async {
    await _open(tester, calls);
    await _join(tester);
    expect(find.text('Ana (you)'), findsOneWidget);
    expect(find.text('Encrypted'), findsOneWidget);
  });

  testWidgets('says what is wrong with the address and stays', (tester) async {
    await _open(tester, calls);
    await tester.enterText(
      _field('Server address'),
      'http://calls.example.org',
    );
    await tester.tap(_button('Join call'));
    await tester.pumpAndSettle();
    expect(find.textContaining('must start with wss://'), findsOneWidget);
    expect(_button('Join call'), findsOneWidget);
  });

  testWidgets('says why joining failed', (tester) async {
    calls.joinError = const CallException('The server did not answer.');
    await _open(tester, calls);
    await _join(tester);
    expect(find.text('The server did not answer.'), findsOneWidget);
  });

  testWidgets('hides the token and the test key while typing', (tester) async {
    await _open(tester, calls);
    for (final label in ['Call token', 'Test key']) {
      expect(tester.widget<TextField>(_field(label)).obscureText, isTrue);
    }
  });

  testWidgets('says why a call ended', (tester) async {
    await _open(tester, calls);
    await _join(tester);
    calls.state.value = const CallState(notice: 'The connection was lost.');
    await tester.pumpAndSettle();
    expect(find.text('The connection was lost.'), findsOneWidget);
    expect(_button('Join call'), findsOneWidget);
  });

  testWidgets('leaves the call', (tester) async {
    await _open(tester, calls);
    await _join(tester);
    await tester.tap(_button('Leave'));
    await tester.pumpAndSettle();
    expect(calls.state.value.phase, CallPhase.idle);
    expect(_button('Join call'), findsOneWidget);
  });

  testWidgets('mutes and unmutes', (tester) async {
    await _open(tester, calls);
    await _join(tester);
    await tester.tap(_button('Mute'));
    await tester.pumpAndSettle();
    expect(calls.state.value.isMuted, isTrue);
    await tester.tap(_button('Unmute'));
    await tester.pumpAndSettle();
    expect(calls.state.value.isMuted, isFalse);
  });

  testWidgets('warns when someone is not known to be encrypted', (
    tester,
  ) async {
    await _open(tester, calls);
    await _join(tester);
    calls.state.value = const CallState(
      phase: CallPhase.inCall,
      people: [
        CallPerson(
          id: 'b',
          name: 'Ben',
          isMe: false,
          isMuted: false,
          isEncrypted: false,
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('Encrypted'), findsNothing);
    expect(find.text('Blocked until encryption is checked'), findsOneWidget);
  });

  testWidgets('does not call missing sound an encryption problem', (
    tester,
  ) async {
    await _open(tester, calls);
    await _join(tester);
    calls.state.value = const CallState(
      phase: CallPhase.inCall,
      people: [
        CallPerson(
          id: 'b',
          name: 'Ben',
          isMe: false,
          isMuted: false,
          isEncrypted: false,
          isSilent: true,
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('Encrypted'), findsNothing);
    expect(find.text('No sound from them yet'), findsOneWidget);
  });

  testWidgets('shows that the call is reconnecting', (tester) async {
    await _open(tester, calls);
    await _join(tester);
    calls.state.value = const CallState(phase: CallPhase.reconnecting);
    await tester.pumpAndSettle();
    expect(find.text('Reconnecting…'), findsOneWidget);
  });

  testWidgets('picks a microphone and a speaker', (tester) async {
    await _open(tester, calls);
    await _join(tester);
    await tester.tap(find.text('Microphone'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Headset microphone').last);
    await tester.pumpAndSettle();
    expect(calls.microphone?.id, 'm2');
    await tester.tap(find.text('Speaker'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Headset speakers').last);
    await tester.pumpAndSettle();
    expect(calls.speaker?.id, 's2');
  });

  testWidgets('offers no microphones where the system chooses', (tester) async {
    calls.microphoneList = const [];
    await _open(tester, calls);
    await _join(tester);
    expect(find.text('Microphone'), findsNothing);
    expect(find.text('Speaker'), findsOneWidget);
  });

  testWidgets('shares a window at the chosen frame rate and stops', (
    tester,
  ) async {
    await _open(tester, calls);
    await _join(tester);
    await tester.tap(_button('Share screen'));
    await tester.pumpAndSettle();
    await _pick(tester, 'Resolution', '2560 × 1440');
    await _pick(tester, 'Frames per second', '144');
    await tester.ensureVisible(find.text('Notes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Notes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share Notes'));
    await tester.pumpAndSettle();
    expect(calls.shared?.id, '7');
    expect(calls.sharedFrameRate, 144);
    expect((calls.sharedWidth, calls.sharedHeight), (2560, 1440));
    expect(find.text('picture x'), findsOneWidget);
    await tester.tap(_button('Stop sharing'));
    await tester.pumpAndSettle();
    expect(find.text('picture x'), findsNothing);
  });

  for (final (list, field, name) in [
    ('Frames per second', 'Your own frame rate', 'frames per second'),
    ('Resolution', 'Picture height', 'picture height'),
  ]) {
    testWidgets('does not share with an impossible value: $field', (
      tester,
    ) async {
      await _open(tester, calls);
      await _join(tester);
      await tester.tap(_button('Share screen'));
      await tester.pumpAndSettle();
      await _pick(tester, list, 'Other…');
      await tester.enterText(_field(field), '0');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Notes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Notes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Share Notes'));
      await tester.pumpAndSettle();
      expect(calls.shared, isNull);
      expect(
        find.text('For $name, enter a whole number from 1 up.'),
        findsOneWidget,
      );
    });
  }

  testWidgets('says why sharing failed and stays in the call', (tester) async {
    calls.shareError = const CallException('Sharing was not allowed.');
    await _open(tester, calls);
    await _join(tester);
    await tester.tap(_button('Share screen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Screen 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share Screen 1'));
    await tester.pumpAndSettle();
    expect(find.text('Sharing was not allowed.'), findsOneWidget);
    expect(find.text('Ana (you)'), findsOneWidget);
  });

  testWidgets('hides a share that is not known to be encrypted', (
    tester,
  ) async {
    await _open(tester, calls);
    await _join(tester);
    calls.state.value = const CallState(
      phase: CallPhase.inCall,
      shares: [
        CallShare(id: 'x', name: 'Ben', isMine: false, isEncrypted: false),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('picture x'), findsNothing);
  });

  testWidgets('offers no sharing where it is not supported', (tester) async {
    calls = FakeCallService(
      shareSupport: const ShareSupport(screens: false, windows: false),
    );
    await _open(tester, calls);
    await _join(tester);
    expect(_button('Share screen'), findsNothing);
  });

  testWidgets('warns that the desktop may ask twice', (tester) async {
    calls = FakeCallService(
      shareSupport: const ShareSupport(
        screens: true,
        windows: false,
        desktopAsks: true,
      ),
    );
    await _open(tester, calls);
    await _join(tester);
    await tester.tap(_button('Share screen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('may ask twice'), findsOneWidget);
    expect(calls.shared, isNull);
  });
}

Future<void> _pick(WidgetTester tester, String list, String item) async {
  final found = find.widgetWithText(DropdownButtonFormField<Object>, list);
  await tester.ensureVisible(found);
  await tester.pumpAndSettle();
  await tester.tap(found);
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    find.text(item),
    100,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(item).last);
  await tester.pumpAndSettle();
}
