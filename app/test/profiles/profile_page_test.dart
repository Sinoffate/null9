import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/files/file_picker.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/profiles/banner.dart';
import 'package:null9/profiles/make_banner.dart';
import 'package:null9/profiles/person_picture.dart';
import 'package:null9/profiles/picture_format.dart';
import 'package:null9/profiles/profile_page.dart';
import 'package:null9/profiles/profile_window.dart';
import 'package:null9/screens/call_bar.dart';
import 'package:null9/screens/people_sidebar.dart';

import '../permissions/open_app.dart';
import 'drawings.dart';

class _Picker implements FilePicker {
  List<PickedFile> picked = [];

  @override
  Future<List<PickedFile>> pick() async => picked;
}

/// A picture with a row of [colours] from top to bottom, each [height] high.
Uint8List _stripes(int width, int height, List<List<int>> colours) =>
    writeBackdrop(
      Uint8List.fromList([
        for (final colour in colours)
          for (var i = 0; i < width * height; i++) ...colour,
      ]),
      width,
      height * colours.length,
      bits: 0,
    );

const _green = [0, 255, 0, 255];
final _tall = _stripes(300, 100, [red, _green, blue]);

Account _ann({
  String? effect,
  String? frame,
  String? banner,
  bool hasLooks = true,
}) => Account(
  id: 'ann',
  username: 'ann',
  displayName: 'Ann',
  nameEffect: effect,
  frame: frame,
  banner: banner,
  hasLooks: hasLooks,
);

void main() {
  late OpenApp it;
  late _Picker picker;

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    picker = _Picker();
  });

  PickedFile picked(Uint8List bytes) =>
      (name: 'me.png', size: bytes.length, read: (_) => Stream.value(bytes));

  /// The color in the middle.
  List<int> middle(Uint8List banner) {
    const at = (bannerHeight ~/ 2 * bannerWidth + bannerWidth ~/ 2) * 4;
    return readBackdrop(
      banner,
      maxBytes: maxBannerBytes,
    )!.pixels.sublist(at, at + 4);
  }

  group('a banner', () {
    testWidgets('is the part that the person chose', (tester) async {
      await tester.runAsync(() async {
        final image = await openForBanner(_tall);
        for (final (at, colour) in [(0.0, red), (0.5, _green), (1.0, blue)]) {
          final banner = await makeBanner(image, at: at, behind: Colors.black);
          final read = readBackdrop(banner, maxBytes: maxBannerBytes)!;
          expect((read.width, read.height), (bannerWidth, bannerHeight));
          expect(middle(banner), colour);
          expect(isBanner(banner), isTrue);
        }
      });
    });

    testWidgets('fits, however hard it is to pack', (tester) async {
      await tester.runAsync(() async {
        final rough = writeBackdrop(noise(1200, 1), 1200, 1200, bits: 0);
        final banner = await makeBanner(
          await openForBanner(rough),
          at: 0,
          behind: Colors.black,
        );
        expect(isBanner(banner), isTrue);
      });
    });

    testWidgets('can not be something that moves, or no picture', (
      tester,
    ) async {
      await tester.runAsync(() async {
        for (final bytes in [
          File('test/files/pictures/moving.gif').readAsBytesSync(),
          Uint8List.fromList('no picture'.codeUnits),
        ]) {
          await expectLater(
            openForBanner(bytes),
            throwsA(isA<BannerProblem>()),
          );
        }
      });
    });

    test('is checked like the picture of a theme', () {
      expect(isBanner(stillPicture), isFalse);
      expect(isBanner(Uint8List.fromList([1, 2, 3])), isFalse);
    });
  });

  group('the window of a profile', () {
    final window = find.byType(ProfileWindow);
    final banner = find.byType(ProfileBanner);
    void give(String? id) => it.api.memberList = [
      people[0],
      Member(id: 'tess', username: 'tess', displayName: 'Tess', banner: id),
      ...people.skip(2),
    ];
    Future<void> openTess(WidgetTester tester, {Size size = desktop}) async {
      await it.open(tester, size: size);
      showProfile(tester.element(find.byType(Scaffold).first), 'tess').ignore();
      await letPicturesLoad(tester);
      await letPicturesLoad(tester);
      await tester.pumpAndSettle();
    }

    for (final size in [desktop, phone]) {
      testDesktop('has the banner above the name, ${size.width}', (
        tester,
      ) async {
        it.api.banners['b1'] = _stripes(1200, 400, [red]);
        give('b1');
        await openTess(tester, size: size);
        expect(banner, findsOneWidget);
        expect(
          find.descendant(of: banner, matching: find.byType(RawImage)),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        final name = find.descendant(of: window, matching: find.text('Tess'));
        expect(
          tester.getTopLeft(name).dy,
          greaterThan(tester.getBottomLeft(banner).dy),
        );
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(window, findsNothing);
      });
    }

    testDesktop('never opens what a server lies about', (tester) async {
      it.api.banners['b1'] = stillPicture;
      give('b1');
      await openTess(tester);
      expect(it.api.log, contains('banner b1'));
      expect(
        find.descendant(of: banner, matching: find.byType(RawImage)),
        findsNothing,
      );
    });

    testDesktop('has none for who turned banners off', (tester) async {
      give('b1');
      it.settings.showsBanners = false;
      await openTess(tester);
      expect(window, findsOneWidget);
      expect(banner, findsNothing);
      expect(it.api.log, isNot(contains('banner b1')));
    });

    testDesktop('has none before the release', (tester) async {
      give('b1');
      it.settings.triesLater = false;
      await openTess(tester);
      expect(banner, findsNothing);
    });

    testDesktop('has none after a moderator turned it off', (tester) async {
      give(null);
      await openTess(tester);
      expect(window, findsOneWidget);
      expect(banner, findsNothing);
    });
  });

  group('the page', () {
    Future<void> openPage(WidgetTester tester, {Size size = desktop}) async {
      await it.open(tester, size: size);
      await tester.pumpWidget(
        ProfileScope(
          session: it.session,
          motion: it.settings.pictureMotion,
          showsLooks: true,
          showsBanners: true,
          child: MaterialApp(
            theme: Theme.of(tester.element(find.byType(Scaffold).first)),
            home: Scaffold(
              body: ProfilePage(session: it.session, picker: picker),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      it.api.log.clear();
    }

    List<String> sent() => [
      for (final line in it.api.log)
        if (line.startsWith('set ') || line.startsWith('remove ')) line,
    ];

    testDesktop('sends nothing until it is saved, and then once', (
      tester,
    ) async {
      it.api.account = _ann();
      await openPage(tester);
      expect(isEnabled(tester, 'Save'), isFalse);
      await tapOn(tester, find.bySemanticsLabel('Sky'));
      await tapOn(tester, find.bySemanticsLabel('Ocean'));
      await tapOn(tester, find.bySemanticsLabel('Waves'));
      expect(sent(), isEmpty);
      await tapOn(tester, find.text('Save'));
      expect(sent(), ['set look ocean, waves']);
      expect(isEnabled(tester, 'Save'), isFalse);
      expect(find.text('Saved'), findsOneWidget);
    });

    testDesktop('goes back to what was saved', (tester) async {
      it.api.account = _ann(effect: 'sky', frame: 'ring');
      await openPage(tester);
      await tapOn(tester, find.bySemanticsLabel('Ocean'));
      await tapOn(tester, find.text('Undo changes'));
      expect(isEnabled(tester, 'Save'), isFalse);
      expect(sent(), isEmpty);
    });

    testDesktop('keeps a word from a newer app while the other changes', (
      tester,
    ) async {
      it.api.account = _ann(effect: 'fireworks');
      await openPage(tester);
      await tapOn(tester, find.bySemanticsLabel('Waves'));
      await tapOn(tester, find.text('Save'));
      expect(sent(), ['set look fireworks, waves']);
    });

    testDesktop('takes a banner, and sends nothing else with it', (
      tester,
    ) async {
      it.api.account = _ann();
      picker.picked = [picked(_tall)];
      await openPage(tester);
      await tapOn(tester, find.text('Choose a picture'));
      await letPicturesLoad(tester);
      await tester.pumpAndSettle();
      expect(find.text('Which part of it?'), findsOneWidget);
      for (var i = 0; i < 20; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      }
      await tester.tap(find.text('Use it'));
      for (var i = 0; i < 6; i++) {
        await letPicturesLoad(tester);
      }
      await tester.pumpAndSettle();
      expect(sent(), isEmpty);
      await tapOn(tester, find.text('Save'));
      expect(sent(), ['set banner']);
      expect(middle(it.api.banners.values.single), blue);
      expect(find.text('Choose another picture'), findsOneWidget);

      await tapOn(tester, find.text('Remove it'));
      expect(sent(), ['set banner']);
      await tapOn(tester, find.text('Save'));
      expect(sent(), ['set banner', 'remove banner']);
      expect(find.text('Choose a picture'), findsOneWidget);
    });

    testDesktop('says why a file is no good', (tester) async {
      picker.picked = [
        picked(File('test/files/pictures/moving.gif').readAsBytesSync()),
      ];
      it.api.account = _ann();
      await openPage(tester);
      await tapOn(tester, find.text('Choose a picture'));
      await letPicturesLoad(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining("can't use that picture"), findsOneWidget);
    });

    testDesktop('keeps the choice when it changed too often', (tester) async {
      it.api.account = _ann();
      await openPage(tester);
      await tapOn(tester, find.bySemanticsLabel('Ocean'));
      it.api.failure = const ApiException(ApiProblem.tooFast, 'Too fast.');
      await tapOn(tester, find.text('Save'));
      expect(find.textContaining('You changed this often'), findsOneWidget);
      expect(isEnabled(tester, 'Save'), isTrue);
      it.api.failure = null;
      await tapOn(tester, find.text('Save'));
      expect(it.api.account.nameEffect, 'ocean');
    });

    testDesktop('says that a role comes first', (tester) async {
      it.api
        ..account = _ann()
        ..serverList = [
          serverWith(
            roles: [
              const Role(
                id: 'lead',
                name: 'Lead',
                position: 3,
                color: Colors.green,
              ),
              roles.last,
            ],
          ),
        ]
        ..memberList = [
          const Member(
            id: 'ann',
            username: 'ann',
            displayName: 'Ann',
            roleIds: {'lead'},
          ),
        ];
      await openPage(tester);
      expect(
        find.textContaining('Your role "Lead" has a color on nullHybrid'),
        findsOneWidget,
      );
    });

    testDesktop('says where a moderator turned the banner off', (tester) async {
      it.api
        ..account = _ann(banner: 'b1')
        ..memberList = [
          const Member(
            id: 'ann',
            username: 'ann',
            displayName: 'Ann',
            isBannerOff: true,
          ),
        ];
      await openPage(tester);
      expect(
        find.textContaining('Your banner is off on nullHybrid'),
        findsOneWidget,
      );
    });

    testDesktop('says that a server is too old', (tester) async {
      it.api.account = _ann(hasLooks: false);
      await openPage(tester);
      expect(find.textContaining('This server is too old'), findsOneWidget);
      expect(find.text('Save'), findsNothing);
    });

    testDesktop('fits a phone, and can be used by everyone', (tester) async {
      it.api.account = _ann(effect: 'ocean', frame: 'waves', banner: 'b1');
      it.api.banners['b1'] = _stripes(1200, 400, [red]);
      await openPage(tester, size: phone);
      final handle = tester.ensureSemantics();
      await letPicturesLoad(tester);
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await tester.tap(find.text('See how it looks'));
      await tester.pumpAndSettle();
      expect(find.text('Undo changes'), findsOneWidget);
      expect(tester.takeException(), isNull);
      handle.dispose();
    });

    testDesktop('is in the settings only for who tries it', (tester) async {
      it.settings.triesLater = false;
      await it.open(tester);
      await tapOn(tester, find.text('Settings'));
      expect(find.text('Profile'), findsNothing);
      it.settings.triesLater = true;
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Profile'));
      expect(find.byType(ProfilePage), findsOneWidget);
      expect(find.byType(PeopleSidebar), findsNothing);
      await tapOn(tester, find.text('Change name, picture or text'));
      expect(field('Display name'), findsOneWidget);
    });

    testWidgets('keeps the call in reach on a phone', (tester) async {
      await it.open(tester, size: phone);
      final room = it.session.server!.channels.firstWhere(
        (one) => one.kind == ChannelKind.voice,
      );
      await it.session.joinCall(room);
      it.calls.state.value = const CallState(phase: CallPhase.inCall);
      await tester.pumpAndSettle();
      await tapOn(tester, find.byTooltip('Null9 settings'));
      await tapOn(tester, find.text('Profile'));
      final leave = find
          .descendant(of: find.byType(CallBar), matching: find.text('Leave'))
          .hitTestable();
      expect(leave, findsOneWidget);
      // The buttons of the page scroll with it, above the call.
      final save = find.descendant(
        of: find.byType(ProfilePage),
        matching: find.text('Save'),
      );
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(save).dy,
        lessThan(tester.getTopLeft(leave).dy),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
