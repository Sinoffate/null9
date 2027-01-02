import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/files/file_picker.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/profiles/person_picture.dart';
import 'package:null9/profiles/picture_format.dart';
import 'package:null9/profiles/profile_editor.dart';
import 'package:null9/profiles/profile_pictures.dart';
import 'package:null9/profiles/profile_window.dart';
import 'package:null9/screens/parts.dart';
import 'package:null9/screens/people_sidebar.dart';
import 'package:null9/screens/timeline_view.dart';
import 'package:null9/state/settings.dart';

import '../permissions/open_app.dart';
import 'drawings.dart';

class _Picker implements FilePicker {
  List<PickedFile> picked = [];

  @override
  Future<List<PickedFile>> pick() async => picked;
}

Member _tess({String? picture, String name = 'Tess'}) => Member(
  id: 'tess',
  username: 'tess',
  displayName: name,
  roleIds: const {'builder'},
  picture: picture,
);

void main() {
  late OpenApp it;

  setUp(() {
    it = OpenApp();
    it.api
      ..pictures['still'] = stillPicture
      ..pictures['moving'] = movingPicture
      ..abouts['tess'] = 'I solder things.\nAsk me about radios.'
      ..memberList = [people[0], _tess(picture: 'moving'), ...people.skip(2)];
  });

  Finder pictureOf(String id, Finder inside) => find.descendant(
    of: inside,
    matching: find.byWidgetPredicate((w) => w is PersonPicture && w.id == id),
  );
  final sidebar = find.byType(PeopleSidebar);
  final window = find.byType(ProfileWindow);

  /// Null if the letter is there instead.
  RawImage? shownIn(WidgetTester tester, Finder picture) {
    final images = tester.widgetList<RawImage>(
      find.descendant(of: picture, matching: find.byType(RawImage)),
    );
    final letters = find.descendant(of: picture, matching: find.byType(Avatar));
    if (letters.evaluate().isNotEmpty) return null;
    return images.single;
  }

  bool moves(WidgetTester tester, Finder picture) {
    final image = tester.widget<Image>(
      find.descendant(of: picture, matching: find.byType(Image)),
    );
    return (image.image as ProfileImage).isMoving;
  }

  void moveLess(WidgetTester tester, bool isAsked) =>
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: isAsked);

  Future<void> openWithPictures(WidgetTester tester) async {
    await it.open(tester);
    await letPicturesLoad(tester);
  }

  /// The app stays open while the server starts again.
  Future<void> updateServer(WidgetTester tester) async {
    it.live.drop();
    await tester.pump(const Duration(seconds: 5));
    it.live.ready({'s1': 100});
    await tester.pumpAndSettle();
  }

  group('a picture', () {
    testDesktop('appears once the server was updated', (tester) async {
      it.api.memberList = people;
      await openWithPictures(tester);
      expect(shownIn(tester, pictureOf('tess', sidebar)), isNull);
      it.api.memberList = [people[0], _tess(picture: 'moving')];
      await updateServer(tester);
      await letPicturesLoad(tester);
      expect(shownIn(tester, pictureOf('tess', sidebar)), isNotNull);
    });

    testDesktop('is shown for who has one, and a letter for others', (
      tester,
    ) async {
      await openWithPictures(tester);
      expect(shownIn(tester, pictureOf('tess', sidebar)), isNotNull);
      expect(shownIn(tester, pictureOf('mako', sidebar)), isNull);
      expect(
        it.api.log.where((line) => line == 'picture moving'),
        hasLength(1),
      );
    });

    testDesktop('is as sharp as its place needs, and no larger', (
      tester,
    ) async {
      it.api.memberList = [
        people[0],
        _tess(picture: 'still'),
        ...people.skip(2),
      ];
      await it.open(tester);
      await letPicturesLoad(tester);
      int width(Finder inside) =>
          shownIn(tester, pictureOf('tess', inside))!.image!.width;
      expect(width(sidebar), 64);
      await tester.tap(pictureOf('tess', sidebar));
      await letPicturesLoad(tester);
      expect(width(window), 128);

      // A screen with twice the dots.
      tester.view
        ..physicalSize = desktop * 2
        ..devicePixelRatio = 2;
      await letPicturesLoad(tester);
      expect(width(sidebar), 64);
      expect(width(window), stillSide);
    });

    testDesktop('from a server that lies is never opened', (tester) async {
      it.api.pictures['moving'] = File('test/files/pictures/moving.gif')
          .readAsBytesSync();
      await openWithPictures(tester);
      expect(it.api.log, contains('picture moving'));
      expect(shownIn(tester, pictureOf('tess', sidebar)), isNull);
      expect(tester.takeException(), isNull);
    });

    testDesktop('changes when its owner changes it', (tester) async {
      await openWithPictures(tester);
      it.api.memberList = [people[0], _tess(name: 'Tessa')];
      it.live.event('member_updated', 101, user: 'tess');
      await tester.pumpAndSettle();
      expect(shownIn(tester, pictureOf('tess', sidebar)), isNull);
      expect(
        find.descendant(of: sidebar, matching: find.text('Tessa')),
        findsOneWidget,
      );
    });

    testDesktop('moves when pointed at', (tester) async {
      await openWithPictures(tester);
      moveLess(tester, false);
      await tester.pump();
      final picture = pictureOf('tess', sidebar);
      expect(moves(tester, picture), isFalse);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(picture));
      await tester.pump();
      expect(moves(tester, picture), isTrue);
      // The letter does not flash up in between.
      expect(shownIn(tester, picture), isNotNull);
      await letPicturesLoad(tester);
      expect(shownIn(tester, picture), isNotNull);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(moves(tester, picture), isFalse);
      await mouse.removePointer();
    });

    testDesktop('moves always, or never, as the person likes', (tester) async {
      await openWithPictures(tester);
      moveLess(tester, false);
      it.settings.pictureMotion = PictureMotion.always;
      await tester.pump();
      expect(moves(tester, pictureOf('tess', sidebar)), isTrue);
      it.settings.pictureMotion = PictureMotion.never;
      await tester.pump();
      await tester.tap(pictureOf('tess', sidebar));
      await tester.pump(const Duration(seconds: 1));
      expect(moves(tester, pictureOf('tess', window)), isFalse);
      expect(it.store.saved, contains('"pictures.motion":"never"'));
    });

    testDesktop('moves only after a press where Null9 is kept light', (
      tester,
    ) async {
      it.settings
        ..isTestVersion = true
        ..triesLater = true
        ..pictureMotion = PictureMotion.always
        ..keepsLight = true;
      await openWithPictures(tester);
      moveLess(tester, false);
      await tester.pump();
      expect(moves(tester, pictureOf('tess', sidebar)), isFalse);
      // The small one has no button. It plays in the profile.
      expect(find.byTooltip('Play it once'), findsNothing);
      await tester.tap(pictureOf('tess', sidebar));
      await tester.pump(const Duration(seconds: 1));
      await letPicturesLoad(tester);
      expect(moves(tester, pictureOf('tess', window)), isFalse);
      await tester.tap(find.byTooltip('Play it once'));
      await tester.pump();
      expect(moves(tester, pictureOf('tess', window)), isTrue);
      await tester.tap(find.byTooltip('Hold still'));
      await tester.pump();
      expect(moves(tester, pictureOf('tess', window)), isFalse);
    });

    testDesktop('stays still if the system asks for that', (tester) async {
      it.settings.pictureMotion = PictureMotion.always;
      await openWithPictures(tester);
      expect(moves(tester, pictureOf('tess', sidebar)), isFalse);
      await tapOn(tester, pictureOf('tess', sidebar));
      expect(moves(tester, pictureOf('tess', window)), isFalse);
    });
  });

  testWidgets('a plain letter never becomes a picture by itself', (
    tester,
  ) async {
    // The screens where people check who someone is use it.
    await it.open(tester);
    await tester.pumpWidget(
      ProfileScope(
        session: it.session,
        motion: PictureMotion.always,
        child: const MaterialApp(
          home: Avatar(id: 'tess', name: 'Tess'),
        ),
      ),
    );
    await letPicturesLoad(tester);
    expect(find.text('T'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  test('the screens where people check each other show letters', () {
    for (final name in [
      'who_is_here',
      'verify_person',
      'verified_page',
      'call_code',
      'call_errors',
      'trust_sign',
    ]) {
      expect(
        File('lib/screens/$name.dart').readAsStringSync(),
        isNot(contains('PersonPicture')),
        reason: name,
      );
    }
  });

  group('a profile', () {
    testDesktop('opens from the people list, with what they wrote', (
      tester,
    ) async {
      await openWithPictures(tester);
      await tapOn(tester, pictureOf('tess', sidebar));
      Finder inWindow(String text) =>
          find.descendant(of: window, matching: find.text(text));
      expect(inWindow('Tess'), findsOneWidget);
      expect(inWindow('@tess'), findsOneWidget);
      expect(
        inWindow('I solder things.\nAsk me about radios.'),
        findsOneWidget,
      );
      expect(inWindow('Role: Builder'), findsOneWidget);
      await tapOn(tester, find.text('Close'));
      expect(window, findsNothing);
    });

    testDesktop('opens from a message, with a name for screen readers', (
      tester,
    ) async {
      it.api.post('netcode', 'Hello', by: 'tess');
      await it.open(tester);
      final picture = pictureOf('tess', find.byType(TimelineView));
      expect(
        find.descendant(
          of: picture,
          matching: find.bySemanticsLabel('Profile of Tess'),
        ),
        findsOneWidget,
      );
      await tapOn(tester, picture);
      expect(window, findsOneWidget);
    });

    testDesktop('follows changes while it is open', (tester) async {
      await it.open(tester);
      await tapOn(tester, pictureOf('tess', sidebar));
      it.api.abouts['tess'] = 'Something new';
      it.live.event('member_updated', 101, user: 'tess');
      await tester.pumpAndSettle();
      expect(find.text('Something new'), findsOneWidget);
    });

    testDesktop('says when it could not load, and tries again', (tester) async {
      await it.open(tester);
      it.api.failure = ApiException.offline;
      await tapOn(tester, pictureOf('tess', sidebar));
      expect(
        find.descendant(
          of: window,
          matching: find.text(ApiException.offline.message),
        ),
        findsOneWidget,
      );
      it.api.failure = null;
      await tapOn(
        tester,
        find.descendant(of: window, matching: button('Try again')),
      );
      expect(find.textContaining('I solder things.'), findsOneWidget);
    });

    testDesktop('has more once the server was updated', (tester) async {
      await it.open(tester);
      it.api.failure = const ApiException(ApiProblem.notFound, 'Not found.');
      await tapOn(tester, pictureOf('tess', sidebar));
      it.api.failure = null;
      await updateServer(tester);
      expect(find.textContaining('I solder things.'), findsOneWidget);
    });

    testDesktop('from an older server has names and roles', (tester) async {
      await it.open(tester);
      it.api.failure = const ApiException(ApiProblem.notFound, 'Not found.');
      await tapOn(tester, pictureOf('tess', sidebar));
      expect(find.text('Not found.'), findsNothing);
      expect(
        find.descendant(of: window, matching: find.text('@tess')),
        findsOneWidget,
      );
    });

    for (final size in [desktop, phone]) {
      testWidgets('can be read and used at $size', (tester) async {
        final handle = tester.ensureSemantics();
        if (size == phone) {
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        }
        await it.open(tester, size: size);
        if (size == phone) {
          await tapOn(tester, find.text('netcode'));
          await tapOn(tester, find.byTooltip('People'));
        }
        final row = find
            .ancestor(
              of: find.text('Tess').last,
              matching: find.byType(InkWell),
            )
            .first;
        // Large enough for a finger.
        expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
        await tapOn(tester, row);
        expect(window, findsOneWidget);
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        handle.dispose();
      });
    }
  });

  group('your own', () {
    late _Picker picker;
    setUp(() => picker = _Picker());

    /// The editor by itself, with a picker that opens no window.
    Future<void> openEditor(WidgetTester tester) async {
      await it.open(tester);
      await tester.pumpWidget(
        ProfileScope(
          session: it.session,
          motion: it.settings.pictureMotion,
          child: MaterialApp(
            theme: Theme.of(tester.element(find.byType(Scaffold).first)),
            home: Scaffold(
              body: SingleChildScrollView(
                child: ProfileEditor(session: it.session, picker: picker),
              ),
            ),
          ),
        ),
      );
      it.api.log.clear();
    }

    PickedFile picked(Uint8List bytes, {int? size}) => (
      name: 'me.gif',
      size: size ?? bytes.length,
      read: (_) => Stream.value(bytes),
    );

    testDesktop('picture is shown first, and used after a yes', (tester) async {
      picker.picked = [
        picked(File('test/files/pictures/moving.gif').readAsBytesSync()),
      ];
      await openEditor(tester);
      await tester.tap(button('Choose a picture'));
      await letPicturesLoad(tester);
      await letPicturesLoad(tester);
      await tester.pumpAndSettle();
      expect(find.text('Use this picture?'), findsOneWidget);
      expect(it.api.log, isEmpty);
      await tapOn(tester, find.text('Use it'));
      expect(it.api.log, contains('set picture'));
      expect(
        isProfilePicture(it.api.pictures[it.api.account.picture]!),
        isTrue,
      );
      await letPicturesLoad(tester);
      expect(
        shownIn(tester, pictureOf('ann', find.byType(ProfileEditor))),
        isNotNull,
      );

      await tapOn(tester, button('Remove the picture'));
      expect(it.api.account.picture, isNull);
      expect(button('Remove the picture'), findsNothing);
    });

    testDesktop('picture is not sent after a no', (tester) async {
      picker.picked = [
        picked(File('test/files/pictures/plain.jpg').readAsBytesSync()),
      ];
      await openEditor(tester);
      await tester.tap(button('Choose a picture'));
      await letPicturesLoad(tester);
      await letPicturesLoad(tester);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Cancel'));
      expect(it.api.log, isEmpty);
      expect(isEnabled(tester, 'Choose a picture'), isTrue);
    });

    testDesktop('picture says why a file is no good', (tester) async {
      await openEditor(tester);
      picker.picked = [
        picked(Uint8List.fromList([1, 2, 3])),
      ];
      await tapOn(tester, button('Choose a picture'));
      expect(find.textContaining('can not use that file'), findsOneWidget);
      var isRead = false;
      picker.picked = [
        (
          name: 'huge.png',
          size: 27000000,
          read: (_) {
            isRead = true;
            return const Stream.empty();
          },
        ),
      ];
      await tapOn(tester, button('Choose a picture'));
      expect(find.textContaining('too large'), findsOneWidget);
      expect(isRead, isFalse);
    });

    testDesktop('names and words are saved', (tester) async {
      await openEditor(tester);
      await tester.enterText(field('Display name'), 'Annie');
      await tester.enterText(field('About you'), 'Hi 👋');
      await tester.pumpAndSettle();
      expect(find.text('4 of 300 characters'), findsOneWidget);
      await tapOn(tester, button('Save'));
      expect(it.api.log, contains('call me Annie, Hi 👋'));
      expect(it.session.account.displayName, 'Annie');
      expect(find.text('Saved'), findsOneWidget);

      await tester.enterText(field('About you'), 'a' * 301);
      await tester.pumpAndSettle();
      expect(isEnabled(tester, 'Save'), isFalse);
      await tester.enterText(field('About you'), 'a');
      await tester.enterText(field('Display name'), ' ');
      await tester.pumpAndSettle();
      expect(isEnabled(tester, 'Save'), isFalse);
    });

    testDesktop('words typed while it saves stay', (tester) async {
      await openEditor(tester);
      it.api.holdMembers = Completer();
      await tester.enterText(field('Display name'), 'Annie');
      await tester.enterText(field('About you'), 'Hi');
      await tester.pump();
      await tester.tap(button('Save'));
      await tester.pump();
      await tester.enterText(field('About you'), 'Hi there');
      it.api.holdMembers!.complete();
      await tester.pumpAndSettle();
      expect(it.session.account.about, 'Hi');
      expect(find.text('Annie'), findsOneWidget);
      expect(find.text('Hi there'), findsOneWidget);
      expect(find.text('Saved'), findsNothing);
      expect(isEnabled(tester, 'Save'), isTrue);
    });

    testDesktop('can be closed while it saves', (tester) async {
      await openEditor(tester);
      it.api.holdMembers = Completer();
      await tester.enterText(field('Display name'), 'Annie');
      await tester.pump();
      await tester.tap(button('Save'));
      await tester.pumpWidget(const SizedBox());
      it.api.holdMembers!.complete();
      await tester.pumpAndSettle();
      expect(it.session.account.displayName, 'Annie');
    });

    testDesktop('words stay when saving fails', (tester) async {
      await openEditor(tester);
      it.api.failure = ApiException.offline;
      await tester.enterText(field('About you'), 'My words');
      await tapOn(tester, button('Save'));
      expect(find.text(ApiException.offline.message), findsOneWidget);
      expect(find.text('My words'), findsOneWidget);
      expect(find.text('Saved'), findsNothing);
    });

    testDesktop('has only a name on an older server', (tester) async {
      it.api.account = Account.fromJson(const {
        'id': 'ann',
        'username': 'ann',
        'display_name': 'Ann',
        'is_admin': true,
      });
      await openEditor(tester);
      expect(button('Choose a picture'), findsNothing);
      expect(field('About you'), findsNothing);
      await tester.enterText(field('Display name'), 'Annie');
      await tester.pumpAndSettle();
      await tapOn(tester, button('Save'));
      expect(it.api.log, contains('call me Annie, null'));
    });

    testDesktop('gets pictures once the server was updated', (tester) async {
      const older = {
        'id': 'ann',
        'username': 'ann',
        'display_name': 'Ann',
        'is_admin': true,
      };
      it.api.account = Account.fromJson(older);
      await openEditor(tester);
      expect(find.textContaining('This server is too old'), findsOneWidget);
      await tester.enterText(field('Display name'), 'Not saved yet');

      it.api.account = Account.fromJson(const {...older, 'about': 'My words'});
      await updateServer(tester);
      expect(find.textContaining('This server is too old'), findsNothing);
      expect(button('Choose a picture'), findsOneWidget);
      // Saving now must not empty what was there, or lose what was typed.
      expect(find.text('My words'), findsOneWidget);
      expect(find.text('Not saved yet'), findsOneWidget);
    });

    testDesktop('changes from another device arrive', (tester) async {
      await it.open(tester);
      it.api.account = const Account(
        id: 'ann',
        username: 'ann',
        displayName: 'Annie',
      );
      it.live.event('member_updated', 101, user: 'ann');
      await tester.pumpAndSettle();
      expect(it.session.account.displayName, 'Annie');
    });
  });
}
