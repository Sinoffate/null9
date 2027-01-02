import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/card_decoding.dart';
import 'package:null9/finding/app_settings.dart';
import 'package:null9/finding/find_box.dart';
import 'package:null9/finding/mark.dart';
import 'package:null9/help/answers.dart';
import 'package:null9/help/help_view.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/permissions/navigation.dart';
import 'package:null9/screens/page_header.dart';
import 'package:null9/screens/settings_view.dart';
import 'package:null9/screens/voice_view.dart';
import 'package:null9/theme/reading.dart';

import '../finding/whole_app.dart';
import '../permissions/open_app.dart';

final _box = find.descendant(
  of: find.byType(FindList),
  matching: find.byType(TextField),
);

/// A phone has its box on the page.
final _isPhone = defaultTargetPlatform == TargetPlatform.android;

String _title(WidgetTester tester) =>
    tester.widget<PageHeader>(find.byType(PageHeader)).title;

Finder _inList(String text) =>
    find.descendant(of: find.byType(FindList), matching: find.text(text));

Future<void> _type(WidgetTester tester, String words) async {
  await tester.enterText(_box, words);
  await tester.pumpAndSettle();
}

Future<void> _openHelp(WidgetTester tester) async {
  await tapOn(tester, find.byTooltip('Null9 settings'));
  // Very large text leaves no room to keep it in view.
  await tester.scrollUntilVisible(
    settingsPage('Help'),
    100,
    scrollable: find
        .descendant(
          of: find.descendant(
            of: find.byType(FindList),
            matching: find.byType(ListView),
          ),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tapOn(tester, settingsPage('Help'));
}

/// Makes the browser answer [opens], and tells what it got.
List<Uri> _watchBrowser({bool opens = true}) {
  final opened = <Uri>[];
  final before = openGuide;
  openGuide = (address) async {
    opened.add(address);
    return opens;
  };
  addTearDown(() => openGuide = before);
  return opened;
}

void main() {
  setUpAll(Reading.loadFont);

  const systems = TargetPlatformVariant({
    TargetPlatform.linux,
    TargetPlatform.windows,
    TargetPlatform.android,
  });

  testWidgets(
    'each button of each answer leads somewhere, and "Back" returns',
    (tester) async {
      final browser = _watchBrowser();
      final it = await openWholeApp(tester);
      await _openHelp(tester);
      final wrong = <String>[];
      var pressed = 0;
      for (final group in helpGroups) {
        for (final answer in group.here(triesNext: true, triesLater: true)) {
          tester
              .element(find.byType(HelpPage))
              .findAncestorWidgetOfExactType<HelpScope>()!
              .open(answer);
          await tester.pumpAndSettle();
          expect(_title(tester), answer.name);
          expect(find.byType(Icon), findsWidgets);
          for (final one in answer.buttons) {
            final what = '${answer.name}: ${one.text}';
            final on = find.descendant(
              of: find.byType(HelpAnswerPage),
              matching: button(one.text),
            );
            if (on.evaluate().isEmpty) {
              // Keys need a keyboard, and no graphics card decodes in a test.
              final there = switch (one.way) {
                ToSetting(:final page) when page() == streamsPage =>
                  CardDecoding.here != null,
                ToSetting(:final page) =>
                  appPages.singleWhere((it) => it.page == page()).on.isHere,
                _ => true,
              };
              if (there) wrong.add('$what is missing');
              continue;
            }
            if (!tester.widget<ButtonStyleButton>(on).enabled) {
              if (one.way case ToPlace(place: HelpPlace.share)) {
                expect(
                  find.text('Join a voice channel first.'),
                  findsOneWidget,
                );
              } else {
                wrong.add('$what is off');
              }
              continue;
            }
            pressed++;
            browser.clear();
            await tapOn(tester, on);
            switch (one.way) {
              case ToSetting(:final page, :final setting):
                if (_title(tester) != page().title) {
                  wrong.add('$what opens ${_title(tester)}');
                } else if (setting.isNotEmpty) {
                  final marked = tester.state<MarkedPageState>(
                    find.byType(MarkedPage),
                  );
                  for (var i = 0; i < 4 && marked.frame == null; i++) {
                    await tester.pump(const Duration(milliseconds: 250));
                    await tester.pumpAndSettle();
                  }
                  if (marked.frame == null) wrong.add('$what marks nothing');
                }
              case ToServerPart(:final place):
                if (_title(tester) != it.session.titleOf(place)) {
                  wrong.add('$what opens ${_title(tester)}');
                }
              case final ToGuide guide:
                if (!listEquals(browser, [guide.address])) {
                  wrong.add('$what opens $browser');
                }
                continue;
              case ToPlace(place: HelpPlace.addServer):
                if (find.byType(AlertDialog).evaluate().isEmpty &&
                    find.byType(Dialog).evaluate().isEmpty) {
                  wrong.add('$what opens no window');
                }
                Navigator.of(
                  tester.element(find.byType(HelpAnswerPage)),
                  rootNavigator: true,
                ).popUntil((route) => route.isFirst);
                await tester.pumpAndSettle();
                continue;
              case ToPlace(:final place):
                if (_title(tester).toLowerCase() != place.name) {
                  wrong.add('$what opens ${_title(tester)}');
                }
            }
            await tapOn(tester, find.byTooltip('Back').first);
            if (_title(tester) != answer.name) {
              wrong.add('"Back" after $what opens ${_title(tester)}');
            }
          }
          await tapOn(tester, find.byTooltip('Back').first);
          expect(_title(tester), 'Help', reason: 'after ${answer.name}');
        }
      }
      expect(wrong, isEmpty);
      expect(pressed, greaterThan(20));
    },
    variant: systems,
  );

  testWidgets(
    '"nobody hears me" leads to the microphone test, without internet',
    (tester) async {
      final it = await openWholeApp(tester, size: _isPhone ? phone : desktop);
      it.api.failure = ApiException.offline;
      await tapOn(tester, find.byTooltip('Null9 settings'));
      it.api.log.clear();
      await _type(tester, 'nobody hears me');
      await tapOn(tester, _inList('Nobody hears me'));
      expect(_title(tester), 'Nobody hears me');
      expect(find.textContaining('You are muted'), findsOneWidget);
      await tapOn(tester, button('Test my microphone'));
      expect(_title(tester), 'Voice and sound');
      await tapOn(tester, find.byTooltip('Back').first);
      expect(_title(tester), 'Nobody hears me');
      if (_isPhone) {
        await tapOn(tester, find.byTooltip('Back').first);
        expect(
          tester.widget<TextField>(_box).controller!.text,
          'nobody hears me',
        );
      }
      expect(
        it.api.log.where((line) => line.toLowerCase().contains('nobody')),
        isEmpty,
      );
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.linux,
      TargetPlatform.android,
    }),
  );

  testDesktop('"Help" stays below the pages, and has one group open', (
    tester,
  ) async {
    await openWholeApp(tester, size: const Size(1280, 720));
    await tapOn(tester, find.byTooltip('Null9 settings'));
    expect(settingsPage('Help').hitTestable(), findsOneWidget);
    await tapOn(tester, settingsPage('Help'));
    expect(_title(tester), 'Help');
    expect(find.text('I hear nobody'), findsOneWidget);
    expect(find.text('Find an old message'), findsNothing);
    await tapOn(tester, find.text('Writing'));
    expect(find.text('Find an old message'), findsOneWidget);
    expect(find.text('I hear nobody'), findsNothing);
    await tapOn(tester, find.text('Find an old message'));
    await tapOn(tester, find.byTooltip('Back'));
    expect(find.text('Find an old message'), findsOneWidget);
    // Answers that fit another system are not there.
    await tapOn(tester, find.text('Starting'));
    expect(find.text('Null9 asks for my password at each start'), findsOne);
    expect(find.text('Windows says Null9 is dangerous'), findsNothing);
    expect(find.text("Android doesn't install an update"), findsNothing);
  });

  testDesktop('a server finds the help too, and nothing leads to it', (
    tester,
  ) async {
    await openWholeApp(tester);
    await tapOn(tester, find.text('Server settings'));
    await _type(tester, 'echo');
    expect(_inList('Help'), findsNWidgets(2));
    await tapOn(tester, _inList('Others hear themselves'));
    expect(_title(tester), 'Others hear themselves');
    await _type(tester, 'printer');
    expect(_inList('Nothing found for "printer"'), findsOneWidget);
    await tapOn(tester, button('Open the help'));
    expect(_title(tester), 'Help');
    expect(tester.widget<TextField>(_box).controller!.text, isEmpty);
    expect(settingsPage('Invites'), findsOneWidget);
  });

  testDesktop('who may not do it is told whom to ask', (tester) async {
    final it = OpenApp()
      ..api.serverList = [
        serverWith(
          held: const {'view_channel', 'send_messages'},
          roles: const [
            Role(
              id: 'lead',
              name: 'Lead',
              position: 3,
              permissions: {'manage_emoji'},
            ),
            Role(id: 'all', name: 'everyone', position: 0),
          ],
        ),
      ];
    await it.open(tester);
    await _openHelp(tester);
    await tapOn(tester, find.text('Writing'));
    await tapOn(tester, find.text('Add our own emoji'));
    expect(button('Emoji'), findsNothing);
    expect(
      find.text(
        "You can't do that on nullHybrid. Ask someone with the role Lead.",
      ),
      findsOneWidget,
    );
    await tapOn(tester, find.byTooltip('Back'));
    await tapOn(tester, find.text('Running a server'));
    await tapOn(tester, find.text('Invite people'));
    expect(
      find.text(
        "You can't do that on nullHybrid. Ask whoever runs the server.",
      ),
      findsOneWidget,
    );
  });

  testDesktop('a question mark opens the answer, and "Back" the call', (
    tester,
  ) async {
    final it = OpenApp();
    it.calls.microphoneProblem = MicrophoneProblem.missing;
    await it.open(tester);
    await it.session.joinCall(
      it.session.server!.channels.firstWhere(
        (one) => one.kind == ChannelKind.voice,
      ),
    );
    await tester.pumpAndSettle();
    it.session.selectChannel('room');
    await tester.pumpAndSettle();
    expect(find.byType(VoiceView), findsOneWidget);
    await tapOn(tester, find.byTooltip('Help: Nobody hears me'));
    expect(_title(tester), 'Nobody hears me');
    await tapOn(tester, button('Test my microphone'));
    expect(_title(tester), 'Voice and sound');
    await tapOn(tester, find.byTooltip('Back'));
    await tapOn(tester, find.byTooltip('Back'));
    expect(find.byType(VoiceView), findsOneWidget);
  });

  testDesktop('telling us opens the guide, and says so if it did not', (
    tester,
  ) async {
    final browser = _watchBrowser(opens: false);
    await OpenApp().open(tester);
    await _openHelp(tester);
    await tapOn(tester, button('Tell us what went wrong'));
    expect(browser, [tellUs.address]);
    expect(find.textContaining("Your browser didn't open."), findsOneWidget);
    await tapOn(tester, find.text('I hear nobody'));
    await tapOn(tester, button("This didn't help"));
    expect(browser, hasLength(2));
  });

  testDesktop('/help opens the help and looks for the words after it', (
    tester,
  ) async {
    final it = OpenApp()..settings.interface = commandLineInterface.id;
    await it.open(tester);
    await tester.enterText(find.byType(TextField).last, '/help echo');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_title(tester), 'Help');
    expect(_inList('Others hear themselves'), findsOneWidget);
  });

  testWidgets('a phone has the box on the page with all answers', (
    tester,
  ) async {
    final it = OpenApp();
    await it.open(tester, size: phone);
    await _openHelp(tester);
    expect(_title(tester), 'Help');
    expect(find.text('What is wrong?'), findsOneWidget);
    await _type(tester, 'text size');
    await tapOn(tester, _inList('Text size'));
    expect(_title(tester), 'Look');
    await tapOn(tester, find.byTooltip('Back'));
    expect(_inList('The text is too small'), findsOneWidget);
    await _type(tester, 'printer');
    await tapOn(tester, button('All answers'));
    expect(find.text('Talking'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Back'));
    expect(settingsPage('Help'), findsOneWidget);
  });

  testDesktop('the hotkeys say why a game can hide them', (tester) async {
    await openWholeApp(tester);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, settingsPage('Hotkeys'));
    await tapOn(
      tester,
      find.byTooltip('Help: My talk key does nothing in a game'),
    );
    expect(_title(tester), 'My talk key does nothing in a game');
    await tapOn(tester, find.byTooltip('Back'));
    expect(_title(tester), 'Hotkeys');
  });

  testWidgets('before signing in, it begins with what goes wrong there', (
    tester,
  ) async {
    final it = OpenApp()..isSignedIn = false;
    await it.open(tester, size: phone);
    await tapOn(tester, button('Help'));
    expect(find.text('I forgot my password'), findsOneWidget);
    expect(find.text('Nobody hears me'), findsNothing);
    await _type(tester, 'invite');
    await tapOn(tester, _inList("My invite isn't accepted"));
    expect(find.textContaining('the address, the'), findsOneWidget);
    // There is nothing to open yet.
    expect(button('Add a server'), findsNothing);
    await tapOn(tester, find.byTooltip('Back'));
    await _type(tester, '');
    await tapOn(tester, find.textContaining(RegExp(r'^All \d+ answers$')));
    await tapOn(tester, find.text('Talking'));
    await tapOn(tester, find.text('Nobody hears me'));
    expect(button('Test my microphone'), findsNothing);
    for (var i = 0; i < 3; i++) {
      await tapOn(tester, find.byTooltip('Back'));
    }
    expect(find.text('Join a server'), findsOneWidget);
    expect(it.api.log, isEmpty);
  });

  testDesktop('a server that does not answer has a question mark', (
    tester,
  ) async {
    final it = OpenApp()..isSignedIn = false;
    it.api.failure = ApiException.offline;
    await it.open(tester);
    await tester.enterText(field('Server address'), 'voice.example.org');
    await tester.enterText(field('Username'), 'ann');
    await tester.enterText(field('Password'), 'long enough');
    await tapOn(tester, button('Join server'));
    await tapOn(tester, find.byTooltip("Help: The server doesn't answer"));
    expect(find.textContaining('Look for typing mistakes'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Back'));
    expect(
      tester.widget<EditableText>(field('Server address')).controller.text,
      'voice.example.org',
    );
  });

  for (final (size, scale) in const [
    (Size(360, 640), 1.0),
    (Size(360, 640), 2.0),
    (Size(1280, 720), 2.0),
  ]) {
    testWidgets('is readable at $size with text of $scale', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final handle = tester.ensureSemantics();
      await OpenApp().open(tester, size: size);
      await _openHelp(tester);
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await tester.scrollUntilVisible(
        find.text('Nobody hears me'),
        100,
        scrollable: find
            .descendant(
              of: find.descendant(
                of: find.byType(HelpPage),
                matching: find.byType(ListView),
              ),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tapOn(tester, find.text('Nobody hears me'));
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      handle.dispose();
    });
  }
}
