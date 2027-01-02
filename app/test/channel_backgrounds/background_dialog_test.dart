import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/channel_backgrounds/background.dart';
import 'package:null9/channel_backgrounds/background_dialog.dart';
import 'package:null9/files/file_picker.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/permissions/parts.dart';
import 'package:null9/permissions/ranks.dart';
import 'package:null9/profiles/picture_format.dart';
import 'package:null9/screens/home_screen.dart';
import 'package:null9/theme/backdrop.dart';
import 'package:null9/theme/look.dart';

import '../permissions/open_app.dart';
import 'channel_background_test.dart' show city, openMenu, serverShowing;

class _FakePicker implements FilePicker {
  String? path;

  @override
  Future<List<PickedFile>> pick() async => [
    if (path case final path?) await fileAt(path),
  ];
}

void main() {
  late OpenApp app;
  late _FakePicker picker;
  setUp(() {
    app = OpenApp();
    picker = _FakePicker();
    app.settings
      ..isTestVersion = true
      ..triesLater = true;
  });

  Iterable<String> sent() => app.api.log.where(
    (line) => line.contains('background') && !line.startsWith('background '),
  );

  Future<void> open(
    WidgetTester tester,
    ChannelBackground? background, {
    Size size = desktop,
  }) async {
    app.api.serverList = [serverShowing(background)];
    await app.open(tester, size: size);
    final context = tester.element(find.byType(HomeScreen));
    showBackgroundDialog(
      context,
      app.session,
      app.session.channelOf('netcode')!,
      picker: picker,
    ).ignore();
    await tester.pumpAndSettle();
  }

  Finder card(String name) => find.bySemanticsLabel(name);

  Future<void> pickFile(WidgetTester tester, String path) async {
    picker.path = path;
    await tester.runAsync(() async {
      await tester.tap(card('Own picture'));
      // The picture is drawn and packed outside of the test's own clock.
      for (var n = 0; n < 200; n++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
        if (find.text('Getting it ready').evaluate().isEmpty) break;
      }
    });
    await tester.pumpAndSettle();
  }

  Future<void> someoneChose(
    WidgetTester tester,
    ChannelBackground? background,
  ) async {
    app.api.serverList = [serverShowing(background)];
    await app.session.reload();
    await tester.pumpAndSettle();
  }

  testDesktop('opens from the settings of the channel', (tester) async {
    app.api.serverList = [serverShowing(city)];
    await app.open(tester);
    await openMenu(tester, 'netcode');
    await tapOn(tester, find.widgetWithText(MenuItemButton, 'Settings'));
    expect(find.text('Night city'), findsOne);
    await tapOn(tester, button('Change'));
    expect(find.text('Background of netcode'), findsOne);
  });

  for (final (why, server, tries) in [
    ('on an older server', serverShowing(null, knows: false), true),
    ('without the switch for later things', serverShowing(null), false),
  ]) {
    testDesktop('is not offered $why', (tester) async {
      app.settings.triesLater = tries;
      app.api.serverList = [server];
      await app.open(tester);
      await openMenu(tester, 'netcode');
      await tapOn(tester, find.widgetWithText(MenuItemButton, 'Settings'));
      expect(find.text('Settings for netcode'), findsOne);
      expect(find.text('Background'), findsNothing);
    });
  }

  testDesktop('shows the own backdrop for "None"', (tester) async {
    app.settings.look = app.settings.look.copyWith(scene: Scene.embers);
    Iterable<Scene> drawn() => tester
        .widgetList<BackdropArt>(
          find.descendant(
            of: find.byType(ActionDialog),
            matching: find.byType(BackdropArt),
          ),
        )
        .map((art) => art.palette.look.scene);
    await open(tester, city);
    // Only the cards "None" and "Sparks".
    expect(drawn().where((scene) => scene == Scene.embers), hasLength(2));
    await tapOn(tester, card('None'));
    expect(drawn().where((scene) => scene == Scene.embers), hasLength(3));
    expect(drawn(), isNot(contains(Scene.none)));
  });

  testDesktop('sends a drawing, and nothing before "Save"', (tester) async {
    await open(tester, null);
    expect(isEnabled(tester, 'Save'), isFalse);
    await tapOn(tester, card('Map lines'));
    expect(sent(), isEmpty);
    await tapOn(tester, button('Save'));
    expect(sent(), ['set background netcode contours']);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testDesktop('offers every drawing', (tester) async {
    await open(tester, null);
    for (final scene in Scene.values) {
      expect(card(sceneNames[scene]!), findsOne);
    }
    expect(tester.takeException(), isNull);
  });

  testDesktop('takes one away', (tester) async {
    await open(tester, city);
    await tapOn(tester, card('None'));
    await tapOn(tester, button('Save'));
    expect(sent(), ['remove background netcode']);
  });

  testDesktop('has nothing to save for what is there already', (tester) async {
    await open(tester, city);
    await tapOn(tester, card('Stars'));
    expect(isEnabled(tester, 'Save'), isTrue);
    await tapOn(tester, card('Night city'));
    expect(isEnabled(tester, 'Save'), isFalse);
  });

  testDesktop('sends a picture as the app draws it again', (tester) async {
    await open(tester, null);
    await pickFile(tester, 'test/files/pictures/notes.png');
    expect(sent(), isEmpty);
    await tapOn(tester, button('Save'));
    expect(sent(), ['set background netcode picture']);
    expect(readBackdrop(app.api.backgrounds['sent']!), isNotNull);
  });

  testDesktop('says what is wrong with a file, and keeps the choice', (
    tester,
  ) async {
    await open(tester, null);
    await tapOn(tester, card('Stars'));
    await pickFile(
      tester,
      'test/channel_backgrounds/background_dialog_test.dart',
    );
    expect(find.textContaining('Nothing was sent.'), findsOne);
    await tapOn(tester, button('Save'));
    expect(sent(), ['set background netcode stars']);
  });

  testDesktop('stays open when the server refuses', (tester) async {
    await open(tester, null);
    await tapOn(tester, card('Stars'));
    app.api.failure = const ApiException(
      ApiProblem.conflict,
      'This server has no room for more pictures.',
    );
    await tapOn(tester, button('Save'));
    expect(find.text('This server has no room for more pictures.'), findsOne);
    expect(isEnabled(tester, 'Save'), isTrue);
  });

  testDesktop('does not overrule someone who was faster without asking', (
    tester,
  ) async {
    await open(tester, null);
    await tapOn(tester, card('Stars'));
    await someoneChose(tester, city);
    expect(find.textContaining('Yours is not saved.'), findsOne);
    expect(isEnabled(tester, 'Save'), isFalse);
    await tapOn(tester, button('Go on with mine'));
    await tapOn(tester, button('Save'));
    expect(sent(), ['set background netcode stars']);
  });

  testDesktop('can keep what someone else chose', (tester) async {
    await open(tester, null);
    await tapOn(tester, card('Stars'));
    await someoneChose(tester, city);
    await tapOn(tester, button('Keep the new one'));
    expect(isEnabled(tester, 'Save'), isFalse);
    expect(
      tester.getSemantics(card('Night city')),
      isSemantics(isSelected: true),
    );
  });

  testWidgets('fits on a phone', (tester) async {
    await open(tester, city, size: phone);
    expect(find.text('Background of netcode'), findsOne);
    expect(tester.takeException(), isNull);
  });
}
