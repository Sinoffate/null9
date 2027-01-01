import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/recording_agreement.dart';
import 'package:null9/screens/call_bar.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/hold_to_talk.dart';
import 'package:null9/screens/one_hand.dart';
import 'package:null9/screens/thumb_choice.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/theme/reading.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../fake_settings_store.dart';
import '../interfaces/scene_app.dart';
import '../permissions/open_app.dart';

const _small = Size(360, 640), _large = Size(412, 915);

final _panel = find.byType(OneHandPanel);

/// A button of the call, by the word or the icon on it.
Finder _call(String label) => find.descendant(
  of: _panel,
  matching: find.byWidgetPredicate(
    (one) =>
        one is CallButton &&
        (one.control.text == label || one.control.label == label),
  ),
);

const _names = ['Mute', 'Deafen', 'More', 'Leave'];

Map<String, Rect> _places(WidgetTester tester) => {
  for (final name in _names) name: tester.getRect(_call(name)),
};

Future<void> _openNetcode(WidgetTester tester) async {
  await tapOn(tester, find.byTooltip('Back').first);
  await tester.scrollUntilVisible(
    find.text('netcode'),
    100,
    scrollable: find
        .descendant(
          of: find.byType(ChannelList),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tapOn(tester, find.text('netcode'));
}

void main() {
  setUpAll(() async {
    final font = FontLoader(Palette.textFont)
      ..addFont(rootBundle.load('fonts/AtkinsonHyperlegibleNext.ttf'));
    await font.load();
    // The page "Look" would load it in the middle of a test.
    await Reading.loadFont();
  });

  late SceneApp it;
  setUp(() {
    it = SceneApp('')
      ..settings.interface = null
      ..settings.isTestVersion = true
      ..settings.triesLater = true;
  });

  void setScale(WidgetTester tester, double scale) {
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  void type(WidgetTester tester) {
    tester.view.viewInsets = const FakeViewPadding(bottom: 232);
    addTearDown(tester.view.resetViewInsets);
  }

  Future<void> join(
    WidgetTester tester, {
    CallThumb? thumb = CallThumb.right,
    Size size = _small,
    bool talks = false,
  }) async {
    if (talks) it.watcher = null;
    it.settings.callThumb = thumb;
    await it.open(tester, size: size);
    if (talks) {
      it.voice.change(it.voice.settings.withMode(VoiceMode.pushToTalk));
    }
    await it.joinWorkshop(tester, {'mako': {}, 'tess': {}});
    if (find.byTooltip('Back').evaluate().isEmpty) {
      await tapOn(tester, find.text('In Workshop'));
    }
  }

  for (final thumb in CallThumb.values) {
    group('For the ${thumb.name} thumb,', () {
      for (final size in [_small, _large]) {
        testWidgets('the buttons are near the corner at $size', (tester) async {
          await join(tester, thumb: thumb, size: size);
          final places = _places(tester);
          for (final place in places.values) {
            expect(place.size, const Size(64, 56));
            expect(place.top, greaterThan(size.height / 2));
            expect(place.bottom, size.height - 10);
          }
          // How far each is from the side of the thumb.
          final far = [
            for (final place in places.values)
              thumb == CallThumb.left ? place.left : size.width - place.right,
          ];
          expect(far, [10, 82, 154, 286]);
        });

        for (final scale in [1.0, 1.3, 2.0]) {
          testWidgets('everything fits at $size with text of $scale', (
            tester,
          ) async {
            setScale(tester, scale);
            await join(tester, thumb: thumb, size: size, talks: true);
            void fits() {
              expect(tester.takeException(), isNull);
              for (final name in _names) {
                expect(_call(name).hitTestable(), findsOne, reason: name);
                final place = tester.getRect(_call(name));
                expect(place.width, greaterThanOrEqualTo(48));
                expect(place.height, greaterThanOrEqualTo(48));
                expect(place.top, greaterThan(size.height * 0.4));
              }
              expect(find.byType(TalkButton).hitTestable(), findsOne);
            }

            fits();
            expect(
              _places(tester).values.every((one) => one.top >= size.height / 2),
              isTrue,
            );
            await _openNetcode(tester);
            fits();
            type(tester);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            for (final name in _names) {
              expect(_call(name).hitTestable(), findsOne, reason: name);
              expect(tester.getRect(_call(name)).height, 48);
            }
            expect(find.bySemanticsLabel('Encrypted'), findsWidgets);
          });
        }
      }

      testWidgets('a screen reader reads them in the same order', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        await join(tester, thumb: thumb);
        final read = [
          for (final node in tester.semantics.simulatedAccessibilityTraversal())
            node.label,
        ];
        final of = [
          read.indexOf('Mute'),
          read.indexWhere((label) => label.startsWith('Deafen')),
          read.indexOf('More for this call'),
          read.indexOf('Leave call'),
        ];
        expect(of.first, isNonNegative);
        expect(of, [for (var n = 0; n < 4; n++) of.first + n]);
        semantics.dispose();
      });

      testWidgets('"More" opens at that side, above the buttons', (
        tester,
      ) async {
        await join(tester, thumb: thumb);
        final before = _places(tester);
        await tester.tap(_call('More'));
        await tester.pumpAndSettle();
        final sheet = tester.getRect(find.byType(MoreSheet));
        expect(sheet.width, 296);
        expect(thumb == CallThumb.left ? sheet.left : 360 - sheet.right, 0);
        expect(sheet.bottom, tester.getRect(_panel).top);
        expect(_places(tester), before);
        // The call goes on below it.
        await tester.tap(_call('Mute'));
        await tester.pumpAndSettle();
        expect(it.calls.state.value.isMuted, isTrue);
        expect(find.byType(MoreSheet), findsOne);
        await tester.tap(_call('More'));
        await tester.pumpAndSettle();
        expect(find.byType(MoreSheet), findsNothing);
      });
    });
  }

  testWidgets('nothing in the gap can be pressed', (tester) async {
    await join(tester);
    final places = _places(tester);
    final middle = Offset(
      (places['Leave']!.right + places['More']!.left) / 2,
      places['More']!.center.dy,
    );
    await tester.tapAt(middle);
    await tester.pumpAndSettle();
    expect(it.calls.leaveCount, 0);
    expect(find.byType(MoreSheet), findsNothing);
  });

  testWidgets('the buttons stay in place whatever shows above them', (
    tester,
  ) async {
    await join(tester);
    final before = _places(tester);
    await it.calls.setMuted(true);
    await tester.pumpAndSettle();
    await it.calls.setMuted(false);
    await tester.pumpAndSettle();
    it.connect([for (var n = 0; n < 9; n++) personOf('p$n')]);
    await tester.pumpAndSettle();
    expect(_places(tester), before);
    it.calls.showRecordings(const [RecordingSign(id: 't1', personId: 'p1:1')]);
    await tester.pumpAndSettle();
    expect(_places(tester), before);
    await tapOn(tester, find.byTooltip('Back').first);
    expect(_places(tester), before);
    // A window of its own over the app.
    await tester.tap(_call('More').last);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Sleep timer…'));
    expect(find.text('Set it'), findsOne);
    expect(tester.getRect(_call('Mute').last), before['Mute']);
    expect(tester.getRect(_call('Leave').last), before['Leave']);
    // "Back" closes what is open in it first.
    await tester.tap(_call('More').last);
    await tester.pumpAndSettle();
    expect(find.byType(MoreSheet).hitTestable(), findsOne);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(MoreSheet), findsNothing);
    expect(find.text('Set it'), findsOne);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Set it'), findsNothing);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'a microphone that is hard to hear is said above them, $scale',
      (tester) async {
        setScale(tester, scale);
        await join(tester, talks: true);
        final before = _places(tester);
        it.calls.findTrouble(MicrophoneTrouble.tooQuiet);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(_places(tester), before);
        expect(
          find.descendant(
            of: _panel,
            matching: find.text('You are hard to hear'),
          ),
          findsOne,
        );
        await tester.ensureVisible(find.text('Close'));
        await tapOn(tester, find.text('Close'));
        expect(find.text('You are hard to hear'), findsNothing);
        expect(_places(tester), before);
      },
    );
  }

  for (final scale in [1.0, 1.3, 2.0]) {
    testWidgets('everything fits with the most space in text, $scale', (
      tester,
    ) async {
      setScale(tester, scale);
      it.settings.reading = const Reading(
        space: TextSpace.widest,
        hasFont: true,
        isWholeApp: true,
      );
      await tester.runAsync(Reading.loadFont);
      await join(tester, talks: true);
      void fits() {
        expect(tester.takeException(), isNull);
        for (final name in _names) {
          expect(_call(name).hitTestable(), findsOne, reason: name);
          for (final words in tester.renderObjectList<RenderParagraph>(
            find.descendant(of: _call(name), matching: find.byType(RichText)),
          )) {
            expect(words.didExceedMaxLines, isFalse, reason: name);
          }
        }
        expect(find.byType(TalkButton).hitTestable(), findsOne);
      }

      fits();
      await _openNetcode(tester);
      fits();
      type(tester);
      await tester.pumpAndSettle();
      fits();
      await it.calls.setMuted(true);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('You are muted').hitTestable(), findsWidgets);
    });
  }

  testWidgets('a check of the sound is said beside the button to hold', (
    tester,
  ) async {
    await join(tester, talks: true);
    final state = it.calls.state.value;
    final places = _places(tester);
    it.calls.state.value = CallState(
      phase: state.phase,
      code: state.code,
      people: state.people,
      isMuted: true,
      isChecking: true,
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: _panel,
        matching: find.text('Muted during the check'),
      ),
      findsOne,
    );
    expect(tester.getRect(_call('Unmute')), places['Mute']);
    expect(tester.getRect(_call('Leave')), places['Leave']);
  });

  testWidgets('"More" closes when the call ends', (tester) async {
    await join(tester);
    await tester.tap(_call('More'));
    await tester.pumpAndSettle();
    await tester.tap(_call('Leave'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(MoreSheet), findsNothing);
    expect(_panel, findsNothing);
  });

  testWidgets('a button to hold stands above the first three, on every page', (
    tester,
  ) async {
    await join(tester, talks: true);
    final talk = find.byType(TalkButton);
    final places = _places(tester);
    final place = tester.getRect(talk);
    expect(place.height, 80);
    expect(place.left, places['More']!.left);
    expect(place.right, places['Mute']!.right);
    expect(place.bottom, lessThan(places['Mute']!.top));
    expect(find.text('Open my microphone when I speak'), findsOne);

    await _openNetcode(tester);
    expect(tester.getSize(talk).height, 48);
    expect(_places(tester), places);
    final finger = await tester.startGesture(tester.getCenter(talk));
    await tester.pump();
    expect(it.calls.state.value.isMicrophoneOpen, isTrue);
    await finger.up();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(it.calls.state.value.isMicrophoneOpen, isFalse);
  });

  testWidgets('a microphone without sound is said beside the button to hold', (
    tester,
  ) async {
    await join(tester, talks: true);
    final state = it.calls.state.value;
    it.calls.state.value = CallState(
      phase: state.phase,
      code: state.code,
      people: const [
        CallPerson(
          id: 'ann:1',
          name: 'Ann',
          isMe: true,
          isMuted: false,
          isEncrypted: true,
          isSilent: true,
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text(MicrophoneSign.noSound).hitTestable(), findsWidgets);
  });

  for (final talks in [false, true]) {
    testWidgets(
      'trouble with the encryption is said above the keyboard${talks ? ', and the button to hold stays' : ''}',
      (tester) async {
        await join(tester, talks: talks);
        await _openNetcode(tester);
        type(tester);
        await tester.pumpAndSettle();
        final before = _places(tester);
        final lock = find.descendant(
          of: _panel,
          matching: find.byIcon(Icons.lock_outline),
        );
        expect(lock, findsOne);
        for (final (words, show) in [
          (
            "Problem with mako's sound",
            () => it.connect([personOf('mako')], overdue: {'mako:1'}),
          ),
          (
            'Test key',
            () =>
                it.connect([personOf('mako')], notPrivate: NotPrivate.typedKey),
          ),
        ]) {
          show();
          await tester.pumpAndSettle();
          expect(
            find
                .descendant(of: _panel, matching: find.text(words))
                .hitTestable(),
            findsOne,
          );
          expect(lock, findsNothing);
          expect(_places(tester), before);
          expect(
            find.byType(TalkButton).hitTestable(),
            talks ? findsOne : findsNothing,
          );
        }
      },
    );
  }

  testWidgets('with large text, the gap says what is wrong', (tester) async {
    setScale(tester, 2);
    await join(tester, talks: true);
    await _openNetcode(tester);
    type(tester);
    it.connect([personOf('mako')], overdue: {'mako:1'});
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      find.descendant(
        of: _panel,
        matching: find.byIcon(Icons.warning_amber_rounded),
      ),
      findsOne,
    );
    expect(find.bySemanticsLabel("Problem with mako's sound"), findsWidgets);
  });

  for (final (why, size, interface) in const [
    ('on a phone held sideways', Size(640, 360), null),
    ('on a tablet', Size(800, 1280), null),
    ('in another interface', _small, 'command_line'),
  ]) {
    testWidgets('the choice does nothing $why', (tester) async {
      await join(tester, size: size);
      it.settings.interface = interface;
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
      expect(find.byType(CallBar), findsOne);
    });
  }

  testWidgets('"As usual" is as before, and so is a stable version', (
    tester,
  ) async {
    await join(tester, thumb: null);
    expect(_panel, findsNothing);
    it.settings.callThumb = CallThumb.left;
    await tester.pumpAndSettle();
    expect(_panel, findsOne);
    it.settings.isTestVersion = false;
    it.settings.showsRoleColours = false;
    await tester.pumpAndSettle();
    expect(_panel, findsNothing);
  });

  test('the choice is kept for the next start', () async {
    final store = FakeSettingsStore();
    Settings(store)
      ..isTestVersion = true
      ..triesLater = true
      ..callThumb = CallThumb.right;
    await pumpEventQueue();
    final again = Settings(store)..isTestVersion = true;
    await again.load();
    expect(again.callThumb, CallThumb.right);
  });

  testWidgets('the setting changes the buttons at once', (tester) async {
    await join(tester, thumb: null, size: _large);
    await tapOn(tester, find.byTooltip('Back').first);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, settingsPage('Look'));
    await findOnLook(tester, find.byType(ThumbChoice));
    await tapOn(tester, find.text('Left thumb'));
    expect(it.settings.callThumb, CallThumb.left);
    expect(tester.getRect(_call('Mute')).left, 10);
    await tapOn(tester, find.text('Right thumb'));
    expect(tester.getRect(_call('Mute')).right, 402);
    await tapOn(tester, find.text('As usual'));
    expect(_panel, findsNothing);
    expect(it.calls.leaveCount, 0);
  });
}
