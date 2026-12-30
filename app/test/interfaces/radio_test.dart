import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/interfaces/radio/radio_interface.dart';
import 'package:null9/interfaces/radio/tuning_dial.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/interfaces/scene_people.dart';
import 'package:null9/interfaces/text_channels.dart';
import 'package:null9/screens/encryption_sign.dart';
import 'package:null9/screens/timeline_view.dart';
import 'package:null9/screens/voice_view.dart';

import '../permissions/open_app.dart';
import 'scene_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(
    () => Future.wait([for (final font in SceneFont.values) font.load()]),
  );

  late SceneApp it;
  setUp(() => it = SceneApp(radioInterface.id));

  final dial = find.byType(TuningDial);
  Finder figureOf(String id) => find.byWidgetPredicate(
    (widget) => widget is CallerFigure && widget.caller.id == id,
  );

  double needle(WidgetTester tester) => tester.widget<TuningDial>(dial).at;

  testDesktop('The needle finds rooms, and joins none of them', (tester) async {
    await it.open(tester);
    await it.show(tester, {
      'Raid': {'mako': {}, 'tess': {}},
    });
    expect(figureOf('mako'), findsNothing);
    await tester.tapAt(tester.getTopRight(dial) + const Offset(-40, 60));
    await tester.pumpAndSettle();
    expect(needle(tester), 2);
    expect(figureOf('mako'), findsOne);
    expect(figureOf('tess'), findsOne);
    expect(find.text('Mako and Tess are in here.'), findsOne);

    await tester.dragFrom(tester.getCenter(dial), const Offset(-900, 0));
    await tester.pumpAndSettle();
    expect(needle(tester), 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(needle(tester), 1);
    expect(it.calls.joined, isNull);
    expect(it.session.callChannel, isNull);
  });

  testDesktop(
    'Turning it and clicking a person change nothing about the call',
    (tester) async {
      await it.open(tester);
      await it.joinWorkshop(tester, {'mako': {}, 'tess': {}});
      for (final isMuted in [false, true]) {
        await it.calls.setMuted(isMuted);
        await tester.pumpAndSettle();
        final before = callOf(it);
        final joined = it.calls.joined;
        await tester.dragFrom(tester.getCenter(dial), const Offset(300, 0));
        await tester.pumpAndSettle();
        expect(needle(tester), 2);
        expect(find.text('You are still in Workshop.'), findsOne);
        await tester.tapAt(tester.getTopLeft(dial) + const Offset(40, 60));
        await tester.pumpAndSettle();
        await tester.tap(figureOf('mako'));
        await tester.pumpAndSettle();
        expect(find.text('Volume for you'), findsOne);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        it.settings.interface = null;
        await tester.pumpAndSettle();
        it.settings.interface = radioInterface.id;
        await tester.pumpAndSettle();
        expect(callOf(it), before);
        expect(it.calls.joined, same(joined));
        expect(it.session.callChannel!.id, 'Workshop');
      }
    },
  );

  testDesktop('Join is the way in, and says first who records', (tester) async {
    await it.open(tester);
    await it.show(tester, {
      'Workshop': {
        'mako': {'recording': true},
      },
    });
    expect(find.text('Mako is recording this call. You join muted.'), findsOne);
    expect(it.calls.joined, isNull);
    await tapOn(tester, button('Join'));
    expect(it.session.callChannel!.id, 'Workshop');
    expect(find.text('On air'), findsOne);
    await tapOn(tester, button('On air'));
    expect(find.byType(VoiceView), findsOne);
  });

  testDesktop('The needle goes to the call that someone joins', (tester) async {
    await it.open(tester);
    await it.session.joinCall(it.channel('Raid'));
    await tester.pumpAndSettle();
    expect(needle(tester), 2);
  });

  for (final size in sceneSizes) {
    testDesktop('A full call hides no warning at $size', (tester) async {
      await it.open(tester, size: size);
      await it.joinWorkshop(tester, {
        for (var n = 0; n < 30; n++) 'p$n': {if (n == 29) 'recording': true},
        'tess': {'muted': true},
      });
      it.connect(
        [
          for (var n = 0; n < 30; n++)
            personOf('p$n', isEncrypted: n != 28, isTalking: n == 27),
        ],
        overdue: {'p28:1'},
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(EncryptionSign).hitTestable(), findsOne);
      // Whoever records, can't be heard for a reason, or talks has a tube.
      for (final id in ['p29', 'p28', 'p27', 'ann']) {
        expect(figureOf(id).hitTestable(), findsOne, reason: id);
      }
      expect(
        find.descendant(
          of: figureOf('p27'),
          matching: find.byType(TalkingSign),
        ),
        findsOne,
      );
      expect(
        find.text('Person number 29 is recording this call.').hitTestable(),
        findsOne,
      );
      expect(find.textContaining(' more').hitTestable(), findsOne);
    });
  }

  testDesktop('A call that is not private says so', (tester) async {
    await it.open(tester, size: sceneSizes.first);
    await it.joinWorkshop(tester, {'mako': {}});
    expect(find.text('Encrypted').hitTestable(), findsOne);
    it.connect([personOf('mako')], notPrivate: NotPrivate.agreeing);
    await tester.pumpAndSettle();
    expect(find.text('Encrypted'), findsNothing);
    expect(find.byType(EncryptionSign).hitTestable(), findsOne);
  });

  testDesktop('A mute by a moderator shows on the tube', (tester) async {
    final semantics = tester.ensureSemantics();
    await it.open(tester);
    await it.joinWorkshop(tester, {
      'mako': {'muted': true},
      'tess': {},
    });
    expect(find.bySemanticsLabel('Mako. Muted by a moderator'), findsOne);
    expect(find.bySemanticsLabel('Tess'), findsOne);
    semantics.dispose();
  });

  testDesktop('Warnings leave room for the messages', (tester) async {
    await it.open(tester, size: sceneSizes.first);
    await it.joinWorkshop(tester, {'mako': {}});
    expect(find.byType(ChannelName), findsWidgets);
    it.connect([personOf('mako', isEncrypted: false)], overdue: {'mako:1'});
    await tester.pumpAndSettle();
    expect(find.byType(ChannelName), findsNothing);
    expect(find.text('All 2 channels').hitTestable(), findsOne);
  });

  testDesktop('Without voice channels it still opens', (tester) async {
    it.api.serverList = [serverWith(hasVoice: false)];
    await it.open(tester, size: sceneSizes.first);
    expect(tester.takeException(), isNull);
    expect(find.text('Join'), findsNothing);
  });

  testWidgets('On a phone the needle and "Join" do the same', (tester) async {
    await it.open(tester, size: phone);
    await it.show(tester, {
      'Raid': {
        'mako': {'recording': true},
      },
    });
    await tester.dragFrom(tester.getCenter(dial), const Offset(300, 0));
    await tester.pumpAndSettle();
    expect(needle(tester), 2);
    expect(find.text('Mako is recording this call. You join muted.'), findsOne);
    expect(it.calls.joined, isNull);
    await tapOn(tester, button('Join'));
    expect(it.session.callChannel!.id, 'Raid');
    expect(find.text('On air'), findsOne);

    final before = callOf(it);
    await tester.dragFrom(tester.getCenter(dial), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text('You are still in Raid.'), findsOne);
    await tapOn(tester, find.byType(ChannelName).last);
    expect(find.byType(TimelineView), findsOne);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(dial, findsOne);
    expect(callOf(it), before);
  });
}
