import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/screen_part.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/share_check/share_advice.dart';
import 'package:null9/share_check/share_picks.dart';
import 'package:null9/share_check/upload_check.dart';
import 'package:null9/ui/share_dialog.dart';

import '../fake_call_service.dart';

void main() {
  late FakeCallService calls;
  late List<int> sent;

  /// Holds back the server's answers until it completes.
  late Completer<void> hold;
  late bool isStopped;
  ShareChoice? choice;

  setUp(() {
    calls = FakeCallService();
    calls.state.value = const CallState(phase: CallPhase.inCall);
    sent = [];
    isStopped = false;
    choice = null;
  });

  Future<void> send(
    int size,
    Stream<List<int>> content, {
    required Future<void> stopped,
  }) async {
    sent.add(size);
    unawaited(stopped.then((_) => isStopped = true));
    await Future.any([
      hold.future,
      stopped.then((_) => throw ApiException.offline),
    ]);
    throw const ApiException(ApiProblem.notFound, 'Not found.');
  }

  Future<void> open(
    WidgetTester tester, {
    SendTest? sendTest,
    bool? startsWithSound,
    EncoderChoice? startsWithEncoder,
    SharePicks startsWithPicks = const SharePicks(),
    bool? maySpeak,
    bool maySendSound = true,
    bool offersStream = false,
    bool offersFormats = true,
    bool mayHaveLight = false,
    bool makesWay = false,
    bool offersPart = false,
    ShareLimits limits = const ShareLimits(),
  }) async {
    hold = Completer<void>();
    tester.view.physicalSize = const Size(1200, 1200);
    tester.view.devicePixelRatio = 1;
    tester.view.display.size = const Size(2560, 1440);
    addTearDown(tester.view.reset);
    addTearDown(tester.view.display.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => choice = await showDialog<ShareChoice>(
              context: context,
              builder: (_) => ShareDialog(
                calls: calls,
                limits: limits,
                startsWithSound: startsWithSound,
                startsWithEncoder: startsWithEncoder,
                startsWithPicks: startsWithPicks,
                maySpeak: maySpeak,
                maySendSound: maySendSound,
                offersStream: offersStream,
                offersFormats: offersFormats,
                mayHaveLight: mayHaveLight,
                makesWay: makesWay,
                offersPart: offersPart,
                sendTest: sendTest,
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets('a phone says that a phone call can show for a moment', (
    tester,
  ) async {
    const text = 'A phone call can show for a moment';
    calls = FakeCallService(
      shareSupport: const ShareSupport(
        screens: true,
        windows: false,
        sound: false,
        isPhone: true,
      ),
    );
    await open(tester, makesWay: true);
    expect(find.text(text), findsOneWidget);
    Navigator.pop(tester.element(find.text(text)));
    await tester.pumpAndSettle();
    await open(tester);
    expect(find.text(text), findsNothing);
  });

  Finder field(String label) => find.widgetWithText(TextField, label);
  Finder list(String label) =>
      find.widgetWithText(DropdownButtonFormField<Object>, label);

  Future<void> pick(WidgetTester tester, Finder list, String item) async {
    await tester.ensureVisible(list);
    await tester.tap(list);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(item).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(item).last);
    await tester.pumpAndSettle();
  }

  Future<void> share(WidgetTester tester) async {
    await tester.tap(find.text('Notes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share Notes'));
    await tester.pumpAndSettle();
  }

  testWidgets('offers safe settings at once and shares without waiting', (
    tester,
  ) async {
    await open(tester, sendTest: send);
    expect(find.textContaining('Checking your upload speed'), findsOneWidget);
    expect(find.text('Recommended (30)'), findsOneWidget);
    expect(find.text('Recommended (1080 lines)'), findsOneWidget);
    await share(tester);
    expect(
      (choice?.source.id, choice?.frameRate, choice?.height),
      ('7', 30, 1080),
    );
    expect(choice?.maxKbps, 8000);
  });

  testWidgets('closing the window stops the check', (tester) async {
    await open(tester, sendTest: send);
    expect(sent, [0]);
    expect(isStopped, isFalse);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(isStopped, isTrue);
    await tester.pump(const Duration(seconds: 10));
    expect(sent, [0]);
  });

  testWidgets('a call in trouble stops the check', (tester) async {
    await open(tester, sendTest: send);
    calls.state.value = const CallState(phase: CallPhase.reconnecting);
    await tester.pumpAndSettle();
    expect(isStopped, isTrue);
    expect(find.textContaining('could not be checked'), findsOneWidget);
  });

  testWidgets('keeps what the person picked, until they want the advice', (
    tester,
  ) async {
    await open(tester, sendTest: send);
    expect(find.text('Use recommended'), findsNothing);
    await pick(tester, list('Frames per second'), '144');
    await pick(tester, list('Resolution'), '2560 × 1440');
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('could not be checked'), findsOneWidget);
    await tester.tap(find.text('Sharp text, for code and documents'));
    await tester.pumpAndSettle();
    expect(find.text('144'), findsOneWidget);
    expect(find.text('2560 × 1440'), findsOneWidget);

    await tester.tap(find.text('Use recommended'));
    await tester.pumpAndSettle();
    expect(find.text('144'), findsNothing);
    expect(find.text('2560 × 1440'), findsNothing);
    expect(find.text('Use recommended'), findsNothing);

    await pick(tester, list('Frames per second'), '144');
    await share(tester);
    expect(choice?.frameRate, 144);
    expect(choice?.maxKbps, isNull);
  });

  testWidgets('offers normal and ultrawide sizes', (tester) async {
    await open(tester);
    await pick(tester, list('Resolution'), '3440 × 1440');
    await share(tester);
    expect((choice?.width, choice?.height), (3440, 1440));

    await open(tester);
    await pick(tester, list('Resolution'), '1920 × 1080');
    await share(tester);
    expect((choice?.width, choice?.height), (1920, 1080));

    await open(tester);
    await pick(tester, list('Resolution'), 'Full size');
    await share(tester);
    expect((choice?.width, choice?.height), (null, null));
  });

  testWidgets('takes any other size and frame rate', (tester) async {
    await open(tester);
    await pick(tester, list('Resolution'), 'Other…');
    await tester.enterText(field('Picture height'), '1234');
    await pick(tester, list('Frames per second'), 'Other…');
    await tester.enterText(field('Your own frame rate'), '75');
    await share(tester);
    expect(
      (choice?.width, choice?.height, choice?.frameRate),
      (null, 1234, 75),
    );
  });

  testWidgets('shows what the server does not allow, but not to pick', (
    tester,
  ) async {
    await open(
      tester,
      limits: const ShareLimits(maxHeight: 1080, maxFrameRate: 60),
    );
    const reason = 'more than this server allows';
    await pick(tester, list('Resolution'), '2560 × 1440, $reason');
    // The list stays open.
    await tester.tap(find.text('2560 × 1080').last);
    await tester.pumpAndSettle();
    await pick(tester, list('Frames per second'), '120, $reason');
    await tester.tap(find.text('60').last);
    await tester.pumpAndSettle();
    await share(tester);
    expect(
      (choice?.width, choice?.height, choice?.frameRate),
      (2560, 1080, 60),
    );
  });

  group('last time', () {
    testWidgets('what they picked is there again', (tester) async {
      const picks = SharePicks(
        aim: ShareAim.detail,
        size: (width: 3440, height: 1440),
        frameRate: 90,
      );
      await open(tester, startsWithPicks: picks);
      expect(find.text('3440 × 1440'), findsOneWidget);
      expect(find.text('90'), findsOneWidget);
      expect(find.text('Use recommended'), findsOneWidget);
      await share(tester);
      expect(
        (choice?.width, choice?.height, choice?.frameRate),
        (3440, 1440, 90),
      );
      expect(choice?.picks, picks);
    });

    testWidgets('what they typed is there again', (tester) async {
      const picks = SharePicks(
        size: (width: null, height: 1234),
        frameRate: 75,
      );
      await open(tester, startsWithPicks: picks);
      expect(find.widgetWithText(TextField, '1234'), findsOneWidget);
      expect(find.widgetWithText(TextField, '75'), findsOneWidget);
      await share(tester);
      expect(
        (choice?.width, choice?.height, choice?.frameRate),
        (null, 1234, 75),
      );
      expect(choice?.picks, picks);
    });

    testWidgets('full size is there again', (tester) async {
      const picks = SharePicks(size: fullSize);
      await open(tester, startsWithPicks: picks);
      expect(find.text('Full size'), findsOneWidget);
      await share(tester);
      expect(choice?.height, isNull);
      expect(choice?.picks, picks);
    });

    testWidgets('the advice stays the advice, whatever it was', (tester) async {
      await open(tester);
      await share(tester);
      expect(choice?.height, 1080);
      expect(choice?.picks, const SharePicks());
    });

    testWidgets('a size that is not in the list any more is typed in', (
      tester,
    ) async {
      await open(
        tester,
        startsWithPicks: const SharePicks(size: (width: 1000, height: 700)),
      );
      expect(find.widgetWithText(TextField, '700'), findsOneWidget);
    });

    testWidgets('what this server does not allow waits for another one', (
      tester,
    ) async {
      const picks = SharePicks(
        size: (width: 2560, height: 1440),
        frameRate: 144,
      );
      await open(
        tester,
        startsWithPicks: picks,
        limits: const ShareLimits(maxHeight: 1080, maxFrameRate: 60),
      );
      expect(find.text('Recommended (1080 lines)'), findsOneWidget);
      expect(find.text('Recommended (30)'), findsOneWidget);
      expect(find.text('Use recommended'), findsNothing);
      await share(tester);
      expect((choice?.height, choice?.frameRate), (1080, 30));
      expect(choice?.picks, picks);
    });
  });

  testWidgets('checks again only when asked', (tester) async {
    await open(tester, sendTest: send);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Check again'))
          .onPressed,
      isNull,
    );
    hold.complete();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 5));
    expect(sent, [0]);
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(sent, [0, 0]);
  });

  testWidgets('a slow upload lowers the settings', (tester) async {
    var tests = 0;
    await open(
      tester,
      // Three to learn the distance, and one at 2 Mbps.
      sendTest: (size, content, {required stopped}) async {
        if (++tests > 4) {
          throw const ApiException(ApiProblem.tooFast, 'Slow down.');
        }
      },
    );
    expect(find.textContaining('at least 2.0 Mbps'), findsOneWidget);
    expect(find.textContaining('room to spare'), findsOneWidget);
    expect(find.text('Recommended (360 lines)'), findsOneWidget);
    expect(find.text('Recommended (30)'), findsOneWidget);
    await share(tester);
    expect(choice?.maxKbps, 1400);
  });

  group('a light picture goes along', () {
    Future<void> shareWith(
      WidgetTester tester, {
      int? steps,
      Set<ShareEncoder> encoders = const {ShareEncoder.nvenc},
      bool mayHaveLight = true,
      Set<ShareFormat> formats = const {},
      SharePicks picks = const SharePicks(),
    }) async {
      var tests = 0;
      calls.encoders = {for (final one in encoders) one: formats};
      await open(
        tester,
        startsWithPicks: picks,
        mayHaveLight: mayHaveLight,
        startsWithEncoder: const EncoderChoice(),
        limits: const ShareLimits(maxKbps: 5000),
        // Three to learn the distance, and then one for each step.
        sendTest: steps == null
            ? null
            : (size, content, {required stopped}) async {
                if (++tests > 3 + steps) {
                  throw const ApiException(ApiProblem.tooFast, 'Slow down.');
                }
              },
      );
    }

    testWidgets('if the upload has room for both', (tester) async {
      await shareWith(tester, steps: 5);
      expect(find.textContaining('at least 10 Mbps'), findsOneWidget);
      expect(find.textContaining('sends up to 6.2 Mbps'), findsOneWidget);
      expect(find.textContaining('a smaller picture'), findsOneWidget);
      await share(tester);
      expect(choice?.encoder?.inTwoSizes, isTrue);
      // It comes on top.
      expect(choice?.maxKbps, 5000);
    });

    testWidgets('but never at the cost of the sharp one', (tester) async {
      await shareWith(tester, steps: 4);
      expect(find.textContaining('at least 6.8 Mbps'), findsOneWidget);
      expect(find.textContaining('a smaller picture'), findsNothing);
      await share(tester);
      expect(choice?.encoder?.inTwoSizes, isFalse);
    });

    testWidgets('if nobody knows the upload', (tester) async {
      await shareWith(tester);
      await share(tester);
      expect(choice?.encoder?.inTwoSizes, isTrue);
    });

    testWidgets('with AV1, and not with H.265', (tester) async {
      for (final (format, isTwo) in [
        (ShareFormat.av1, true),
        (ShareFormat.h265, false),
      ]) {
        await shareWith(
          tester,
          formats: {format},
          picks: SharePicks(format: format),
        );
        await share(tester);
        expect(choice?.encoder?.format, format);
        expect(choice?.encoder?.inTwoSizes, isTwo);
      }
    });

    testWidgets('only with the switch and a graphics card', (tester) async {
      await shareWith(tester, steps: 5, mayHaveLight: false);
      await share(tester);
      expect(choice?.encoder?.inTwoSizes, isFalse);
      calls.encoders = {ShareEncoder.nvenc: {}};
      await shareWith(tester, steps: 5);
      await pick(
        tester,
        find.byType(DropdownButtonFormField<ShareEncoder>),
        'Processor',
      );
      await share(tester);
      expect(choice?.encoder?.inTwoSizes, isFalse);
    });
  });

  group('sound', () {
    const title = 'Share sound too';
    Finder about(String words) => find.textContaining(words);

    testWidgets('is off until it is switched on, and says what is heard', (
      tester,
    ) async {
      await open(tester, startsWithSound: false);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );
      expect(about('everything that this computer plays'), findsOneWidget);
      await tester.tap(find.text('Notes'));
      await tester.pumpAndSettle();
      expect(about('the program of this window'), findsOneWidget);
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      await share(tester);
      expect(choice?.withSound, isTrue);
    });

    testWidgets('starts as it was left', (tester) async {
      await open(tester, startsWithSound: true);
      await share(tester);
      expect(choice?.withSound, isTrue);
    });

    testWidgets('of a window is everything where the desktop offers it', (
      tester,
    ) async {
      calls = FakeCallService(
        shareSupport: const ShareSupport(
          screens: true,
          windows: true,
          desktopOffers: true,
          sound: true,
        ),
      )..state.value = const CallState(phase: CallPhase.inCall);
      await open(tester, startsWithSound: true);
      await tester.tap(find.text('Notes'));
      await tester.pumpAndSettle();
      expect(about('everything that this computer plays'), findsOneWidget);
    });

    testWidgets('is not offered where it can not be sent', (tester) async {
      await open(tester);
      expect(find.text(title), findsNothing);
      await share(tester);
      expect(choice?.withSound, isNull);
    });

    testWidgets('is not offered to someone who may not speak', (tester) async {
      await open(tester, startsWithSound: true);
      expect(find.text(title), findsOneWidget);
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        maySpeak: false,
      );
      await tester.pumpAndSettle();
      expect(find.text(title), findsNothing);
      await share(tester);
      expect(choice?.withSound, isNull);
    });

    testWidgets('is not offered to someone who may only speak', (tester) async {
      await open(tester, startsWithSound: true, maySendSound: false);
      expect(find.text(title), findsNothing);
      await share(tester);
      expect(choice?.withSound, isNull);
    });

    testWidgets('of a stream goes by its channel, not by the call', (
      tester,
    ) async {
      await open(tester, startsWithSound: true, maySpeak: false);
      expect(find.text(title), findsNothing);
      await share(tester);
      expect(choice?.withSound, isNull);

      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        maySpeak: false,
      );
      await open(tester, startsWithSound: true, maySpeak: true);
      expect(find.text(title), findsOneWidget);
    });
  });

  group('encoder', () {
    final encoders = find.byType(DropdownButtonFormField<ShareEncoder>);
    final presets = find.byType(DropdownButtonFormField<int>);

    testWidgets('of the graphics card is used unless they choose', (
      tester,
    ) async {
      calls.encoders = {ShareEncoder.nvenc: {}, ShareEncoder.card: {}};
      await open(tester, startsWithEncoder: const EncoderChoice());
      expect(find.text('Automatic (NVIDIA NVENC)'), findsOneWidget);
      expect(
        find.text('P5, the best picture (same as P6 and P7)'),
        findsOneWidget,
      );
      expect(find.text('Recommended (60)'), findsOneWidget);
      await share(tester);
      expect(choice?.encoder, const EncoderChoice());
    });

    testWidgets('and its preset can be chosen', (tester) async {
      calls.encoders = {ShareEncoder.nvenc: {}, ShareEncoder.card: {}};
      await open(tester, startsWithEncoder: const EncoderChoice());
      await pick(tester, encoders, 'NVIDIA NVENC');
      await pick(tester, presets, 'P3');
      await share(tester);
      expect(choice?.encoder, const EncoderChoice(ShareEncoder.nvenc, 3));
    });

    testWidgets('has presets only for NVENC', (tester) async {
      calls.encoders = {ShareEncoder.nvenc: {}, ShareEncoder.card: {}};
      await open(tester, startsWithEncoder: const EncoderChoice());
      await pick(tester, encoders, 'AMD or Intel graphics');
      expect(presets, findsNothing);
      expect(find.text('Recommended (60)'), findsOneWidget);
      await pick(tester, encoders, 'Processor');
      expect(presets, findsNothing);
      expect(find.text('Recommended (30)'), findsOneWidget);
      await share(tester);
      expect(choice?.encoder?.encoder, ShareEncoder.processor);
    });

    testWidgets('starts as it was left, if it is still there', (tester) async {
      calls.encoders = {ShareEncoder.card: {}};
      const left = EncoderChoice(ShareEncoder.nvenc, 2);
      await open(tester, startsWithEncoder: left);
      expect(find.text('Automatic (AMD or Intel graphics)'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      calls.encoders = {ShareEncoder.nvenc: {}};
      await open(tester, startsWithEncoder: left);
      expect(find.text('P2'), findsOneWidget);
      await share(tester);
      expect(choice?.encoder, left);
    });

    testWidgets('is not offered without one on the card', (tester) async {
      await open(tester, startsWithEncoder: const EncoderChoice());
      expect(encoders, findsNothing);
      await share(tester);
      expect(choice?.encoder, isNull);
    });

    final formats = find.byType(DropdownButtonFormField<ShareFormat>);

    testWidgets('can make a newer format that the person picks', (
      tester,
    ) async {
      calls.encoders = {
        ShareEncoder.nvenc: {ShareFormat.av1},
        ShareEncoder.card: {ShareFormat.h265},
      };
      await open(tester, startsWithEncoder: const EncoderChoice());
      expect(find.text('H.264, plays everywhere'), findsOneWidget);
      await pick(tester, formats, 'H.265');
      await share(tester);
      expect(choice?.encoder?.format, ShareFormat.h265);
      expect(choice?.picks?.format, ShareFormat.h265);
    });

    testWidgets('keeps the picked format where it is not possible', (
      tester,
    ) async {
      calls.encoders = {
        ShareEncoder.nvenc: {ShareFormat.av1},
        ShareEncoder.card: {},
      };
      const picks = SharePicks(format: ShareFormat.av1);
      await open(
        tester,
        startsWithEncoder: const EncoderChoice(),
        startsWithPicks: picks,
      );
      expect(find.text('AV1'), findsOneWidget);
      await pick(tester, encoders, 'AMD or Intel graphics');
      expect(formats, findsNothing);
      await pick(tester, encoders, 'NVIDIA NVENC');
      expect(find.text('AV1'), findsOneWidget);
      await pick(tester, encoders, 'Processor');
      await share(tester);
      expect(choice?.encoder?.format, ShareFormat.h264);
      expect(choice?.picks, picks);
    });

    testWidgets('sends H.264 and keeps the picked format while newer ones are '
        'not offered', (tester) async {
      calls.encoders = {
        ShareEncoder.nvenc: {ShareFormat.av1},
      };
      const picks = SharePicks(format: ShareFormat.av1);
      await open(
        tester,
        startsWithEncoder: const EncoderChoice(),
        startsWithPicks: picks,
        offersFormats: false,
      );
      expect(formats, findsNothing);
      await share(tester);
      expect(choice?.encoder?.format, ShareFormat.h264);
      expect(choice?.picks, picks);
    });

    testWidgets('has no list of formats with only H.264', (tester) async {
      calls.encoders = {ShareEncoder.nvenc: {}};
      await open(tester, startsWithEncoder: const EncoderChoice());
      expect(formats, findsNothing);
    });

    testWidgets('is not offered in a test call', (tester) async {
      calls.encoders = {ShareEncoder.nvenc: {}};
      await open(tester);
      expect(encoders, findsNothing);
      expect(find.text('Recommended (30)'), findsOneWidget);
    });
  });

  testWidgets('leaves everything to OBS for a stream', (tester) async {
    await open(tester, startsWithSound: true, offersStream: true);
    expect(list('Resolution'), findsOneWidget);
    await tester.tap(find.text('Stream from OBS'));
    await tester.pumpAndSettle();
    expect(list('Resolution'), findsNothing);
    expect(find.text('Share sound too'), findsNothing);
    expect(find.textContaining('Recommended'), findsNothing);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(choice?.source, ShareSource.obs);
    // Without a check of the upload, there is nothing to advise.
    expect(choice?.maxKbps, isNull);
    // So what was picked for a share of their own stays.
    expect(choice?.picks, isNull);
  });

  testWidgets('offers no stream where OBS can not send one', (tester) async {
    await open(tester);
    expect(find.text('Stream from OBS'), findsNothing);
  });

  group('a part of the screen', () {
    const screen = (width: 1920, height: 1080);
    const windows = ShareSupport(
      screens: true,
      windows: true,
      encodesOnCard: true,
    );
    final all = find.widgetWithText(ChoiceChip, 'All of it');
    final some = find.widgetWithText(ChoiceChip, 'A part of it');

    FakeCallService onWindows() => FakeCallService(shareSupport: windows)
      ..state.value = const CallState(phase: CallPhase.inCall)
      ..encoders = const {ShareEncoder.card: {}}
      ..look = ScreenLook(
        size: ValueNotifier(screen),
        pictures: const Stream.empty(),
        onSize: (_, _) {},
        over: Completer<void>().future,
      );

    Future<void> openIt(WidgetTester tester, {bool offersPart = true}) => open(
      tester,
      startsWithEncoder: const EncoderChoice(),
      offersPart: offersPart,
    );

    Future<void> press(WidgetTester tester, Finder what) async {
      await tester.ensureVisible(what);
      await tester.tap(what);
      await tester.pumpAndSettle();
    }

    testWidgets('is offered for a whole screen only', (tester) async {
      calls = onWindows();
      await openIt(tester);
      expect(some, findsNothing);
      await press(tester, find.text('Notes'));
      expect(some, findsNothing);
      await press(tester, find.text('Screen 1'));
      expect(tester.widget<ChoiceChip>(all).selected, isTrue);
      await press(tester, find.text('Share Screen 1'));
      expect(choice!.isInPart, isFalse);
    });

    testWidgets('is not offered before someone tries what comes', (
      tester,
    ) async {
      calls = onWindows();
      await openIt(tester, offersPart: false);
      await press(tester, find.text('Screen 1'));
      expect(some, findsNothing);
    });

    testWidgets('is drawn first, and counts for that screen only', (
      tester,
    ) async {
      calls = onWindows();
      await openIt(tester);
      await press(tester, find.text('Screen 1'));
      await press(tester, some);
      await press(tester, find.text('Back'));
      expect(tester.widget<ChoiceChip>(all).selected, isTrue);
      await press(tester, some);
      await press(tester, find.text('Left half'));
      await press(tester, find.text('Use this part'));
      expect(tester.widget<ChoiceChip>(some).selected, isTrue);
      expect(find.text('960 × 1080'), findsOneWidget);
      await press(tester, find.text('Notes'));
      await press(tester, find.text('Screen 1'));
      expect(tester.widget<ChoiceChip>(all).selected, isTrue);
      await press(tester, some);
      await press(tester, find.text('Right half'));
      await press(tester, find.text('Use this part'));
      await press(tester, find.text('Share Screen 1'));
      expect(choice!.isInPart, isTrue);
      expect(choice!.part, ScreenPart.rightHalf(screen));
    });

    testWidgets('needs a graphics card that encodes', (tester) async {
      calls = onWindows()..encoders = const {};
      await openIt(tester);
      await press(tester, find.text('Screen 1'));
      expect(tester.widget<ChoiceChip>(some).onSelected, isNull);
      expect(find.textContaining('needs a graphics card'), findsOneWidget);
    });

    testWidgets('says when the screen could not be shown', (tester) async {
      calls = onWindows()..look = null;
      await openIt(tester);
      await press(tester, find.text('Screen 1'));
      await press(tester, some);
      expect(tester.widget<ChoiceChip>(all).selected, isTrue);
      expect(find.textContaining('could not show your screen'), findsOneWidget);
    });

    testWidgets('comes after the question of the desktop', (tester) async {
      calls = FakeCallService(
        shareSupport: const ShareSupport(
          screens: true,
          windows: false,
          desktopAsks: true,
          desktopOffers: true,
          encodesOnCard: true,
        ),
      );
      await openIt(tester);
      await press(tester, find.text('Screen 1'));
      await press(tester, some);
      expect(
        find.textContaining('once your desktop has asked'),
        findsOneWidget,
      );
      await press(tester, find.text('Share Screen 1'));
      expect((choice!.isInPart, choice!.part), (true, null));
    });
  });
}
