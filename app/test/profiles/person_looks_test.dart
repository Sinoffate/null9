import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/profiles/person_name.dart';
import 'package:null9/profiles/person_picture.dart';
import 'package:null9/profiles/picture_frame.dart';
import 'package:null9/screens/people_sidebar.dart';
import 'package:null9/screens/timeline_view.dart';
import 'package:null9/screens/voice_view.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/theme/person_looks.dart';

import '../permissions/open_app.dart';

Member _tess({String? effect, String? frame, Set<String> roleIds = const {}}) =>
    Member(
      id: 'tess',
      username: 'tess',
      displayName: 'Tess',
      roleIds: roleIds,
      nameEffect: effect,
      frame: frame,
    );

void main() {
  late OpenApp it;

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
  });

  void give(Member tess) =>
      it.api.memberList = [people[0], tess, ...people.skip(2)];

  final sidebar = find.byType(PeopleSidebar);
  Finder nameIn(Finder place, [String name = 'Tess']) =>
      find.descendant(of: place, matching: find.text(name));

  /// The colour of every letter.
  List<Color?> coloursOf(WidgetTester tester, Finder name) {
    final text = tester.widget<Text>(name);
    if (text.textSpan case TextSpan(:final children?, :final style)) {
      return [
        for (final part in children)
          for (final _ in part.toPlainText().characters)
            part.style?.color ?? style?.color,
      ];
    }
    return List.filled(text.data!.length, text.style!.color);
  }

  final palette = Palette.of(Look.standard);

  group('a name', () {
    testDesktop('has the color that its owner chose', (tester) async {
      give(_tess(effect: 'sky'));
      await it.open(tester);
      expect(coloursOf(tester, nameIn(sidebar)), [
        for (var i = 0; i < 4; i++) palette.effectOnList(NameEffect.sky).single,
      ]);
    });

    testDesktop('goes from one color to the other', (tester) async {
      give(_tess(effect: 'ocean'));
      await it.open(tester);
      final colours = coloursOf(tester, nameIn(sidebar));
      expect(colours.first, NameEffect.ocean.onDark.first);
      expect(colours.last, NameEffect.ocean.onDark.last);
      expect(colours.toSet(), hasLength(4));
    });

    testDesktop('keeps the color of a role', (tester) async {
      const green = Color(0xFF70C0A0);
      it.api.serverList = [
        serverWith(
          roles: [
            const Role(
              id: 'builder',
              name: 'Builder',
              position: 1,
              color: green,
            ),
            roles.last,
          ],
        ),
      ];
      give(_tess(effect: 'sky', roleIds: {'builder'}));
      await it.open(tester);
      expect(
        coloursOf(tester, nameIn(sidebar)).first,
        palette.roleOnList(green),
      );
    });

    testDesktop('is plain with a word from a newer app', (tester) async {
      give(_tess(effect: 'fireworks', frame: 'fireworks'));
      await it.open(tester);
      expect(coloursOf(tester, nameIn(sidebar)).first, palette.listText);
      expect(find.byType(FramedPicture), findsNothing);
    });

    testDesktop('is plain for who turned that off', (tester) async {
      give(_tess(effect: 'sky'));
      await it.open(tester);
      it.settings.showsLooks = false;
      await tester.pumpAndSettle();
      expect(coloursOf(tester, nameIn(sidebar)).first, palette.listText);
      it.settings.showsLooks = true;
      await tester.pumpAndSettle();
      expect(coloursOf(tester, nameIn(sidebar)).first, isNot(palette.listText));
      it.settings.triesLater = false;
      await tester.pumpAndSettle();
      expect(coloursOf(tester, nameIn(sidebar)).first, palette.listText);
    });

    testDesktop('is plain when the system asks for contrast', (tester) async {
      give(_tess(effect: 'sky', frame: 'ring'));
      await it.open(tester);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(
            disableAnimations: true,
            highContrast: true,
          );
      await tester.pumpAndSettle();
      expect(coloursOf(tester, nameIn(sidebar)).first, palette.listText);
    });

    testDesktop('arrives with an update of the server', (tester) async {
      give(_tess());
      await it.open(tester);
      expect(coloursOf(tester, nameIn(sidebar)).first, palette.listText);
      give(_tess(effect: 'sky'));
      it.live.drop();
      await tester.pump(const Duration(seconds: 5));
      it.live.ready({'s1': 100});
      await tester.pumpAndSettle();
      expect(coloursOf(tester, nameIn(sidebar)).first, isNot(palette.listText));
    });

    testWidgets('is one name for screen readers', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          theme: palette.theme,
          home: const Scaffold(
            body: EffectText(
              'Tess',
              effect: NameEffect.ocean,
              style: TextStyle(fontSize: 16),
            ),
          ),
        ),
      );
      expect(find.bySemanticsLabel('Tess'), findsOneWidget);
      handle.dispose();
    });
  });

  group('a frame', () {
    Finder frameOf(Finder place) => find.descendant(
      of: place,
      matching: find.byWidgetPredicate(
        (w) => w is FramedPicture && w.frame == PictureFrame.waves,
      ),
    );

    testDesktop('lies around a picture that is large enough', (tester) async {
      give(_tess(frame: 'waves'));
      it.api.post('netcode', 'Hello', by: 'tess');
      await it.open(tester);
      final timeline = find.byType(TimelineView);
      expect(frameOf(timeline), findsOneWidget);
      // Its row is no larger for it.
      final picture = find.ancestor(
        of: frameOf(timeline),
        matching: find.byType(PersonPicture),
      );
      expect(tester.getSize(picture), Size.square(palette.picture));
      expect(frameOf(sidebar), findsNothing);
      it.settings.showsLooks = false;
      await tester.pumpAndSettle();
      expect(frameOf(timeline), findsNothing);
    });

    testDesktop('is never mistaken for the ring of who talks', (tester) async {
      give(_tess(frame: 'ring'));
      await it.open(tester);
      final channel = it.session.server!.channels.firstWhere(
        (one) => one.kind == ChannelKind.voice,
      );
      it.session.selectChannel(channel.id);
      await it.session.joinCall(channel);
      it.calls.state.value = const CallState(
        phase: CallPhase.inCall,
        people: [
          CallPerson(
            id: 'tess:phone',
            name: 'Tess',
            isMe: false,
            isMuted: false,
            isEncrypted: true,
          ),
        ],
      );
      await tester.pumpAndSettle();
      final frame = find.descendant(
        of: find.byType(VoiceView),
        matching: find.byType(FramedPicture),
      );
      expect(frame, findsOneWidget);
      // Its accent is as blue as the frame.
      it.settings.look = Look.readyMade.firstWhere(
        (look) => look.name == 'Harbor',
      );
      await tester.pumpAndSettle();
      expect(frame, findsNothing);
      give(_tess(frame: 'leaves'));
      it.live.drop();
      await tester.pump(const Duration(seconds: 5));
      it.live.ready({'s1': 100});
      await tester.pumpAndSettle();
      expect(frame, findsOneWidget);
    });

    for (final frame in PictureFrame.values) {
      testWidgets('${frame.name} stays inside its box', (tester) async {
        final box = frame.paths
            .map(
              (part) => part.path.getBounds().inflate((part.stroke ?? 0) / 2),
            )
            .reduce((a, b) => a.expandToInclude(b));
        expect(box.left, greaterThan(-3.5), reason: '$box');
        expect(box.top, greaterThan(-3.5), reason: '$box');
        expect(box.right, lessThan(103.5), reason: '$box');
        expect(box.bottom, lessThan(103.5), reason: '$box');
      });
    }
  });
}
