import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/interfaces/campfire/campfire_interface.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/interfaces/scene_people.dart';
import 'package:null9/screens/encryption_sign.dart';
import 'package:null9/screens/voice_view.dart';

import '../permissions/open_app.dart';
import 'scene_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(
    () => Future.wait([for (final font in SceneFont.values) font.load()]),
  );

  late SceneApp it;
  setUp(() => it = SceneApp(campfireInterface.id));

  Finder figureOf(String id) => find.byWidgetPredicate(
    (widget) => widget is CallerFigure && widget.caller.id == id,
  );
  double leanOf(WidgetTester tester) =>
      tester.widget<AnimatedRotation>(find.byType(AnimatedRotation)).turns;

  testDesktop('Only "Walk over" joins, after it says who records', (
    tester,
  ) async {
    await it.open(tester);
    await it.show(tester, {
      'Workshop': {
        'mako': {'recording': true},
      },
    });
    expect(find.text('Mako is recording this call. You join muted.'), findsOne);
    await tester.tap(find.text('1 person'));
    await tester.pumpAndSettle();
    expect(it.calls.joined, isNull);
    await tapOn(tester, button('Walk over').first);
    expect(it.session.callChannel!.id, 'Workshop');
    expect(figureOf('mako'), findsOne);
  });

  testDesktop('Clicks on people and lanterns change nothing about the call', (
    tester,
  ) async {
    await it.open(tester);
    await it.joinWorkshop(tester, {'mako': {}, 'tess': {}});
    for (final isMuted in [false, true]) {
      await it.calls.setMuted(isMuted);
      await tester.pumpAndSettle();
      final before = callOf(it);
      final joined = it.calls.joined;
      await tester.tap(figureOf('mako'));
      await tester.pumpAndSettle();
      expect(find.text('Volume for you'), findsOne);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await tester.tap(find.text('raids').first);
      await tester.pumpAndSettle();
      it.settings.interface = null;
      await tester.pumpAndSettle();
      it.settings.interface = campfireInterface.id;
      await tester.pumpAndSettle();
      expect(callOf(it), before);
      expect(it.calls.joined, same(joined));
    }
  });

  testDesktop('The fire leans to one who talks, and to nobody with more', (
    tester,
  ) async {
    await it.open(tester);
    await it.joinWorkshop(tester, {'mako': {}, 'tess': {}});
    Future<double> leanWith(Set<String> talking) async {
      it.connect([
        for (final id in ['mako', 'tess'])
          personOf(id, isTalking: talking.contains(id)),
      ]);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      return leanOf(tester);
    }

    expect(await leanWith({}), 0);
    expect(await leanWith({'mako'}), isNegative);
    expect(await leanWith({'tess'}), isPositive);
    expect(await leanWith({'mako', 'tess'}), 0);
    await leanWith({});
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
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.byType(EncryptionSign).hitTestable(), findsOne);
      for (final id in ['p29', 'p28']) {
        expect(figureOf(id).hitTestable(), findsOne, reason: id);
      }
      expect(
        find.text('Person number 29 is recording this call.').hitTestable(),
        findsOne,
      );
      expect(
        find.textContaining(RegExp('^and .* more')).hitTestable(),
        findsOne,
      );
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

  testDesktop('Fires without a place are in a menu that joins none', (
    tester,
  ) async {
    final base = it.api.serverList.single;
    it.api.serverList = [
      ServerDetails(
        id: base.id,
        name: base.name,
        seq: base.seq,
        ownerId: base.ownerId,
        roles: base.roles,
        permissions: all,
        channels: [
          ...base.channels,
          for (var n = 0; n < 9; n++)
            Channel(
              id: 'far$n',
              name: 'Far $n',
              kind: ChannelKind.voice,
              permissions: all,
            ),
        ],
      ),
    ];
    await it.open(tester);
    await it.show(tester, {
      'far8': {'mako': {}},
    });
    // One with someone in it has a place before the empty ones.
    expect(find.text('Far 8').hitTestable(), findsOne);
    expect(find.text('Far 7'), findsNothing);
    await tester.tap(find.text('All 12 fires'));
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Far 7, empty'));
    expect(find.byType(VoiceView), findsOne);
    expect(it.calls.joined, isNull);
  });

  testDesktop('Without voice channels it still opens', (tester) async {
    it.api.serverList = [serverWith(hasVoice: false)];
    await it.open(tester, size: sceneSizes.first);
    expect(tester.takeException(), isNull);
    expect(find.text('Walk over'), findsNothing);
  });
}
