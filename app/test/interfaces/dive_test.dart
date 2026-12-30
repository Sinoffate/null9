import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/interfaces/dive/dive_drawing.dart';
import 'package:null9/interfaces/dive/dive_interface.dart';
import 'package:null9/interfaces/dive/dive_look.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/interfaces/scene_motion.dart';
import 'package:null9/interfaces/scene_people.dart';
import 'package:null9/screens/encryption_sign.dart';
import 'package:null9/theme/backdrop.dart';

import '../permissions/open_app.dart';
import 'scene_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(
    () => Future.wait([for (final font in SceneFont.values) font.load()]),
  );

  late SceneApp it;
  setUp(() => it = SceneApp(diveInterface.id));

  Finder figureOf(String id) => find.byWidgetPredicate(
    (widget) => widget is CallerFigure && widget.caller.id == id,
  );
  final sea = find.byWidgetPredicate(
    (widget) => widget is StillScene && widget.painter is SeaPainter,
  );

  testDesktop('Only "Dive in" joins, after it says who records', (
    tester,
  ) async {
    await it.open(tester);
    await it.show(tester, {
      'Workshop': {
        'mako': {'recording': true},
      },
    });
    expect(find.text('Mako is recording this call. You join muted.'), findsOne);
    // The water itself is only a picture.
    await tester.tapAt(tester.getCenter(sea));
    await tester.pumpAndSettle();
    expect(it.calls.joined, isNull);
    await tapOn(tester, button('Dive in').first);
    expect(it.session.callChannel!.id, 'Workshop');
    expect(find.text('You are here'), findsOne);
  });

  testDesktop('Clicks on fish and bottles change nothing about the call', (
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
      await tester.tapAt(tester.getCenter(sea));
      it.settings.interface = null;
      await tester.pumpAndSettle();
      it.settings.interface = diveInterface.id;
      await tester.pumpAndSettle();
      expect(callOf(it), before);
      expect(it.calls.joined, same(joined));
    }
  });

  testDesktop('A bottle opens its letter, and puts it back', (tester) async {
    await it.open(tester);
    final letter = find.byTooltip('Close raids');
    expect(letter, findsNothing);
    await tester.tap(find.text('raids'));
    await tester.pumpAndSettle();
    expect(letter, findsOne);
    await tester.tap(find.text('raids').first);
    await tester.pumpAndSettle();
    expect(letter, findsNothing);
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

  testDesktop('The submarine comes into view', (tester) async {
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
          for (var n = 0; n < 20; n++)
            Channel(
              id: 'deep$n',
              name: 'Deep $n',
              kind: ChannelKind.voice,
              permissions: all,
            ),
        ],
      ),
    ];
    await it.open(tester);
    await it.session.joinCall(it.channel('deep15'));
    await it.show(tester, {
      'deep15': {'ann': {}},
    });
    expect(figureOf('ann').hitTestable(), findsOne);

    // Both ways out of here are in words, and stop at whole rooms.
    final below = find.textContaining('more rooms below');
    expect(find.textContaining('more rooms above').hitTestable(), findsOne);
    while (below.evaluate().isNotEmpty) {
      await tester.tap(below);
      await tester.pumpAndSettle();
    }
    expect(find.text('Deep 19').hitTestable(), findsOne);
    expect(it.session.callChannel!.id, 'deep15');
  });

  test('Neighbours never look the same while there are colours left', () {
    final ids = [for (var n = 0; n < 12; n++) 'person $n'];
    expect(coloursOf(ids, 12).values.toSet(), hasLength(12));
    expect(coloursOf(ids.reversed, 12), coloursOf(ids, 12));
    expect(coloursOf([...ids, 'one more'], 12), hasLength(13));
    expect(coloursOf([ids.first], 12)[ids.first], steadyNumber(ids.first) % 12);
  });

  testDesktop('Without voice channels it still opens', (tester) async {
    it.api.serverList = [serverWith(hasVoice: false)];
    await it.open(tester, size: sceneSizes.first);
    expect(tester.takeException(), isNull);
    expect(find.text('Dive in'), findsNothing);
  });

  testWidgets('A scene moves only while it is lively and in front', (
    tester,
  ) async {
    late ValueNotifier<double> time;
    Widget scene({required bool isLively, bool isStill = false}) => MediaQuery(
      data: MediaQueryData(disableAnimations: isStill),
      child: SceneMotion(
        isLively: isLively,
        builder: (_, now) {
          time = now;
          return const SizedBox();
        },
      ),
    );
    Future<bool> moves() async {
      final before = time.value;
      await tester.pump(const Duration(seconds: 1));
      return time.value != before;
    }

    await tester.pumpWidget(scene(isLively: false));
    expect(await moves(), isFalse);
    await tester.pumpWidget(scene(isLively: true));
    expect(await moves(), isTrue);
    await tester.pumpWidget(scene(isLively: true, isStill: true));
    expect(await moves(), isFalse);
    await tester.pumpWidget(scene(isLively: true));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(await moves(), isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(await moves(), isTrue);
  });

  test('Words are readable in every depth', () {
    for (var bands = 1; bands < 12; bands++) {
      for (var band = 0; band < bands; band++) {
        final water = SeaPainter.waterAt(band, bands).computeLuminance();
        final contrast = 1.05 / (water + 0.05);
        expect(contrast, greaterThan(4.5), reason: '$band of $bands');
        expect(DiveLook.ink.computeLuminance(), 1);
      }
    }
  });
}
